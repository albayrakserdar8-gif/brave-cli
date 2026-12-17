import Foundation

/// The native messaging host Brave starts for the Brave CLI Bridge extension: messages are JSON
/// with a 4-byte length in front, both ways. It gives the extension the token, and tells it
/// which bridge ports have a daemon listening, so the extension connects only to those: Brave
/// delays an extension's new WebSockets once several of its attempts have failed. It reads only
/// the token file and writes nothing.
enum NativeHost {
    private static let lock = NSLock()

    private static func send(_ m: [String: Any]) {
        guard let out = try? JSONSerialization.data(withJSONObject: m) else { return }
        var len = UInt32(out.count)
        lock.lock()
        FileHandle.standardOutput.write(Data(bytes: &len, count: 4) + out)
        lock.unlock()
    }

    /// Bridge ports something listens on: those this process cannot bind.
    static func livePorts() -> [Int] {
        Bridge.ports.filter { port in
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            return r != 0 && errno == EADDRINUSE
        }.map(Int.init)
    }

    static func main(origin: String) -> Int32 {
        guard origin == "chrome-extension://" + Bridge.extensionID + "/" else { return 1 }
        signal(SIGPIPE, SIG_IGN)
        let input = FileHandle.standardInput
        func read(_ n: Int) -> Data? {
            var d = Data()
            while d.count < n {
                guard let more = try? input.read(upToCount: n - d.count), !more.isEmpty else { return nil }
                d.append(more)
            }
            return d
        }
        Thread.detachNewThread {
            var last: [Int]?
            while true {
                let now = livePorts()
                if now != last { send(["ports": now]); last = now }
                usleep(300_000)
            }
        }
        while let head = read(4) {
            let n = head.withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
            guard n <= 1 << 20, let body = read(n) else { return 1 }
            let m = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            switch m["op"] as? String {
            case "token":
                // The daemon creates the token; until it has run once there is none to give.
                let raw = (try? String(contentsOf: Bridge.tokenURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                send(raw.count >= 32 ? ["token": raw] : ["err": "no token yet"])
            case "ports": send(["ports": livePorts()])
            default: send(["err": "unknown op"])
            }
        }
        return 0
    }
}
