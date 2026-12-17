import AppKit
import CryptoKit
import Foundation
import Network

/// Local WebSocket the Brave extension connects to. The extension's background page tries
/// every port in `ports`, and the daemon takes the first free one (another program may hold
/// some of them). Both sides prove they know the token in `~/.config/brave-cli/token`
/// before any command runs, so neither a web page nor another local listener can take part.
final class Bridge {
    static let ports: ClosedRange<UInt16> = 47411...47419
    /// Fixed by the `key` in the extension's manifest, wherever it is loaded from.
    static let extensionID = "kgjaabgfkmkmepajeldfoogcjcofomec"
    static let nativeHost = "com.brave_cli.bridge"

    private let q = DispatchQueue(label: "bridge")
    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private let started = Date()
    private let token: Data

    // Guarded by `q`. Brave can run two copies of the extension for a while (after an
    // update), each with its own tab ids. All authenticated connections are kept, but
    // requests always go to the oldest one, so ids stay consistent; `generation` changes
    // whenever that connection changes, which tells Tools to re-match its tabs.
    private var conns: [NWConnection] = []
    private var gen = 0
    private var seq = 0
    private var pending: [Int: (sem: DispatchSemaphore, box: Box, via: NWConnection)] = [:]

    private final class Box { var value: [String: Any]? }

    init() {
        token = Bridge.loadToken()
        for p in Bridge.ports where listen(on: p) { port = p; break }
        if port == 0 { log("no free port in \(Bridge.ports); extension bridge disabled") }
    }

    var connected: Bool { q.sync { !conns.isEmpty } }
    var generation: Int { q.sync { gen } }

    /// True once the extension is connected. Shortly after start it waits a little, since the
    /// extension retries every 2 s and the first tool call usually comes right away.
    func ready() -> Bool {
        if connected { return true }
        guard port != 0 else { return false }
        let left = 3.0 - Date().timeIntervalSince(started)
        guard left > 0 else { return false }
        let end = Date().addingTimeInterval(left)
        while Date() < end {
            usleep(50_000)
            if connected { return true }
        }
        return false
    }

    /// Bump together with `PROTOCOL` in background.js whenever an op or a reply changes.
    static let protocolVersion = 3
    /// Set when the last extension that tried to connect spoke another protocol.
    private var outdated: String?
    private var askedReload = false

    /// Why the extension is not connected, for errors and `brave status`.
    var downReason: String {
        if let o = outdated { return o }
        if port == 0 { return "ports \(Bridge.ports.lowerBound)-\(Bridge.ports.upperBound) are all in use (stop other brave-cli daemons)" }
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.brave.Browser").isEmpty { return "Brave is not running" }
        return "load it once at brave://extensions (Developer mode on, Load unpacked: the Extension/bridge folder of brave-cli), turn on Allow User Scripts in its Details, and run `make install`, which registers the native host that hands it the token"
    }

    /// Sends one command and waits for its reply. Throws a setup message when the extension
    /// is not connected or the connection drops.
    func call(_ op: String, _ args: [String: Any] = [:], timeout: Double = 20) throws -> [String: Any] {
        let sem = DispatchSemaphore(value: 0)
        let box = Box()
        let id: Int = try q.sync {
            guard let c = conns.first else { throw ToolError("The Brave CLI Bridge extension is not connected: " + downReason + ".", kind: "offline") }
            seq += 1
            pending[seq] = (sem, box, c)
            var m = args
            m["id"] = seq
            m["op"] = op
            send(c, m)
            return seq
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            q.sync { _ = pending.removeValue(forKey: id) }
            throw ToolError("Brave did not answer in time; the page may be showing a dialog.", kind: "noanswer")
        }
        guard let r = box.value else { throw ToolError("The Brave CLI Bridge extension disconnected during the call (Brave restarted or updated it); try again.", kind: "offline") }
        if let e = r["err"] as? String { throw ToolError(e) }
        return r
    }

    // MARK: listener

    private func listen(on port: UInt16) -> Bool {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        params.allowLocalEndpointReuse = false
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 64 << 20
        ws.setClientRequestHandler(q) { _, headers in
            // Only the Brave CLI Bridge extension may connect; web pages send their own origin.
            let origin = headers.first { $0.name.lowercased() == "origin" }?.value ?? ""
            return NWProtocolWebSocket.Response(status: origin == "chrome-extension://" + Bridge.extensionID ? .accept : .reject, subprotocol: nil)
        }
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        guard let l = try? NWListener(using: params) else { return false }
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        l.stateUpdateHandler = { st in
            switch st {
            case .ready: ok = true; sem.signal()
            case .failed, .cancelled: sem.signal()
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: q)
        _ = sem.wait(timeout: .now() + 1)
        if !ok { l.cancel(); return false }
        l.stateUpdateHandler = nil
        listener = l
        return true
    }

    private func accept(_ c: NWConnection) {
        // Joins `conns` once it has authenticated (see `receive`).
        c.stateUpdateHandler = { [weak self] st in
            switch st {
            case .failed, .cancelled: self?.drop(c)
            default: break
            }
        }
        c.start(queue: q)
        let n = Bridge.random(16)
        receive(c, nonce: n, authed: false)
        send(c, ["hello": 1, "n": n, "profile": Paths.profile])
    }

    private func drop(_ c: NWConnection) {
        guard let i = conns.firstIndex(where: { $0 === c }) else { return }
        conns.remove(at: i)
        if i == 0 { gen += 1 }
        for (id, p) in pending where p.via === c {
            pending[id] = nil
            p.sem.signal()
        }
        if conns.isEmpty { log("extension disconnected") }
    }

    private func receive(_ c: NWConnection, nonce: String, authed ok: Bool) {
        c.receiveMessage { [weak self] data, _, _, err in
            guard let self else { return }
            if err != nil { self.drop(c); c.cancel(); return }
            var ok = ok
            if let data, let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                if !ok {
                    // Handshake: the extension signs our nonce; we sign its nonce back.
                    guard let auth = m["auth"] as? String, auth == self.hmac(Self.proof("ext", nonce)),
                          let theirs = m["n"] as? String else {
                        log("extension failed authentication; check ~/.config/brave-cli/token")
                        c.cancel()
                        return
                    }
                    // An extension of another protocol is refused, so no op needs a fallback for it.
                    // It is asked once per daemon to reload itself from its folder, which after
                    // `make install` holds the matching files; a copy loaded from elsewhere stays refused.
                    guard m["p"] as? Int == Self.protocolVersion else {
                        let p = (m["p"] as? Int).map(String.init) ?? "1-2"
                        self.outdated = "the Brave CLI Bridge extension in Brave speaks protocol \(p), this brave needs \(Self.protocolVersion): run `make install` (it reloads the extension), or reload it at brave://extensions"
                        log("refused extension: protocol \(p), want \(Self.protocolVersion)")
                        if !self.askedReload {
                            self.askedReload = true
                            self.send(c, ["auth": self.hmac(Self.proof("srv", theirs))])
                            self.send(c, ["id": 0, "op": "reload"])
                            log("asked the outdated extension to reload")
                        }
                        self.q.asyncAfter(deadline: .now() + 1) { c.cancel() }
                        return
                    }
                    self.outdated = nil
                    ok = true
                    if self.conns.isEmpty { log("extension connected on port \(self.port)"); self.gen += 1 }
                    self.conns.append(c)
                    self.send(c, ["auth": self.hmac(Self.proof("srv", theirs))])
                } else if let id = m["id"] as? Int, let p = self.pending[id], p.via === c {
                    self.pending[id] = nil
                    p.box.value = m
                    p.sem.signal()
                }
            }
            self.receive(c, nonce: nonce, authed: ok)
        }
    }

    private func send(_ c: NWConnection, _ m: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: m) else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        c.send(content: data, contentContext: NWConnection.ContentContext(identifier: "m", metadata: [meta]), isComplete: true, completion: .idempotent)
    }

    // MARK: token

    // Named profiles sign different challenges in both directions. Old workers
    // can still answer the default daemon, but cannot satisfy a named daemon.
    static func proof(_ side: String, _ nonce: String, profile: String = Paths.profile) -> String {
        side + ":" + (profile.isEmpty ? "" : profile + ":") + nonce
    }

    private func hmac(_ s: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(s.utf8), using: SymmetricKey(data: token))
        return Data(mac).map { String(format: "%02x", $0) }.joined()
    }

    static var tokenURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/brave-cli/token")
    }

    /// The shared secret, created on first use. Hex text so the extension can read it as a string.
    private static func loadToken() -> Data {
        let url = tokenURL
        if let s = try? String(contentsOf: url, encoding: .utf8), s.trimmingCharacters(in: .whitespacesAndNewlines).count >= 32 {
            return Data(s.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        }
        let s = random(32)
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        FileManager.default.createFile(atPath: url.path, contents: Data(s.utf8), attributes: [.posixPermissions: 0o600])
        return Data(s.utf8)
    }

    private static func random(_ n: Int) -> String {
        (0..<n).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

func log(_ s: String) {
    FileHandle.standardError.write(Data(("brave: " + s + "\n").utf8))
}
