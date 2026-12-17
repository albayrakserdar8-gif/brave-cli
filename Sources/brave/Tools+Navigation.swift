import AppKit
import Foundation
import UniformTypeIdentifiers

// Loading and navigation waits, bot checks, pacing slots and settle. Details: docs/dev/page-agent.md.
extension Tools {

    struct PageState {
        /// document.readyState, or "old" for a document marked before navigating away,
        /// or "leaving" once it has started to unload.
        let ready: String
        let url: String
        /// HTTP status of the document, 0 when unknown.
        let status: Int
        /// False when nothing on the page has changed since the last act call.
        let changed: Bool
        let title: String
        /// Brave's URL for the tab, which already shows a navigation that has not committed.
        let tabURL: String

        private func bare(_ u: String) -> String {
            var b = u.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? u
            if b.hasSuffix("/") { b.removeLast() }
            return b
        }

        /// Brave is heading somewhere else but still shows this document.
        var pending: Bool { !tabURL.isEmpty && bare(tabURL) != bare(url) && !url.hasPrefix("brave-resource:") }
    }

    var stateJS: String {
        "(window.__smcpOld===\(mark)?'old':window.__smcp&&__smcp.bye&&Date.now()-__smcp.bye<10000?'leaving':document.readyState)+'\\n'+location.href+'\\n'+((performance.getEntriesByType('navigation')[0]||{}).responseStatus||0)+'\\n'+(window.__smcp&&__smcp.fx===0?0:1)+'\\n'+document.title"
    }

    func peek(_ id: Int) -> PageState? {
        guard let r = poll(id, stateJS) else { return nil }
        let f = r.result.split(separator: "\n", maxSplits: 4, omittingEmptySubsequences: false)
        guard f.count == 5 else { return nil }
        tabs[id]?.title = String(f[4])
        seenTitle.insert(id)
        return PageState(ready: String(f[0]), url: String(f[1]), status: Int(f[2]) ?? 0, changed: f[3] != "0", title: String(f[4]), tabURL: r.url)
    }

    /// Waits for a navigation to finish. With `marked`, the old document carries a marker,
    /// so any unmarked document is the new one; otherwise a change away from `from` is.
    /// `stuck` means nothing happened: the marked document stayed and Brave was not
    /// heading anywhere.
    func waitLoad(_ id: Int, marked: Bool, from: String?, timeout: Double, grace: Double = 1.2) -> (text: String, stuck: Bool, status: Int) {
        let start = Date()
        var moved = false
        var stuck = false
        var inPage = false
        var last: PageState?
        // A loaded page is accepted only once it is still there, at the same address, a moment
        // later: some pages redirect again by script right after loading.
        var settled: String?
        while true {
            let t = Date().timeIntervalSince(start)
            guard tabs[id] != nil else { return ("lost track of the tab while it was loading; run `brave tabs`", false, 0) }
            if let s = peek(id) {
                last = s
                // A load Brave saves as a download leaves the page where it was (marked, or
                // "leaving" after its beforeunload).
                if (s.ready == "old" || s.ready == "leaving"), s.url == from || marked, let n = dlBase, t > 0.3,
                   let tab = tabs[id], let now = brave.downloads(tab.pos, xid: tab.xid), now > n {
                    download = true
                    stuck = true
                    // The page stays: its beforeunload no longer means it is leaving.
                    _ = poll(id, "if(window.__smcp)__smcp.bye=0;''")
                    break
                }
                if s.ready == "old" {
                    // Same document, new address: an in-page navigation (fragment, pushState).
                    if let from, s.url != from { inPage = true; break }
                    if t > grace && !s.pending { stuck = true; break }
                } else if s.ready != "leaving" {
                    if marked || s.url != from { moved = true }
                    // Accept "interactive" after a few seconds: some pages never finish loading.
                    if (s.ready == "complete" && (moved || t > grace)) || (s.ready == "interactive" && moved && t > 4) {
                        if settled == s.url || t > timeout { break }
                        settled = s.url
                        usleep(250_000)
                        continue
                    }
                    settled = nil
                }
            } else {
                moved = true
            }
            if t > timeout { break }
            usleep(t < 1 ? 60_000 : 150_000)
        }
        defer { mark += 1 }
        guard let last else { return ("(page did not respond)", false, 0) }
        if last.ready == "old" { _ = poll(id, "delete window.__smcpOld;''") }
        tabs[id]?.title = last.title
        seenTitle.insert(id)
        var note = ""
        if stuck { note = download ? " (a download, no navigation)" : " (no navigation happened)" }
        else if last.ready == "old" && !inPage { note = " (the new page has not arrived yet)" }
        else if last.ready != "complete" && last.ready != "old" { note = " (still loading)" }
        let status = last.status != 0 ? last.status : tabs[id].map { brave.status($0.pos, xid: $0.xid) } ?? 0
        if status >= 400 { note += " (HTTP \(status))" }
        return ((last.title.isEmpty ? "" : clip(last.title, 80) + " | ") + clip(last.url, 200) + note, stuck, status)
    }


    /// A tab put to sleep by the Tab Sleeper extension is a data: page with the original
    /// address in its fragment (`#tabsleeper&u=…&t=…`).
    func sleeping(_ url: String) -> (title: String, url: String)? {
        guard url.hasPrefix("data:"), let r = url.range(of: "#tabsleeper&") else { return nil }
        let q = URLComponents(string: "?" + url[r.upperBound...])?.queryItems ?? []
        guard let u = q.first(where: { $0.name == "u" })?.value, !u.isEmpty else { return nil }
        return (q.first(where: { $0.name == "t" })?.value ?? "", u)
    }

    /// Brave never lets extensions into file:// pages, so brave cannot work in them.
    func noFile(_ url: String) throws {
        if url.lowercased().hasPrefix("file:") {
            throw ToolError("Brave does not let extensions into file:// pages; serve the folder over HTTP instead, e.g. (cd DIR && python3 -m http.server 8765 --bind 127.0.0.1), then open http://127.0.0.1:8765/FILE")
        }
    }

    func navigate(_ a: [String: Any]) throws -> String {
        guard var url = a["url"] as? String, !url.isEmpty else { throw ToolError("url required") }
        try noFile(url)
        let id = try resolve(a)
        // Mark the current document so the wait below cannot mistake it for the new one.
        mark += 1
        let from: String
        do {
            from = try exec(id, "window.__smcpOld=\(mark);location.href")
        } catch let e as ToolError {
            // A blank tab (about:blank, a new tab) is out of the extension's reach; just load.
            let cur = tabs[id]?.url ?? ""
            guard cur.isEmpty || cur.hasPrefix("about:") || cur.hasPrefix("favorites:"), !["back", "forward", "reload"].contains(url) else { throw e }
            from = cur
        }
        switch url {
        case "back", "forward":
            // A history of one entry has nowhere to go; say so at once instead of waiting.
            if try exec(id, "history.length<=1?(delete window.__smcpOld,'no'):(history.\(url)(),'')") == "no" {
                return "no \(url) history; still on " + (tabs[id]?.url ?? "")
            }
        case "reload": _ = try exec(id, "location.reload();''")
        default:
            url = Tools.withScheme(url)
            try guardedOp(id) { try brave.setURL($0, url, $1) }
        }
        usleep(100_000)
        let (text, _, status) = waitLoad(id, marked: true, from: url == "reload" ? nil : from, timeout: 15, grace: 1.5)
        navigated = true
        if !["back", "forward", "reload"].contains(url), let s = peek(id), s.url.hasPrefix("brave-resource:") {
            throw ToolError("Brave could not open \(clip(url, 120)) (\(clip(s.title, 60))); the tab now shows Brave's error page.")
        }
        // Nothing answered: usually Brave's error page (unreachable host), which no script can enter.
        if text.hasPrefix("(page did not respond)") {
            try? sync()
            let t = tabs[id]
            throw ToolError("Brave could not load \(clip(url, 120)): the page did not respond" + (t.map { "; the tab shows \(jsonString(clip($0.title, 60))) | \(clip($0.url, 120))" } ?? ""))
        }
        return try passCheck(id, text, status)
    }

    /// A URL as typed (`cimri.com/arama?q=a:b`) with its scheme: http for this machine, https
    /// for the rest; one that has a scheme (or is about:, data:, blob:, javascript:) as it is.
    static func withScheme(_ url: String) -> String {
        let l = url.lowercased()
        if l.contains("://") || ["about:", "data:", "blob:", "javascript:"].contains(where: { l.hasPrefix($0) }) { return url }
        let host = l.prefix { !"/?#".contains($0) }
        let local = host == "localhost" || host.hasPrefix("localhost:") || host.hasPrefix("127.") || host.hasPrefix("[::1]")
        return (local ? "http://" : "https://") + url
    }

    /// localhost, 127.*, ::1: a server on this machine (URL.host, with or without brackets).
    static func isLoopback(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "localhost" || h == "::1" || h == "[::1]" || h.wholeMatch(of: #/127(\.\d+){3}/#) != nil
    }


    func host(_ id: Int) -> String { URL(string: tabs[id]?.url ?? "")?.host ?? "" }

    /// After a load: a bot-check page that passes by itself is waited out (the result then
    /// describes the real page); one that does not is an error naming the tab, so `&&` chains stop.
    /// Either way the site is paced more slowly for the rest of the session. A block page is an
    /// error at once, and the site's loads are refused for 15 min. `status` is waitLoad's.
    func passCheck(_ id: Int, _ text: String, _ status: Int) throws -> String {
        var text = text
        let h = host(id)
        if status == 429 || status == 503 { text += rate.backoff(host: h) }
        guard let k = poll(id, botJS)?.result, !k.isEmpty, k != "~" else { return text }
        if k == "blocked" {
            let site = h.isEmpty ? "the site" : rate.hold(host: h, for: 900)
            throw ToolError("t\(id): \(site) blocked this browser (block page\(status >= 400 ? ", HTTP \(status)" : "")). Waiting, solving or reloading will not clear it; do not retry or re-submit. Tell the user."
                + (h.isEmpty ? "" : " Loads of \(site) are held for 15 min (brave rate \(site) reset ends that)."), kind: "blocked")
        }
        let what = ["cloudflare": "Cloudflare check", "perimeterx": "PerimeterX check"][k] ?? k
        let limit: Double = k == "cloudflare" || k == "bot check" ? 20 : 10
        let start = Date()
        var clear = 0
        while Date().timeIntervalSince(start) < limit {
            usleep(400_000)
            guard tabs[id] != nil else { throw gone(id) }
            let r = poll(id, botJS)?.result
            clear = r == "" ? clear + 1 : 0
            if clear >= 2, let s = peek(id) {
                tabs[id]?.title = s.title
                tabs[id]?.url = s.url
                seenTitle.insert(id)
                seenURL.insert(id)
                let st = s.status >= 400 ? " (HTTP \(s.status))" : ""
                // Backoff counts from now, after the wait.
                return (s.title.isEmpty ? "" : clip(s.title, 80) + " | ") + clip(s.url, 200) + st + " (passed a \(what))" + rate.backoff(host: h)
            }
        }
        throw ToolError("t\(id): \(what) on \(h) did not clear in \(Int(limit)) s\(rate.backoff(host: h)). Show it to the user (brave t\(id) show), ask them to solve it, then: brave t\(id) wait --load", kind: "check")
    }

    /// Answers the client before a navigation: how long to wait for this site's next slot.
    func reserve(_ a: [String: Any]) -> [String: Any] {
        var u = a["url"] as? String ?? ""
        if ["", "back", "forward", "reload"].contains(u) {
            guard a["tab"] != nil || current != nil, let id = try? resolve(a) else { return ["wait": 0] }
            u = tabs[id]?.url ?? ""
        } else { u = Tools.withScheme(u) }
        guard let h = URL(string: u)?.host else { return ["wait": 0] }
        // After a block page the site is held: no new loads or reloads (back and forward still go).
        if !["back", "forward"].contains(a["url"] as? String ?? ""), let held = rate.heldFor(host: h) {
            return ["wait": 0, "held": held.secs, "site": held.key]
        }
        func rule(_ k: String) -> Rate.Rule? { (a[k] as? [Double]).flatMap { $0.count == 2 ? Rate.Rule(lo: $0[0], hi: $0[1]) : nil } }
        // A site without a rule still gets 2-4 s between loads (its first load goes at once); a server
        // on this machine does not.
        let floor = Tools.isLoopback(h) ? nil : Rate.Rule(lo: 2, hi: 4)
        guard let r = rate.reserve(host: h, override: rule("delay"), fallback: rule("fallback") ?? floor) else { return ["wait": 0] }
        return ["wait": r.wait, "site": r.key]
    }

    /// What `settle` saw right after an action. `act` builds the result line from it, never by
    /// looking into the agent's text, which carries page-controlled names and values.
    enum Settled: Equatable {
        /// The page or its address changed; `title | url` of where it is now, and its HTTP status.
        case navigated(String, Int)
        /// Nothing on the page reacted (judged only for clicks, keys, hovers, drags, submits).
        case unchanged
        /// Same page: changed in place, or not judged.
        case same
    }

    /// Reports a navigation the action caused, so the model need not look.
    func settle(_ id: Int, href: String, tabURL: String, wasReady: Bool, twice: Bool) -> Settled {
        var changed = true
        for wait: useconds_t in twice ? [120_000, 250_000] : [120_000] {
            usleep(wait)
            // A failed peek can just mean the window's tab count changed (poll has re-synced): look
            // again before calling it a navigation.
            guard let s = peek(id) ?? peek(id) else { let w = waitLoad(id, marked: false, from: href, timeout: 10); return .navigated(w.text, w.status) }
            if s.url != href || s.ready == "leaving" || (wasReady && s.ready != "complete") {
                let w = waitLoad(id, marked: false, from: href, timeout: 10)
                return w.stuck && download ? .same : .navigated(w.text, w.status)
            }
            if s.tabURL != tabURL {
                // Brave has the new address but still shows the old document: mark it and wait.
                mark += 1
                _ = poll(id, "if(location.href===\(jsonString(href)))window.__smcpOld=\(mark);''")
                let (text, stuck, status) = waitLoad(id, marked: true, from: href, timeout: 10, grace: 1.5)
                return stuck ? .same : .navigated(text, status)
            }
            changed = s.changed
        }
        // Synthetic events are ignored by some pages; tell the model when nothing reacted.
        return twice && !changed ? .unchanged : .same
    }

    /// Prefixes the refs in an agent result from a child frame with the frame's alias
    /// (`e5` → `f1e5`), as `read` showed them. Names, values, roles and option texts come from
    /// the page, so a ref counts only where the agent writes one: outside JSON strings, after
    /// one of the agent's own lead-ins, and in its shape (`e5 role "name"`, `! e5: …`, `ref e5 is …`).
    static func frameRefs(_ s: String, _ alias: String) -> String {
        // Scalars, not Characters: a quote followed by a combining mark is still a quote.
        let c = Array(s.unicodeScalars)
        func at(_ k: Int, _ w: String) -> Bool {
            let u = Array(w.unicodeScalars)
            return k >= 0 && k + u.count <= c.count && c[k..<k + u.count].elementsEqual(u)
        }
        func before(_ i: Int, _ w: String) -> Bool { at(i - w.unicodeScalars.count, w) }
        let leads = ["\n", ", ", ": ", "clicked ", "dragged ", "hovered ", "filled ", "typed into ", "scrolled ", " to ", " in ", " on "]
        // ` role words "` after the ref, as desc() writes it.
        func desc(_ j: Int) -> Bool {
            func word(_ u: Unicode.Scalar) -> Bool { u != "\"" && !u.properties.isWhitespace }
            var k = j, words = 0
            while k + 1 < c.count, c[k] == " " {
                if c[k + 1] == "\"" { return words > 0 }
                guard word(c[k + 1]) else { return false }
                k += 1
                while k < c.count, word(c[k]) { k += 1 }
                words += 1
            }
            return false
        }
        func isRef(_ i: Int) -> Bool {
            var j = i + 1
            while j < c.count, ("0"..."9").contains(c[j]) { j += 1 }
            guard j > i + 1 else { return false }
            // `ref e5 is stale`, and a failed field of a form: `! e5: …`.
            if before(i, "ref ") { return at(j, " is ") }
            if (i == 2 && at(0, "! ")) || before(i, "\n! ") { return desc(j) || at(j, ": ") }
            return desc(j) && (i == 0 || leads.contains { before(i, $0) })
        }
        var out = String.UnicodeScalarView()
        var quoted = false
        var i = 0
        while i < c.count {
            let ch = c[i]
            if quoted {
                out.append(ch)
                if ch == "\\", i + 1 < c.count, c[i + 1] != "\n" { out.append(c[i + 1]); i += 2; continue }
                // JSON.stringify escapes newlines, so a raw one always ends a stray quote.
                if ch == "\"" || ch == "\n" { quoted = false }
            } else {
                if ch == "\"" { quoted = true }
                else if ch == "e", isRef(i) { out.append(contentsOf: alias.unicodeScalars) }
                out.append(ch)
            }
            i += 1
        }
        return String(out)
    }
}
