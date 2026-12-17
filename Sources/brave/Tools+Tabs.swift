import AppKit
import Foundation
import UniformTypeIdentifiers

// Tab tracking: ids, sync, reconnects, popups, the tabs tool, private windows and resize. Details: docs/dev/tabs.md.
extension Tools {

    func nextID(_ prefix: String) -> String {
        seq += 1
        return "\(prefix)\(session)\(seq)"
    }

    func clip(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n - 1)) + "…" : s }

    func gone(_ id: Int) -> ToolError {
        ToolError("Tab t\(id) is gone (closed, or changed outside this session); run `brave tabs` for current ids.", kind: "gone")
    }

    func sameHost(_ a: String, _ b: String) -> Bool {
        guard let ha = URLComponents(string: a)?.host, let hb = URLComponents(string: b)?.host else { return false }
        return ha == hb
    }

    func loadRestored() {
        guard !restoreLoaded else { return }
        restoreLoaded = true
        guard let d = FileManager.default.contents(atPath: statePath),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return }
        for v in j["h"] as? [[Any]] ?? [] {
            if v.count == 3, let id = v[0] as? Int, let u = v[1] as? String, let h = v[2] as? String { restored.append((id, u, h)) }
        }
        opened.formUnion(j["o"] as? [Int] ?? [])
        owners.restore(j["owners"] as? [String: String] ?? [:], opened: opened)
        shown.formUnion(j["s"] as? [Int] ?? [])
    }

    func saveState() {
        // A private tab's address stays off the disk.
        let h = tabs.values.compactMap { t in t.handle.map { [t.id, t.priv ? "" : t.url, $0] as [Any] } }
        let s = jsonString(["h": h, "owners": owners.saved(opened), "o": opened.filter { tabs[$0] != nil }.sorted(), "s": shown.filter { tabs[$0] != nil }.sorted()])
        pushAgents()
        guard s != savedState else { return }
        savedState = s
        try? s.write(toFile: statePath, atomically: true, encoding: .utf8)
    }

    /// The extension arms agent tabs' pages as they commit (console capture, dialog answers from
    /// the start of each load); it needs their Brave ids again after every reconnect.
    func pushAgents() {
        let xids = opened.compactMap { tabs[$0]?.xid }.sorted()
        let key = "\(brave.generation):\(xids)"
        guard key != sentAgents else { return }
        sentAgents = key
        brave.agents(xids)
    }

    /// Tabs an action opened (a target=_blank link, window.open): adopted as agent tabs when Brave
    /// names this tab their opener, or, when it names none, they opened in this tab's window at an
    /// address the page asked for. Never by position or timing alone. `link` is a link the click
    /// should have opened: Brave blocks that load from a dispatched click, so it is opened here,
    /// in the background, as a cmd-click would. `visible` is the tab that was visible in this
    /// window before the action; a popup Brave brought forward gives way to it again.
    func adoptPopups(_ id: Int, after n: Int?, link: String, asked: [String], visible: Int?, real: Bool = false, own: Bool = true, front: NSRunningApplication? = nil) -> String {
        guard let n, let t = tabs[id] else { return "" }
        func bare(_ u: String) -> String { u.components(separatedBy: "#")[0] }
        let want = Set((asked + (link.isEmpty ? [] : [link])).map(bare))
        var found: [Int] = []
        var waitedFor = Set<Int>()
        let shown = visible.flatMap { tabs[$0]?.xid } ?? -2
        let t0 = Date()
        // A new tab may not know its address yet: give it up to 1.5 s.
        while true {
            let list = brave.born(after: n)?.list ?? []
            var pending = false
            found = list.filter { b in
                if b.opener == t.xid { return true }
                // Brave names the window's selected tab as the opener of a tab that a trusted click
                // in another tab opened (seen: an agent tab's window.open, opener the user's tab).
                // Then, as with no opener, only the address the page asked for decides.
                if b.opener >= 0, !(real && b.opener == shown) { return false }
                guard b.wid == t.pos.wid else { return false }
                if b.url.isEmpty || b.url == "about:blank" { pending = true; waitedFor.insert(b.xid); return false }
                return want.contains(bare(b.url))
            }.map(\.xid)
            // A trusted click opens its tab itself, a moment after the page asked for it. So does an
            // in-page click within a few seconds of trusted input: the page still counts as activated.
            let coming = real ? !want.isEmpty : !link.isEmpty && Date().timeIntervalSince(t0) <= 0.4
            if !found.isEmpty || (!pending && !coming) || Date().timeIntervalSince(t0) > 1.5 { break }
            usleep(100_000)
        }
        if found.isEmpty, own, !link.isEmpty, waitedFor.isEmpty, let x = popup(t, link) {
            found = [x]
        }
        // Brave came forward with the tab it opened: the app that was in front goes back at once,
        // and again once the new page has loaded, should Brave have come forward late.
        func giveBack() { if !found.isEmpty, let front, front.bundleIdentifier != "com.brave.Browser" { front.activate() } }
        if !found.isEmpty { usleep(120_000) }
        giveBack()
        let out = adopt(found, source: t)
        giveBack()
        // Brave shows a popup it opened itself; the user keeps what they were looking at.
        if let v = visible, (try? sync(seen: false)) != nil, tabs[v]?.pos.wid == t.pos.wid,
           tabs.values.contains(where: { $0.pos.wid == t.pos.wid && $0.visible && opened.contains($0.id) && found.contains($0.xid ?? -1) }) {
            try? guardedOp(v) { try brave.select($0, $1) }
            try? sync()
        }
        return out
    }

    /// Makes the tabs with these Brave ids agent tabs and waits for their pages: " → opened tN: …" each.
    func adopt(_ xids: [Int], source: Tab, note: String = "") -> String {
        guard !xids.isEmpty, (try? sync()) != nil else { return "" }
        var out = ""
        for x in xids {
            guard let nid = tabs.values.first(where: { $0.xid == x && $0.priv == source.priv })?.id, !opened.contains(nid) else { continue }
            opened.insert(nid)
            owners.add(nid)
            saveState()
            let (text, _, status) = waitLoad(nid, marked: false, from: "about:blank", timeout: 10, grace: 4)
            let page = (try? passCheck(nid, text, status)) ?? text
            _ = try? agentCall(nid, ["op": "nop"])
            out += " → opened t\(nid): " + page + note
        }
        return out
    }

    static func allowedPopup(_ link: String) -> Bool {
        guard let url = URLComponents(string: link), let host = url.host, !host.isEmpty else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    // The extension can fall back to a normal window. Never give that fallback the URL.
    func popup(_ source: Tab, _ link: String) -> Int? {
        guard Self.allowedPopup(link), ext.checksXid,
              let p = try? brave.newTab(in: source.pos.wid, url: ""), let xid = p.xid else { return nil }
        let expected = Expect(count: -1, url: nil, xid: xid)
        guard p.ref.wid == source.pos.wid, let list = try? brave.listTabs(),
              list.contains(where: { $0.xid == source.xid && $0.ref.wid == source.pos.wid && $0.priv == source.priv }),
              list.contains(where: { $0.xid == xid && $0.ref == p.ref && $0.priv == source.priv }),
              (try? brave.setURL(p.ref, link, expected)) == true else {
            _ = try? brave.close(p.ref, expected)
            return nil
        }
        return xid
    }

    /// window.open calls Brave blocked (a dispatched click is no user gesture), opened here as
    /// background agent tabs when the action asked for it (--popups). The page gets no window
    /// handle back, so it loses window.opener; only http(s) addresses are opened.
    func openBlocked(_ id: Int, _ urls: [String]) -> String {
        guard let t = tabs[id] else { return "" }
        let ok = urls.filter(Self.allowedPopup)
        let xids = ok.prefix(3).compactMap { popup(t, $0) }
        return adopt(xids, source: t, note: " (no window.opener)")
    }

    /// With `seen` false the fresh addresses and titles do not count as read by this call, so a
    /// `--json` reply does not gain `url`/`title` from a check made only to confirm positions.
    func sync(seen: Bool = true) throws {
        loadRestored()
        let list = try brave.listTabs()
        var result: [Int: Tab] = [:]
        var slot = [Int?](repeating: nil, count: list.count)

        func assign(_ old: Tab, _ li: Int) {
            var t = old
            t.pos = list[li].ref
            t.url = list[li].url
            t.title = list[li].title
            t.visible = list[li].current
            t.xid = list[li].xid
            t.priv = old.priv || list[li].priv
            result[t.id] = t
            slot[li] = t.id
        }

        // Every listed tab has a fixed Brave id within one connection of the extension.
        var byXid: [Int: Int] = [:]
        for li in list.indices { if let x = list[li].xid { byXid[x] = li } }
        for old in tabs.values { if let x = old.xid, let li = byXid[x] { assign(old, li) } }

        // After a reconnect: worked-in tabs are found by the handle in the page, never by position.
        let looseOld = tabs.values.filter { result[$0.id] == nil && $0.handle != nil && $0.xid == nil }.sorted { $0.id < $1.id }
        if !looseOld.isEmpty {
            var probed: [Int: String] = [:]
            for old in looseOld {
                for li in list.indices where slot[li] == nil {
                    if probed[li] == nil {
                        probed[li] = (try? brave.js(list[li].ref, "window.__smcp?__smcp.h||'':''", Expect(count: -1, url: nil, xid: list[li].xid)))?.result ?? ""
                    }
                    if probed[li] == old.handle { assign(old, li); break }
                }
            }
        }
        for li in list.indices where slot[li] == nil {
            var id = nextTab, handle: String?
            // A private tab is saved without its address, so it can only match a private tab.
            let cands = restored.indices.filter { k in
                result[restored[k].id] == nil && (restored[k].url.isEmpty ? list[li].priv : sameHost(restored[k].url, list[li].url))
            }
            if !cands.isEmpty, let h = (try? brave.js(list[li].ref, "window.__smcp?__smcp.h||'':''", Expect(count: -1, url: nil, xid: list[li].xid)))??.result,
               !h.isEmpty, let k = cands.first(where: { restored[$0].handle == h }) {
                id = restored[k].id
                handle = h
                restored.remove(at: k)
            } else {
                nextTab += 1
            }
            let t = Tab(id: id, pos: list[li].ref, url: list[li].url, title: list[li].title, visible: list[li].current, handle: handle, xid: list[li].xid, priv: list[li].priv)
            result[t.id] = t
            slot[li] = t.id
        }

        // A tab in a window we know is private is private too.
        let pw = Set(result.values.filter(\.priv).map(\.pos.wid))
        for (k, t) in result where !t.priv && pw.contains(t.pos.wid) { result[k]?.priv = true }
        tabs = result
        owners.retain(Set(result.keys))
        order = slot.compactMap { $0 }
        if seen {
            seenURL.formUnion(result.keys)
            seenTitle.formUnion(result.keys)
        }
        counts = [:]
        for t in list { counts[t.ref.wid, default: 0] += 1 }
        synced = true
        saveState()
        if let c = current, tabs[c] == nil {
            current = nil
            defaultLost = true
        }
    }

    /// Closes tabs opened with `open` that no call has named for `limit` seconds, except
    /// visible ones in the user's windows and ones brought forward with `show`. Returns "tN url" for each closed tab.
    func reap(olderThan limit: TimeInterval, scoped: Bool = false) -> [String] {
        guard !opened.isEmpty, (try? sync()) != nil else { return [] }
        let now = Date()
        var closed: [String] = []
        for id in opened.sorted() where !scoped || owners.permits(id) {
            guard let t = tabs[id] else { continue }
            // A visible tab is the user's view, unless its window holds only agent tabs (open --window).
            let ownWindow = !tabs.values.contains { $0.pos.wid == t.pos.wid && !opened.contains($0.id) }
            if (t.visible && !ownWindow) || shown.contains(id) { continue }
            // A tab restored from an earlier daemon starts its clock now (limit 0: at idle exit).
            let last = lastUse[id] ?? (limit > 0 ? now : .distantPast)
            lastUse[id] = last
            guard now.timeIntervalSince(last) >= limit else { continue }
            if (try? guardedOp(id, { try brave.close($0, $1) })) != nil {
                tabs[id] = nil
                opened.remove(id)
                closed.append(t.priv ? "t\(id) (private)" : "t\(id) \(t.url)")  // goes to daemon.log
                if current == id { current = nil; defaultLost = true }
            }
        }
        if !closed.isEmpty { try? sync(); saveState(); pruneRoutes() }
        return closed
    }

    func resolve(_ a: [String: Any]) throws -> Int {
        _ = brave  // notices an extension reconnect before any position is used
        if !owners.active.isEmpty && !restoreLoaded { try sync() }
        if let raw = a["tab"] {
            let s = "\(raw)"
            guard let id = Int(s.hasPrefix("t") ? String(s.dropFirst()) : s) else {
                throw ToolError("Bad tab id \(s); use an id from `brave tabs`, like t3.")
            }
            callTab = id
            if tabs[id]?.xid == nil { try sync(); relisted = true }  // unknown, or unconfirmed since a reconnect
            else { try relistOnce() }
            guard tabs[id] != nil else {
                // Never let later calls without a tab fall back to the user's visible tab instead.
                if current == nil { defaultLost = true }
                throw gone(id)
            }
            guard owners.permits(id) else { throw ToolError("Tab t\(id) is outside this owner. Use brave tabs or open a new tab.", kind: "owner") }
            current = id
            defaultLost = false
            return id
        }
        opened = opened.filter { tabs[$0] != nil }
        let mine = opened.filter { owners.permits($0) }
        if mine.count > 1 {
            throw ToolError("Several tabs opened here are open (\(mine.sorted().map { "t\($0)" }.joined(separator: ", "))); put the tab id first: brave t3 <verb> (or set BRAVE_TAB=t3).")
        }
        if !owners.active.isEmpty, current == nil {
            if let id = mine.first { return try resolve(["tab": "t\(id)"]) }
            throw ToolError("This owner has no default tab. Use brave open or name a tab.", kind: "owner")
        }
        if let c = current {
            guard owners.permits(c) else { throw ToolError("Tab belongs to another owner", kind: "owner") }
            callTab = c
            if tabs[c] != nil, tabs[c]?.xid == nil { try sync(); relisted = true } else { try relistOnce() }
            guard tabs[c] != nil else { throw gone(c) }
            return c
        }
        if defaultLost { throw ToolError("The default tab was closed; put a tab id first (ids from `brave tabs`).") }
        try sync()
        guard let front = order.first(where: { tabs[$0]?.visible == true && owners.permits($0) }) else { throw ToolError("Brave has no open tab; use `brave open <url>`.") }
        current = front
        callTab = front
        return front
    }

    func expect(_ t: Tab, url: Bool = true) -> Expect {
        Expect(count: counts[t.pos.wid] ?? -1, url: url ? t.url : nil, xid: t.xid)
    }

    /// An extension without the tab-id check acts on whatever is at the position, so positions
    /// are re-read once per command. This only narrows the window to milliseconds.
    func relistOnce() throws {
        guard !ext.checksXid, !relisted else { return }
        relisted = true
        try sync(seen: false)
    }

    /// The tab as it is now. Reading `brave` first lets a reconnect (which re-syncs) happen
    /// before the position is taken; a tab still unconfirmed after one is re-matched first.
    func live(_ id: Int) throws -> Tab {
        _ = brave
        if tabs[id] != nil, tabs[id]?.xid == nil { try sync() }
        guard let t = tabs[id] else { throw gone(id) }
        return t
    }

    /// Runs `op` on the tab's position; Brave refuses if the tab is not what we expect,
    /// in which case positions are re-read and the call retried.
    func guardedOp(_ id: Int, _ op: (TabRef, Expect) throws -> Bool) throws {
        for _ in 0..<3 {
            if !ext.checksXid { try sync(seen: false) }
            let t = try live(id)
            if try op(t.pos, expect(t)) { return }
            try sync()
        }
        throw ToolError("Tab t\(id) keeps changing; run `brave tabs`.")
    }

    /// Runs JavaScript in the tab after Brave has verified it is the tab we mean.
    func exec(_ id: Int, _ code: String) throws -> String {
        for _ in 0..<3 {
            let t = try live(id)
            if let r = try brave.js(t.pos, code, expect(t)) {
                blocked.remove(id)  // the page answered, so no native dialog is holding it
                verifiedURL = t.url
                tabs[id]?.url = r.url
                seenURL.insert(id)
                return r.result
            }
            try sync()
        }
        throw ToolError("Tab t\(id) keeps changing; run `brave tabs`.")
    }

    /// JavaScript without the URL check, for polling while a navigation is in flight.
    func poll(_ id: Int, _ code: String) -> (url: String, result: String)? {
        guard let t = try? live(id) else { return nil }
        if let r = try? brave.js(t.pos, code, expect(t, url: false)) {
            tabs[id]?.url = r.url
            seenURL.insert(id)
            return r
        }
        try? sync()
        return nil
    }

    /// Runs `body(handle)` inside the page with the agent present and the handle verified.
    /// `body` is JS statements that return a JSON envelope string.
    func agent(_ id: Int, _ body: (String) -> String) throws -> [String: Any] {
        // A frame the extension cannot script (srcdoc, about:blank; `jsFrame`) is reached from
        // the top document: the code runs through the frame window's own Function.
        func run(_ expr: String) throws -> String {
            guard aeFrame != 0 else { return try exec(id, expr) }
            let r = try exec(id, frameJS(aeFrame, "return " + expr))
            if r == Tools.noFrame { throw ToolError("This frame cannot be reached (cross-origin, or the page blocks scripts).") }
            return r
        }
        for _ in 0..<4 {
            let h = tabs[id]?.handle
            let r = try run("(function(){if(!window.__smcp)return '\(PageAgent.absent)';\(body(h ?? ""))})()")
            if r == PageAgent.absent {
                let nh = h ?? nextID("h")
                // The main-world part is already in the page as the extension's main.js.
                let src = PageAgent.source
                let installed = aeFrame == 0
                    ? try exec(id, src + ";__smcp.h=\(jsonString(nh));'ok'")
                    : try exec(id, frameJS(aeFrame, src + ";__smcp.h=\(jsonString(nh));return 'ok'"))
                guard installed == "ok" else {
                    throw ToolError("Could not run script in this tab (still loading, showing a dialog, or not a web page).")
                }
                tabs[id]?.handle = nh
                continue
            }
            guard !r.isEmpty else { throw ScriptEmpty() }
            guard let env = (try? JSONSerialization.jsonObject(with: Data(r.utf8))) as? [String: Any] else {
                throw ToolError("Unexpected reply from page: \(clip(r, 120))")
            }
            if let m = env["m"] as? String {
                if tabs.values.contains(where: { $0.handle == m && $0.id != id }) {
                    // This position holds another tab we know: tabs moved since the last sync
                    // (same window count and URL, so Brave's check passed). Sync re-reads
                    // positions by Brave's tab id; nothing else needs forgetting.
                    try sync()
                    guard tabs[id] != nil else { throw gone(id) }
                } else {
                    // Agent left by an earlier session: adopt it.
                    let nh = h ?? nextID("h")
                    _ = try run("(__smcp.h=\(jsonString(nh)),'ok')")
                    tabs[id]?.handle = nh
                }
                continue
            }
            if let d = env["d"] as? [String] { dialogs += d }
            if let e = env["e"] as? String { throw ToolError(e) }
            return env
        }
        throw ToolError("Tab t\(id) keeps changing; run `brave tabs`.")
    }

    func agentCall(_ id: Int, _ op: [String: Any]) throws -> [String: Any] {
        // In the top document the call also names the route copy we stand behind for this tab
        // (`rt`): main.js drops any other before the op runs and says what it holds (`routeReport`).
        let top = ext.frame == 0 && aeFrame == 0
        do {
            let env = try agent(id) { h in
                var o = op
                o["h"] = h
                if top { o["rt"] = routeTag[id] ?? "" }
                // Old agents stay in open documents across daemon upgrades. Check before dispatch.
                let guardMode = op["background"] as? Bool == true
                    ? "if(!__smcp.background)return JSON.stringify({e:'reload this tab before using --background'})\n" : ""
                return guardMode + "return __smcp.call(\(jsonString(o)))"
            }
            if top, op["list"] == nil, let held = env["rt"] as? String { routeReport(id, held, env["u0"] as? String) }
            return env
        } catch is ScriptEmpty {
            throw ToolError("The page did not respond (still loading, showing a dialog, or not a web page).")
        }
    }

    func pick(_ a: [String: Any], _ keys: [String]) -> [String: Any] {
        var o: [String: Any] = [:]
        for k in keys { if let v = a[k] { o[k] = v } }
        return o
    }

    func page(_ op: String, _ a: [String: Any], _ keys: [String]) throws -> String {
        let id = try resolve(a)
        var o = pick(a, keys)
        o["op"] = op
        // Valid on one origin only: the agent checks it in the step that acts, and one from
        // before this check does not acknowledge it.
        let origin = a["origin"] as? String
        if let origin { o["o"] = origin }
        let frame = try frameOf(&o, id)
        let env = try inFrame(frame) { try agentCall(id, o) }
        if origin != nil, env["oo"] == nil { throw ToolError("this tab carries an older page agent; reload the tab and retry") }
        var v = env["v"] as? String ?? ""
        if op == "read", frame == 0, a["ref"] == nil, a["selector"] == nil { v += frameBlocks(id, o) }
        return v
    }

    func tabsTool(_ a: [String: Any]) throws -> String {
        switch a["action"] as? String ?? "list" {
        case "list":
            try sync()
            if order.isEmpty { return "(no tabs)" }
            var lines: [String] = []
            var lastWid: Int?
            for id in order where owners.permits(id) {
                guard let t = tabs[id] else { continue }
                if let lastWid, lastWid != t.pos.wid { lines.append("-- another window --") }
                lastWid = t.pos.wid
                let s = sleeping(t.url)
                lines.append("t\(id)\(t.visible ? "*" : "")\(opened.contains(id) ? " (agent)" : "")\(t.priv ? " (private)" : "")\(s != nil ? " (sleeping)" : "") \(clip(s?.title ?? t.title, 60)) | \(clip(s?.url ?? t.url, 120))")
            }
            return lines.isEmpty ? "(no tabs)" : lines.joined(separator: "\n")
        case "new":
            var url = a["url"] as? String ?? ""
            try noFile(url)
            if !url.isEmpty { url = Tools.withScheme(url) }
            let priv = a["private"] as? Bool ?? false
            try sync()
            // Prefer the current tab's window, but never mix private and normal tabs in one window.
            let cands = ([current].compactMap { $0 } + order).compactMap { tabs[$0] }.filter { $0.priv == priv }
            let pos: (ref: TabRef, xid: Int?)
            // A tab for a private window opens blank and gets its URL only once it is known to be
            // private: if the window is gone, `newtab` falls back to a normal one.
            var loadLater = false
            if priv, a["window"] as? Bool == true {
                pos = try openPrivateWindow(url)
            } else if !priv, a["window"] as? Bool == true {
                pos = try brave.newTab(in: nil, url: url)
            } else if priv, let wid = cands.first?.pos.wid {
                let p = try brave.newTab(in: wid, url: "")
                if p.ref.wid == wid {
                    pos = p
                    loadLater = !url.isEmpty
                } else {
                    _ = try? brave.close(p.ref, Expect(count: 1, url: nil, xid: p.xid))
                    pos = try openPrivateWindow(url)
                }
            } else if let wid = cands.first?.pos.wid {
                pos = try brave.newTab(in: wid, url: url)
            } else if priv {
                pos = try openPrivateWindow(url)
            } else {
                pos = try brave.newTab(in: nil, url: url)
            }
            try sync()
            // By Brave's tab id when it gave one: a position may already hold another tab.
            guard let id = (pos.xid != nil ? tabs.values.first { $0.xid == pos.xid } : tabs.values.first { $0.pos == pos.ref })?.id else { throw ToolError("Opened a tab but lost track of it; run `brave tabs`.") }
            if priv, tabs[id]?.priv != true {
                if let t = tabs[id] { _ = try? brave.close(t.pos, expect(t, url: false)) }
                try? sync()
                throw ToolError("Brave did not open the tab in a private window; closed it" + (loadLater ? ", nothing was loaded." : "."))
            }
            if loadLater { try guardedOp(id) { try brave.setURL($0, url, $1) } }
            current = id
            callTab = id
            defaultLost = false
            opened.insert(id)
            owners.add(id)
            saveState()
            var loaded = ""
            if !url.isEmpty {
                let (text, _, status) = waitLoad(id, marked: false, from: "about:blank", timeout: 15, grace: 8)
                // Unreachable host: Brave's error page, which no script can enter. Close the tab rather
                // than hand back an id for a page that is not there (scripts use `open --id-only`).
                let errorPage = peek(id)?.url.hasPrefix("brave-resource:") == true
                if text.hasPrefix("(page did not respond)") || errorPage {
                    if let t = tabs[id] { _ = try? brave.close(t.pos, expect(t, url: false)) }
                    opened.remove(id)
                    tabs[id] = nil
                    if current == id { current = nil }
                    saveState()
                    throw ToolError("Brave could not load \(clip(url, 120)) (unreachable host, or not a web page); closed the tab it opened.")
                }
                navigated = true
                loaded = ": " + (try passCheck(id, text, status))
            }
            // Stamp the page now, so the tab keeps its id even if the daemon restarts next.
            if !url.isEmpty { _ = try? agentCall(id, ["op": "nop"]) }
            return "opened t\(id)" + loaded
        case "close":
            guard a["tab"] != nil else { throw ToolError("close needs a tab id: brave t3 close.") }
            let previous = current, wasLost = defaultLost
            let id = try resolve(a)
            try guardedOp(id) { try brave.close($0, $1) }
            tabs[id] = nil
            // Closing a tab must not change which tab is the default, except to lose it.
            current = previous == id ? nil : previous
            defaultLost = previous == id || (previous == nil && wasLost)
            try sync()
            return "closed t\(id)"
        case "select":
            let id = try resolve(a)
            try guardedOp(id) { try brave.select($0, $1) }
            try sync()
            shown.insert(id)
            return "selected t\(id)"
        case "group", "ungroup":
            guard let ids = a["ids"] as? [String], !ids.isEmpty else { throw ToolError("Name agent tabs.") }
            try sync()
            let targets = try ids.map { raw -> Tab in
                guard let id = Int(raw.dropFirst()), let tab = tabs[id], tab.xid != nil,
                      opened.contains(id), owners.permits(id) else { throw ToolError("Expected an agent tab of this owner: \(raw)") }
                return tab
            }
            guard Set(targets.map { $0.pos.wid }).count == 1 else { throw ToolError("Group tabs in one window.") }
            let remove = a["action"] as? String == "ungroup"
            _ = try bridge.call("group", ["ids": targets.compactMap(\.xid), "w": targets[0].pos.wid, "remove": remove])
            try sync()
            return (remove ? "ungrouped " : "grouped ") + ids.joined(separator: ", ")
        case "handoff":
            let id = try resolve(a)
            guard opened.remove(id) != nil else { throw ToolError("Only agent tabs can be handed off.") }
            owners.release(id)
            shown.remove(id)
            lastUse[id] = nil
            return "handed off t\(id)"
        case "closeagents":
            let closed = reap(olderThan: 0, scoped: true)
            let kept = opened.filter { tabs[$0] != nil && owners.permits($0) }.sorted().map { "t\($0)" }
            return (closed.isEmpty ? "no agent tabs to close" : "closed " + closed.map { String($0.prefix { $0 != " " }) }.joined(separator: ", "))
                + (kept.isEmpty ? "" : "\n\u{1E}kept \(kept.joined(separator: ", ")) (on screen or shown; close them by id)")
        case "resize":
            return try resize(a)
        default:
            throw ToolError("action must be list, new, close or select.")
        }
    }

    /// A new private window: through the extension if Brave lets it, else File > New Private
    /// Window via Accessibility, then the window that was not there before.
    func openPrivateWindow(_ url: String) throws -> (ref: TabRef, xid: Int?) {
        if let r = brave.newPrivateWindow(url: url) { return r }
        let before = Set(try brave.listTabs().map(\.ref.wid))
        guard Capture.newPrivateWindow() else {
            throw ToolError("Opening a private window needs Accessibility permission for the app running brave (your terminal) (System Settings > Privacy & Security > Accessibility).")
        }
        for _ in 0..<30 {
            usleep(100_000)
            // A new window that is not private is someone else's: it never gets the URL.
            if let t = try brave.listTabs().first(where: { !before.contains($0.ref.wid) && $0.priv }) {
                if !url.isEmpty { _ = try brave.setURL(t.ref, url, Expect(count: -1, url: nil, xid: t.xid)) }
                return (t.ref, t.xid)
            }
        }
        throw ToolError("Brave opened a private window, but the extension cannot see it: at brave://extensions, turn on Allow in Private in the Details of Brave CLI Bridge.")
    }
}
