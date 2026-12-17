import AppKit
import Foundation
import UniformTypeIdentifiers

struct ToolError: Error {
    let msg: String
    /// What went wrong, for callers that branch on it (`--json`): gone, timeout, check, blocked,
    /// offline, noanswer, or error for everything else.
    let kind: String
    init(_ msg: String, kind: String = "error") { self.msg = msg; self.kind = kind }
}

enum Content {
    case text(String)
    case image(Data)
}

func jsonString(_ value: Any) -> String {
    let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? "null"
}

final class Tools {
    static let names: Set = ["ax", "metrics", "tabs", "navigate", "read", "table", "act", "js", "screenshot", "logs", "locator", "highlight", "route", "storage", "cookies", "record", "emulate", "network", "video"]

    /// A tab we know about. `id` is ours and stable; `pos` is where Brave has it now.
    struct Tab {
        let id: Int
        var pos: TabRef
        var url: String
        var title: String
        var visible: Bool
        /// Stamped into the page's agent once we have worked in the tab.
        var handle: String?
        /// Brave's tab id when the extension is in use; matched before anything else.
        var xid: Int? = nil
        /// In a private window (reported by the extension, or opened by us as one).
        var priv = false
    }

    let bridge = Bridge()

    lazy var ext = ExtBrowser(bridge)

    var extGeneration = 0

    /// Brave, through the Brave CLI Bridge extension (the only way in). When it is not
    /// connected, the first call throws the setup message (`Bridge.downReason`).
    var brave: ExtBrowser {
        _ = bridge.ready()  // right after start, wait briefly for the extension to connect
        if bridge.generation != extGeneration {
            let first = extGeneration == 0
            extGeneration = bridge.generation  // before reconnected(): its sync comes back through here
            if !first { reconnected() }
            // A new daemon clears what an earlier one on this port left; after a reconnect the new
            // copy of the extension (or the same one, back within 5 s with our old rules) gets the
            // rules of the routes that kept their tabs. Retried after the next call if this fails.
            rulesStale = (try? bridge.call("rules", ["rules": networkRules()], timeout: 3)) == nil
        }
        return ext
    }

    /// Another copy of the extension took over (Brave restarted it): its tab and window ids
    /// differ. A tab whose URL is unique in both lists keeps its id; a tab we have worked in is
    /// kept unconfirmed (`xid` nil) for `sync` to find by the handle in its page; the rest are
    /// dropped. Old positions are never acted on: the sync here (or, if it fails, the one
    /// `resolve`/`live` force) re-matches or drops every unconfirmed tab first.
    /// Routes stay with the tabs that keep their ids (their pages still hold them; the caller
    /// sends the network rules to the new copy); those of dropped tabs go, mocks included.
    func reconnected() {
        log("extension reconnected")
        frameIDs = [:]
        focusFrame = [:]
        pointer = [:]
        let list = (try? ext.listTabs()) ?? []
        var fresh: [Int: Tab] = [:]
        for t in tabs.values {
            var n = t
            let hits = list.filter { $0.url == t.url }
            if hits.count == 1, tabs.values.filter({ $0.url == t.url }).count == 1 {
                n.pos = hits[0].ref
                n.visible = hits[0].current
                n.xid = hits[0].xid
                n.priv = n.priv || hits[0].priv
            } else if t.handle != nil {
                n.xid = nil
            } else { continue }
            fresh[t.id] = n
        }
        tabs = fresh
        counts = [:]
        try? sync()
        // `opened` is filtered where it is read (resolve, saveState).
        shown = shown.filter { tabs[$0] != nil }
        blocked = blocked.filter { tabs[$0] != nil }
        lastUse = lastUse.filter { tabs[$0.key] != nil }
        if let c = current, tabs[c] == nil { current = nil; defaultLost = true }
        pruneRoutes(send: false)
    }

    /// `brave --ext OP JSON`: one raw extension op, for debugging. `"tab": "t3"` fills in its address.
    func rawExt(_ op: String, _ a: [String: Any]) throws -> String {
        var m = a
        if a["tab"] != nil, let t = tabs[try resolve(a)] {
            m["w"] = t.pos.wid; m["i"] = t.pos.idx; m["n"] = -1; m["u"] = "*"
            m["tab"] = nil
        }
        return jsonString(try bridge.call(op, m))
    }

    /// One line for `brave status`.
    func status() -> String {
        let ext = bridge.ready() ? "extension connected (port \(bridge.port))" : "extension NOT connected: " + bridge.downReason
        var notes = Paths.profile.isEmpty ? "" : " · profile " + Paths.profile
        if bridge.connected, let info = (try? bridge.call("info", timeout: 3))?["ok"] as? [String: Any] {
            if info["userScripts"] as? Bool == false { notes += " · it may not run scripts: turn on Allow User Scripts in its Details at brave://extensions" }
            if info["private"] as? Bool == false { notes += " · private windows off (Allow in Private, same page)" }
        }
        if bridge.connected { notes += " · input: " + (cdpDown() == nil ? "trusted" : Cdp.quiet() ? "in-page (run `make install`)" : "in-page (trusted input needs `brave relaunch`)") }
        return "daemon pid \(getpid()) · \(ext)\(notes) · \(tabs.count) tabs tracked"
    }

    /// Window server id for a tab's window, for capture, real input and native dialogs.
    func cg(_ wid: Int) throws -> Int {
        // While macOS slides between desktops (a full-screen app going to or from the front) the
        // window server reports the window part-way across (seen: x -558 for a window at 0), so no
        // frame matches for about a second.
        var found = brave.cgWindow(wid)
        var tries = 0
        while found == nil, tries < 8 { usleep(200_000); found = brave.cgWindow(wid); tries += 1 }
        guard let n = found, n > 0, CGWindowID(exactly: n) != nil else {
            throw ToolError("Cannot uniquely identify the Brave window. Move or resize overlapping windows and retry.")
        }
        return n
    }

    var tabs: [Int: Tab] = [:]

    /// Ids in Brave's order: windows front to back, tabs left to right.
    var order: [Int] = []

    var counts: [Int: Int] = [:]

    /// Tab ids are never reused, not even by a later daemon: an agent still holding t5 from
    /// before a restart must get "gone", not whichever tab the new daemon numbers t5.
    var nextTab: Int = {
        let s = try? String(contentsOfFile: Paths.dir + "/next-tab", encoding: .utf8)
        return max(1, Int(s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 1)
    }() {
        didSet { try? String(nextTab).write(toFile: Paths.dir + "/next-tab", atomically: true, encoding: .utf8) }
    }

    var synced = false

    /// Tab used when a call does not name one.
    var owners = TabOwners()

    var current: Int? {
        get { owners.current }
        set { owners.current = newValue }
    }

    /// Set once the default tab went away; from then on calls must name a tab rather than
    /// fall back to whatever the user happens to be looking at.
    var defaultLost: Bool {
        get { owners.defaultLost }
        set { owners.defaultLost = newValue }
    }

    /// Tabs opened with tabs new. Several agents can share this daemon; once more than one
    /// of these is open, "the last tab used" may be another agent's, so calls must name a tab.
    var opened = Set<Int>()

    /// When each tab was last named by a call; `reap` closes opened tabs left unused.
    var lastUse: [Int: Date] = [:]

    /// Tabs brought forward with `show`: the user may be looking at them, so never reaped.
    var shown = Set<Int>()

    let session = String(UInt32.random(in: 0...UInt32.max), radix: 36)

    var seq = 0

    /// URL the last successful `exec` verified before it ran.
    var verifiedURL = ""

    func call(_ name: String, _ a: [String: Any]) throws -> [Content] {
        dialogs = []
        callTab = nil
        navigated = false
        download = false
        seenURL = []
        seenTitle = []
        defer { if let c = current { lastUse[c] = Date() } }
        var out: [Content]
        do {
            out = try dispatch(name, a)
        } catch let e as ToolError where e.kind == "noanswer" {
            // Most likely a dialog the page agent could not intercept (shown before it was injected).
            guard let id = current else { throw e }
            blocked.insert(id)
            throw ToolError(e.msg + " If so, `brave t\(id) dialog accept` (or dismiss) answers it; it needs Accessibility permission and shows the tab.", kind: "noanswer")
        }
        saveState()
        pruneRoutes()
        followRoutes()
        followMedia()
        if !dialogs.isEmpty {
            let note = dialogs.map { "⚠ dialog " + $0 }.joined(separator: "\n")
            if let i = out.lastIndex(where: { if case .text = $0 { return true } else { return false } }), case .text(let t) = out[i] {
                out[i] = .text(t + "\n" + note)
            } else { out.append(.text(note)) }
        }
        return out
    }

    /// Dialogs the page agent answered during this call.
    var dialogs: [String] = []

    /// The tab this call named or worked in, whether it loaded a page there, and which tabs had
    /// their address or title read from Brave or the page during it (`reply`).
    var callTab: Int?

    var navigated = false

    /// The last action started a download (reply `dl`: the client waits for the file).
    var download = false

    /// The tab's download count before the current action, while it may start one (`act`).
    var dlBase: Int?

    var seenURL = Set<Int>(), seenTitle = Set<Int>()

    /// Fields for the daemon's reply about the last call: `tab`, and `url`/`title` only when they
    /// were read during the call (so they describe the tab after it), `nav` when it loaded a page.
    /// With `failed`, only the tab.
    func reply(failed: Bool = false) -> [String: Any] {
        guard let id = callTab else { return [:] }
        var r: [String: Any] = ["tab": "t\(id)"]
        guard !failed, let t = tabs[id] else { return r }
        if seenURL.contains(id) { r["url"] = t.url }
        if seenTitle.contains(id) { r["title"] = t.title }
        if navigated { r["nav"] = true }
        if download { r["dl"] = true }
        return r
    }

    /// Tabs whose last call timed out, probably behind a native dialog.
    var blocked: Set<Int> = []

    func dispatch(_ name: String, _ a: [String: Any]) throws -> [Content] {
        switch name {
        case "tabs": return [.text(try tabsTool(a))]
        case "ax", "metrics":
            let id = try resolve(a)
            if let why = cdpDown() { throw ToolError(why) }
            var text = ""
            try guardedOp(id) { pos, e in
                guard let reply = try brave.inspect(pos, e, name, a) else { return false }
                text = reply
                return true
            }
            return [.text(text)]
        case "navigate": return [.text(try navigate(a))]
        case "read": return [.text(try page("read", a, ["mode", "query", "ref", "selector", "full", "diff", "max_chars", "offset"]))]
        case "table": return [.text(try page("table", a, ["ref", "selector", "rows", "json", "max_chars", "offset"]))]
        case "act": return [.text(try act(a))]
        case "locator":
            var v = try page("locator", a, ["ref", "selector", "x", "y"])
            if let r = a["ref"] as? String, r.hasPrefix("f") { v += " (inside frame \(r.prefix { $0 != "e" }): --sel looks in the top page only)" }
            return [.text(v)]
        case "route": return [.text(try route(a))]
        case "storage": return [.text(try page("storage", a, ["area", "key", "value", "del", "clear", "max_chars", "load"]))]
        case "cookies": return [.text(try cookies(a))]
        case "record":
            let v = try page("record", a, ["stop"])
            return [.text(a["stop"] as? Bool == true ? Tools.recordLines(v, playwright: a["as"] as? String == "playwright").text : v)]
        case "emulate": return [.text(try emulate(a))]
        case "video":
            if a["action"] as? String == "stop" { return [.text(try Video.stop(tab: a["tab"] as? String))] }
            if a["action"] as? String == "consume" {
                Video.consume(a["key"] as? String ?? "")
                return [.text("consumed")]
            }
            if a["action"] as? String == "confirm" {
                guard let s = try Video.state(), s.key.uuidString == a["key"] as? String,
                      s.status == "recording", !s.stopping else { throw ToolError("Recording is no longer starting.") }
                do {
                    try sync(seen: false)
                    guard let id = Int(s.tab.dropFirst()), let t = tabs[id], t.visible, t.xid == s.xid,
                          try cg(t.pos.wid) == s.wid, Capture.onScreen(s.wid) else {
                        throw ToolError("Recording target changed during startup.")
                    }
                    try s.write(".ok")
                } catch { try? s.write(".stop"); throw error }
                return [.text("confirmed")]
            }
            let id = try resolve(a)
            try sync(seen: false)
            guard let t = tabs[id], let xid = t.xid else { throw gone(id) }
            guard t.visible else { throw ToolError("t\(id) is not the visible tab of its window, so its window shows another page; `brave t\(id) show` it (or resize it into a window of its own) first.") }
            return [.text(try Video.start(wid: cg(t.pos.wid), xid: xid, file: a["file"] as? String ?? "", tab: "t\(id)"))]
        case "network":
            var r = a
            r["pattern"] = "*"
            r["action"] = a["undo"] as? Bool == true ? "remove" : "add"
            return [.text(try route(r))]
        case "highlight": return [.text(try page("highlight", a, ["ref", "selector", "x", "y", "secs", "hide"]))]
        case "js": return [.text(try js(a))]
        case "screenshot": return try screenshot(a)
        case "logs":
            let keys = ["kind", "level", "new", "pattern", "id", "limit", "clear", "wr"]
            guard a["kind"] as? String == "network", a["id"] == nil else { return [.text(try page("logs", a, keys))] }
            let id = try resolve(a)
            guard let t = tabs[id], let wr = ext.requests(t.pos, xid: t.xid) else { return [.text(try page("logs", a, keys))] }
            // The request list stays here: anything sent to the page crosses a DOM event its
            // scripts can hear. An empty `wr` keeps the page from adding its own resource list.
            var la = a
            la["wr"] = [String]()
            let v = try page("logs", la, keys)
            let from = a["new"] as? Bool == true ? Tools.netStart(wr, seen: netSeen[id]) : 0
            netSeen[id] = (wr.count, wr.last ?? "")
            return [.text(Tools.mergeNet(wr, from: from, page: v, pattern: a["pattern"] as? String,
                                         limit: a["limit"] as? Int ?? 30, isNew: a["new"] as? Bool == true))]
        default: throw ToolError("Unknown tool \(name)")
        }
    }

    /// Per tab, how much of the extension's request list `logs --net` has shown.
    var netSeen: [Int: (count: Int, last: String)] = [:]

    /// Where `--new` picks up in the tab's request list: after the line last shown. The list is a
    /// ring (and restarts with each page), so a line that moved is found again; one that is gone
    /// means everything is new.
    static func netStart(_ all: [String], seen: (count: Int, last: String)?) -> Int {
        guard let seen, seen.count > 0 else { return 0 }
        if seen.count <= all.count, all[seen.count - 1] == seen.last { return seen.count }
        return all.lastIndex(of: seen.last).map { $0 + 1 } ?? 0
    }

    /// `logs --net`: the extension's request lines from `from` on (fetch/XHR are the page's own
    /// lines; images, scripts and styles only with a pattern), then the page's lines.
    static func mergeNet(_ wr: [String], from: Int, page: String, pattern: String?, limit: Int, isNew: Bool) -> String {
        let quiet: Set = ["img", "css", "link", "script", "font", "video", "audio", "image", "icon", "stylesheet", "media"]
        let re = pattern.flatMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }
        func hit(_ l: String) -> Bool {
            guard let pattern else { return true }
            if let re { return re.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil }
            return l.lowercased().contains(pattern.lowercased())
        }
        func cut(_ l: String) -> String {
            let s = l.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return s.count > 180 ? s.prefix(179) + "…" : s
        }
        var hidden = 0
        var lines: [String] = []
        for l in wr.dropFirst(from) {
            let type = String(l.prefix { $0 != " " })
            if ["xmlhttprequest", "fetch", "ping", "beacon"].contains(type) { continue }
            if pattern == nil, quiet.contains(type) { hidden += 1; continue }
            if hit(l) { lines.append(cut(l)) }
        }
        var tail: [String] = []
        for l in page.split(separator: "\n").map(String.init) where l != "(nothing new)" && l != "(no entries)" {
            if l.hasPrefix("(this page was loaded before") { tail.append(l) } else { lines.append(l) }
        }
        let n = limit > 0 ? limit : 30
        let body = (Array(lines.suffix(n)) + tail).joined(separator: "\n")
        return (hidden > 0 ? "(\(hidden) images/scripts/styles hidden; pass -p to include them)\n" : "")
            + (body.isEmpty ? (isNew ? "(nothing new)" : "(no entries)") : body)
    }

    /// `record --stop` as commands the user may paste into a shell. The list comes from the
    /// page's world, which can edit it, so only the exact forms the recorder writes pass, each
    /// value re-quoted here. Parsing stops at the first line that is anything else.
    /// With `playwright`, the same lines as a Playwright test (`record --stop --as playwright`):
    /// the selectors are the recorder's CSS, so `page.locator` takes them as they are.
    static func recordLines(_ raw: String, playwright: Bool = false) -> (text: String, dropped: Int) {
        let header = "# replay: export BRAVE_TAB=<tab>; run each line"
        enum Tok: Equatable { case word(String), quoted(String), password }
        let c = Array(raw.unicodeScalars)
        var i = 0
        func ends(_ k: Int) -> Bool { k >= c.count || c[k] == " " || c[k] == "\n" }
        func at(_ k: Int, _ w: String) -> Bool {
            let u = Array(w.unicodeScalars)
            return k + u.count <= c.count && Array(c[k..<k + u.count]) == u
        }
        /// One shell word at `i`; nil when it is not a form the recorder writes.
        func token() -> Tok? {
            if c[i] == "'" {
                var v = String.UnicodeScalarView()
                i += 1
                while true {
                    guard i < c.count else { return nil }
                    if c[i] == "\0" { return nil }
                    if c[i] != "'" { v.append(c[i]); i += 1; continue }
                    if at(i, "'\\''") { v.append("'"); i += 4; continue }
                    i += 1
                    return ends(i) ? .quoted(String(v)) : nil
                }
            }
            if at(i, "\"$PASSWORD\"") {
                i += 11
                return ends(i) ? .password : nil
            }
            var w = ""
            while i < c.count, c[i].isASCII, c[i].properties.isAlphabetic || ("0"..."9").contains(c[i]) || c[i] == "-" {
                w.unicodeScalars.append(c[i])
                i += 1
            }
            return !w.isEmpty && ends(i) ? .word(w) : nil
        }
        // Single quotes keep everything literal; \u{1E} would make a line of the value a note.
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "\u{1E}", with: "").replacingOccurrences(of: "'", with: "'\\''") + "'" }
        func command(_ t: [Tok]) -> String? {
            let sel = Tok.word("--sel")
            switch (t.first, t.count) {
            case (.word("go"), 2):
                if case .quoted(let u) = t[1] { return "go " + q(u) }
            case (.word("click"), 3), (.word("dblclick"), 3):
                if case .word(let v) = t[0], t[1] == sel, case .quoted(let s) = t[2] { return "\(v) --sel " + q(s) }
            case (.word("select"), 4):
                if t[1] == sel, case .quoted(let s) = t[2], case .quoted(let o) = t[3] { return "select --sel \(q(s)) \(q(o))" }
            case (.word("fill"), 4):
                guard t[1] == sel, case .quoted(let s) = t[2] else { return nil }
                if t[3] == .password { return "fill --sel \(q(s)) \"$PASSWORD\"" }
                if case .quoted(let v) = t[3] { return "fill --sel \(q(s)) \(q(v))" }
            case (.word("key"), 4):
                if t[1] == .word("Enter"), t[2] == sel, case .quoted(let s) = t[3] { return "key Enter --sel " + q(s) }
            case (.word("key"), 2):
                if t[1] == .word("Escape") { return "key Escape" }
            default: break
            }
            return nil
        }
        // A JS string literal: JSON, with the two line separators JSON leaves raw escaped.
        func J(_ s: String) -> String {
            jsonString(s).replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        }
        /// The Playwright statement for a line `command` accepted.
        func js(_ t: [Tok]) -> String {
            var v: [String] = []
            for x in t.dropFirst() { if case .quoted(let s) = x { v.append(s) } }
            switch t.first {
            case .word("go"): return "await page.goto(\(J(v[0])));"
            case .word("click"): return "await page.locator(\(J(v[0]))).click();"
            case .word("dblclick"): return "await page.locator(\(J(v[0]))).dblclick();"
            case .word("select"): return "await page.locator(\(J(v[0]))).selectOption({ label: \(J(v[1])) });"
            case .word("fill"): return "await page.locator(\(J(v[0]))).fill(" + (t[3] == .password ? "process.env.PASSWORD ?? ''" : J(v[1])) + ");"
            case .word("key") where t.count == 4: return "await page.locator(\(J(v[0]))).press('Enter');"
            default: return "await page.keyboard.press('Escape');"
            }
        }
        var out = playwright ? ["import { test, expect } from '@playwright/test';", "", "test('recorded in Brave', async ({ page }) => {"] : [header]
        var bad = false
        while i < c.count {
            if c[i] == "\n" { i += 1; continue }
            if c[i] == "#" {
                var l = String.UnicodeScalarView()
                while i < c.count, c[i] != "\n" {
                    if c[i].value >= 0x20, c[i].value != 0x7F { l.append(c[i]) }
                    i += 1
                }
                let line = String(l).replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                    .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
                if line != header {
                    if !playwright { out.append(line) }
                    else if line.hasPrefix("# → ") { out.append("  await expect(page).toHaveURL(\(J(String(line.dropFirst(4)))));") }
                    else { out.append("  // " + line.dropFirst(1).trimmingCharacters(in: .whitespaces)) }
                }
                continue
            }
            let start = i
            var toks: [Tok] = []
            var ok = at(i, "brave ")
            if ok { i += 6 }
            while ok, i < c.count, c[i] != "\n" {
                if c[i] == " " { i += 1; continue }
                if let t = token() { toks.append(t) } else { ok = false }
            }
            guard ok, let line = command(toks) else { i = start; bad = true; break }
            out.append(playwright ? "  " + js(toks) : "brave " + line)
        }
        if playwright { out.append("});") }
        var dropped = 0
        if bad { dropped = String(String.UnicodeScalarView(c[i...])).split(separator: "\n").count }
        let note = dropped > 0 ? "\n\u{1E}\(dropped) recorded line\(dropped == 1 ? " was" : "s were") not brave commands and left out" : ""
        return (out.joined(separator: "\n") + note, dropped)
    }

    /// Re-reads Brave's tabs and carries our ids over to wherever each tab is now: by
    /// Brave's tab id (`xid`); a tab left unconfirmed by `reconnected` (`xid` nil) by the
    /// handle in its page. Old tabs not found are dropped (the model gets "gone"); listed
    /// tabs not matched get new ids, or their old one back after a daemon restart (below).
    // A restarted daemon (idle exit, rebuild) gives tabs we worked in back the ids they had.
    // They are matched by the handle stored in the page (Brave's extension tab ids change
    // between connections), and only on the same site.
    var restoreLoaded = false

    var restored: [(id: Int, url: String, handle: String)] = []

    var savedState = ""

    /// The agent tab list last sent to the extension, with the connection it went to.
    var sentAgents = ""

    /// The link the last --os click was aimed at, for adoptPopups.
    var osLink = ""

    var statePath: String { Paths.dir + "/tabs.json" }


    /// Refs like f12e5 point into child frame 12. Strips the frame from `ref` (or from the
    /// keys of `fields`) so the frame's own agent understands it, and returns the frame.
    /// Brave's frame ids are long; the model sees f1, f2… per tab instead.
    var frameIDs: [Int: [Int]] = [:]

    /// Per tab, the frame the last targeted act went to: focus is there, so keys without a target follow it.
    var focusFrame: [Int: Int] = [:]

    /// Per tab, where the drawn pointer was left (viewport point of the top page): the next gesture
    /// in a tab that is showing starts from there. `Cdp.shown`.
    var pointer: [Int: (x: Double, y: Double)] = [:]

    /// A frame the extension cannot script (srcdoc, about:blank), reached from the top document
    /// as its 1-based index among the iframes. Only same-origin frames whose CSP allows Function.
    var aeFrame = 0

    /// Value of the marker put on the document we are navigating away from. Unique per
    /// navigation, so a marked document restored by back/forward does not count as old.
    var mark = 0

    /// Routes per tab, newest last. A tab's routes go to its page, where main.js routes the
    /// tab's own fetch/XHR (mocks to `mocks`). `--global` routes become the extension's network
    /// rules instead, which cover every kind of request but, in Brave, every tab: its rules
    /// ignore `tabIds`, and its request events do not reliably say which tab asked.
    var routes: [Int: [[String: Any]]] = [:]

    let mocks = MockServer()

    // A page's copy of its tab's routes must never outlive what this daemon stands behind. The
    // copy carries a tag (this daemon's `session` and a counter, new with every change) and a
    // lease. main.js applies it only within the lease, which is renewed while the daemon runs:
    // a daemon that died without clearing it (crash, lost tab, a site the tab has left) stops
    // altering requests within one lease. Every agent call names the tag we stand behind for
    // the tab ('' for none) and main.js drops any other copy before the call runs. Copies we
    // left on sites the tab has moved on from are tracked, so a stale one is cleared after the
    // command that brings the tab back. Exiting clears what it can reach (`shutdown`).
    /// Tag of tab id's plain routes, when it has any.
    var routeTag: [Int: String] = [:]

    var routeSeq = 0

    /// Per tab and site ("" for a page without an origin): the tag of the copy we left in that
    /// site's sessionStorage, and when it was written or last confirmed. One whose tag is not the
    /// tab's `routeTag` is stale. Entries go when their copy's lease is over.
    var routeCopies: [Int: [String: (tag: String, at: Date)]] = [:]

    /// When tab id's page last took, confirmed or was asked about its routes.
    var routeSeen: [Int: Date] = [:]

    /// The extension may lack our network rules (the call after a reconnect failed); sent again after the next call.
    var rulesStale = false

    /// Media features faked per tab (`emulate`), and where and when they were last sent: the page
    /// copy lives in one site's sessionStorage, with the route lease, so it is sent again after the
    /// tab moves to another site and renewed every routeRenew.
    var media: [Int: [String: String]] = [:]

    // Remember origins reached by old installed extensions that persisted overrides.
    var mediaCopies: [Int: Set<String>] = [:]

    var mediaSent: [Int: (origin: String, at: Date)] = [:]

    /// Per-site pacing for navigations; the client sleeps on the slots it hands out.
    let rate = Rate()

    /// The kind of bot check the page shows ("cloudflare", "captcha"…, "blocked" for a block page
    /// that no check follows), "" for none, "~" while loading.
    /// A captcha on a normal page (a login form) does not count: it needs a check-like title,
    /// an HTTP error, or a page with almost nothing else on it.
    let botJS = #"(function(){if(document.readyState!=='complete')return'~';var d=document,t=(d.title||'').trim(),st=(performance.getEntriesByType('navigation')[0]||{}).responseStatus||0,"#
        + #"n=d.querySelectorAll('a[href],button,input:not([type=hidden]),select,textarea').length,k='',"#
        + #"tm=/^(just a moment|bir dakika|attention required|checking your browser|access denied|please wait|one more step|are you a (robot|human)|security check|güvenlik doğrulamas)/i.test(t);"#
        + #"if(d.querySelector('#challenge-form,#challenge-running,#cf-challenge-running,#cf-please-wait,script[src*="/cdn-cgi/challenge-platform"]'))k='cloudflare';"#
        + #"else if(d.querySelector('#px-captcha'))k='perimeterx';"#
        + #"else if(d.querySelector('iframe[src*="hcaptcha.com"],iframe[src*="recaptcha"],iframe[src*="challenges.cloudflare.com"],.g-recaptcha,.h-captcha,.cf-turnstile'))k='captcha';"#
        + #"else if(d.querySelector('#cf-error-details,[data-translate="block_headline"],.cf-error-code')||(st===403&&/^(attention required|access denied)/i.test(t)))k='blocked';"#
        + #"else if(tm)k='bot check';return k&&(tm||st>=400||n<6)?k:''})()"#
}
