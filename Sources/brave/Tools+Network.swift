import AppKit
import Foundation
import UniformTypeIdentifiers

// Routes, mocks, global rules, emulate and the shutdown that clears them. Details: docs/dev/extension.md.
extension Tools {
    /// How long a page applies routes it has not heard about: longer than the daemon lives
    /// without commands plus `routeRenew` and a margin, so a running daemon's routes never lapse.
    static let routeLease = Daemon.idleLimit + 7 * 60

    /// After a call, a routed tab whose page has not confirmed its routes for this long is renewed.
    static let routeRenew: TimeInterval = 5 * 60

    static func origin(_ url: String?) -> String? {
        guard let c = URLComponents(string: url ?? ""), let h = c.host else { return nil }
        return "\(c.scheme ?? "")://\(h)" + (c.port.map { ":\($0)" } ?? "")
    }

    func describe(_ r: [String: Any]) -> String {
        let p = (r["p"] as? String ?? "") + (r["g"] as? Bool == true ? " (global" + (r["doc"] as? Bool == true ? ", pages too)" : ")") : "")
        let hdr = { (k: String, label: String) -> String in
            let l = (r[k] as? [[String]] ?? []).map { $0[1].isEmpty ? "-\($0[0])" : "\($0[0]): \($0[1])" }
            return l.isEmpty ? "" : " \(label) " + l.joined(separator: ", ")
        }
        switch r["k"] as? String {
        case "block": return r["off"] as? Bool == true ? "\(p) → blocked (network offline)" : "\(p) → blocked"
        case "lag": return "\(p) → slowed \(r["ms"] as? Int ?? 0) ms (network slow)"
        case "redirect": return "\(p) → redirect \(r["to"] as? String ?? "")"
        case "headers": return "\(p) →" + hdr("hq", "request") + hdr("hs", "response")
        default:
            let s = r["s"] as? Int ?? 200
            let body = [101, 204, 205, 304].contains(s) ? "no body" : "\(r["n"] as? Int ?? 0) B body"
            return "\(p) → \(s) \(r["t"] as? String ?? "") (\(body)" + ((r["delay"] as? Double).map { ", \(Int($0 * 1000)) ms delay" } ?? "") + ")" + hdr("hs", "headers")
        }
    }

    /// A route pattern as a regex for the extension's rules: a glob ('*' = anything) matches
    /// the whole URL, text without '*' anywhere, re:REGEX is passed on.
    static func ruleRegex(_ p: String) -> String {
        if p.hasPrefix("re:") { return String(p.dropFirst(3)) }
        var out = ""
        for ch in p {
            if ch == "*" { out += ".*" } else if ".+?^${}()|[]\\/".contains(ch) { out += "\\" + String(ch) } else { out.append(ch) }
        }
        return p.contains("*") ? "^" + out + "$" : out
    }

    static let contentTypes = ["json": "application/json", "js": "text/javascript", "javascript": "text/javascript", "css": "text/css", "html": "text/html; charset=utf-8", "text": "text/plain; charset=utf-8", "xml": "application/xml", "svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp", "woff2": "font/woff2", "mp4": "video/mp4"]

    /// The `--global` routes of every tab as extension rules, plus one rule per plain mock that
    /// sends requests carrying its secret marker (added by main.js) to the mock server. No
    /// "object": Brave drops a rule whose list has it next to other types.
    func networkRules() -> [[String: Any]] {
        var out: [[String: Any]] = []
        var types = Set<String>()
        for r in routes.values.flatMap({ $0 }) where r["g"] as? Bool != true && r["k"] as? String == "mock" {
            let t = ["xmlhttprequest", "other"]
            types.formUnion(t)
            out.append(["action": ["type": "redirect", "redirect": ["url": (r["url"] as? String ?? "") + "/p"]],
                        "condition": ["regexFilter": "[?&]" + Tools.marker(r), "resourceTypes": t]])
        }
        for r in routes.values.flatMap({ $0 }) where r["g"] as? Bool == true {
            var t = ["sub_frame", "stylesheet", "script", "image", "font", "xmlhttprequest", "ping", "media", "websocket", "other"]
            if r["doc"] as? Bool == true { t.insert("main_frame", at: 0) }
            types.formUnion(t)
            let hs = { (k: String) in (r[k] as? [[String]] ?? []).map { h -> [String: Any] in
                h[1].isEmpty ? ["header": h[0], "operation": "remove"] : ["header": h[0], "operation": "set", "value": h[1]] } }
            let action: [String: Any]
            switch r["k"] as? String {
            case "block": action = ["type": "block"]
            case "redirect": action = ["type": "redirect", "redirect": ["url": r["to"] as? String ?? ""]]
            case "headers":
                var x: [String: Any] = ["type": "modifyHeaders"]
                if !hs("hq").isEmpty { x["requestHeaders"] = hs("hq") }
                if !hs("hs").isEmpty { x["responseHeaders"] = hs("hs") }
                action = x
            default: action = ["type": "redirect", "redirect": ["url": r["data"] as? String ?? (r["url"] as? String ?? "") + "/g"]]
            }
            out.append(["action": action, "condition": ["regexFilter": Tools.ruleRegex(r["p"] as? String ?? ""), "resourceTypes": t]])
        }
        if out.isEmpty { return [] }
        // Our own answers must not be redirected again. Brave ignores every rule when an allow
        // rule names no resource types.
        out.append(["action": ["type": "allow"], "condition": ["regexFilter": "^http://127\\.0\\.0\\.1:474[0-9][0-9]/m/", "resourceTypes": Array(types)]])
        return out
    }

    /// The query parameter main.js adds to a request a plain mock answers: the mock's secret id.
    static func marker(_ r: [String: Any]) -> String {
        "__smcp_m=" + ((r["url"] as? String ?? "").split(separator: "/").last.map(String.init) ?? "")
    }

    /// The tab's own routes as main.js takes them (its fetch/XHR).
    func pageRoutes(_ list: [[String: Any]]) -> [[String: Any]] {
        list.filter { $0["g"] as? Bool != true }.map { r in
            var o: [String: Any] = ["p": r["p"] ?? "", "k": r["k"] ?? "mock"]
            for k in ["to", "hq", "hs", "ms", "off"] { if let v = r[k] { o[k] = v } }
            if r["k"] as? String == "mock" {
                o["mk"] = Tools.marker(r); o["hs"] = nil
                // main.js asks the extension for the answer (`mu`); the marker is for what it cannot (sync XHR).
                if let u = r["url"] as? String { o["mu"] = u + "/p" }
            }
            return o
        }
    }

    /// Routes of tabs that are gone (closed, or lost track of): their mocks are dropped, and
    /// their --global rules too (unless `send` is false: the caller sends the rules). A lost
    /// tab's page keeps its copy only until its lease ends or we contact it again: then no
    /// tag names it and main.js drops it.
    func pruneRoutes(send: Bool = true) {
        netSeen = netSeen.filter { tabs[$0.key] != nil }
        let dead = Set(routes.keys).union(routeTag.keys).union(routeCopies.keys).union(routeSeen.keys).filter { tabs[$0] == nil }
        guard !dead.isEmpty else { return }
        for id in dead {
            for r in routes[id] ?? [] { if let u = r["url"] as? String { mocks.remove(url: u) } }
            routes[id] = nil
            routeTag[id] = nil
            routeCopies[id] = nil
            routeSeen[id] = nil
        }
        if send { _ = try? bridge.call("rules", ["rules": networkRules()], timeout: 5) }
    }

    /// A new tag for tab id's page routes after a change (none when it has no page routes), so
    /// copies of the old list, on this site or one the tab has left, are no longer named.
    func retag(_ id: Int) {
        if pageRoutes(routes[id] ?? []).isEmpty { routeTag[id] = nil; return }
        routeSeq += 1
        routeTag[id] = "\(session).\(routeSeq)"
    }

    /// Records what tab id's page on `url`'s site (the tab's address when nil) holds now: a copy
    /// tagged `tag`, or none ('' or nil). Copies whose lease is over are dropped from the record.
    func noteCopy(_ id: Int, _ url: String?, _ tag: String?) {
        let now = Date()
        var c = (routeCopies[id] ?? [:]).filter { now.timeIntervalSince($0.value.at) < Tools.routeLease }
        c[Tools.origin(url ?? tabs[id]?.url) ?? ""] = (tag ?? "").isEmpty ? nil : (tag!, now)
        routeCopies[id] = c.isEmpty ? nil : c
        routeSeen[id] = routeTag[id] == nil && c.isEmpty ? nil : now
    }

    /// Sends all routes to the extension, and tab `id`'s to its page. Returns a note when the
    /// page runs a main.js from before route leases.
    @discardableResult
    func applyRoutes(page id: Int?) throws -> String? {
        pruneRoutes(send: false)  // closed tabs; the rules go out next
        do {
            _ = try bridge.call("rules", ["rules": networkRules()])
        } catch let e as ToolError {
            if e.msg.hasPrefix("unknown op") { throw ToolError("The Brave CLI Bridge extension is out of date; update it with `make install`.") }
            if let m = e.msg.firstMatch(of: #/The header `([^`]+)` is not recognized/#) {
                throw ToolError("Brave lets extensions change only standard headers, and \(m.1) is not one (custom X- headers are refused)")
            }
            throw ToolError("Brave refused the route: \(e.msg)")
        }
        rulesStale = false
        guard let id else { return nil }
        return try sendRoutes(id)
    }

    /// Puts tab id's page routes, tag and a fresh lease into its page (an empty list clears the
    /// copy). A main.js from before leases answers without its state: it gets the bare list,
    /// which it keeps until the tab's session ends, and the result says so.
    func sendRoutes(_ id: Int) throws -> String? {
        let list = pageRoutes(routes[id] ?? [])
        let lease = Int(Tools.routeLease * 1000)
        var env = try agentCall(id, ["op": "route", "list": ["o": routeTag[id] ?? "", "t": lease, "l": list]])
        var note: String?
        if !(env["v"] is [String: Any]) {
            env = try agentCall(id, ["op": "route", "list": list])
            if !list.isEmpty { note = "this page runs a main.js from before route leases (reload it, or update the extension with `make install`): its routes outlive the daemon" }
        }
        noteCopy(id, env["u"] as? String, routeTag[id])
        return note
    }

    /// `brave route`: mock, block, redirect or rewrite headers of the tab's requests, of every
    /// kind: fetch/XHR, scripts, styles, images, fonts, media, frames, and with --doc the page.
    func route(_ a: [String: Any]) throws -> String {
        let id = try resolve(a)
        let list = routes[id] ?? []
        let action = a["action"] as? String ?? "list"
        var head: String
        var next = list
        var added: [String: Any]?
        switch action {
        case "add":
            guard mocks.start() else { throw ToolError("route cannot answer requests: ports \(MockServer.ports) are all in use") }
            let p = a["pattern"] as? String ?? ""
            var r: [String: Any] = ["p": p]
            let net = a["net"] as? String
            if let net { r["net"] = net }
            if a["global"] as? Bool == true { r["g"] = true }
            if a["doc"] as? Bool == true { r["doc"] = true }
            if let hq = a["hq"] as? [[String]] { r["hq"] = hq }
            if let hs = a["hs"] as? [[String]] { r["hs"] = hs }
            var m = MockServer.Mock()
            if net == "offline" { r["k"] = "block"; r["off"] = true }
            else if net == "slow" { r["k"] = "lag"; r["ms"] = a["ms"] as? Int ?? 0 }
            else if a["block"] as? Bool == true { r["k"] = "block" }
            else if let to = a["to"] as? String { r["k"] = "redirect"; r["to"] = to }
            else if a["status"] == nil, a["body"] == nil, a["body64"] == nil, a["ctype"] == nil, a["latency"] == nil, r["hq"] != nil || r["hs"] != nil {
                r["k"] = "headers"
            } else {
                let body = (a["body64"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data((a["body"] as? String ?? "").utf8)
                var ct = a["ctype"] as? String
                if let c = ct { ct = Tools.contentTypes[c.lowercased()] ?? c }
                if ct == nil { ct = body.first.map { $0 == UInt8(ascii: "{") || $0 == UInt8(ascii: "[") } == true ? "application/json" : "text/plain; charset=utf-8" }
                m.headers = [("Content-Type", ct!)]
                for h in r["hs"] as? [[String]] ?? [] where !h[1].isEmpty {
                    m.headers.removeAll { $0.0.lowercased() == h[0].lowercased() }
                    m.headers.append((h[0], h[1]))
                }
                m.status = a["status"] as? Int ?? 200
                m.body = body
                m.delay = a["latency"] as? Double ?? 0
                r["k"] = "mock"; r["s"] = m.status; r["t"] = ct; r["n"] = body.count
                if m.delay > 0 { r["delay"] = m.delay }
            }
            if r["k"] as? String == "mock" {
                r["url"] = mocks.add(m)
                // Brave keeps a page that is not on this Mac from loading http://127.0.0.1, which is
                // where a --global rule would send its request. A plain 200 goes into the rule itself.
                if r["g"] as? Bool == true, m.status == 200, m.delay == 0, m.headers.count == 1, m.body.count <= 64 << 10 {
                    r["data"] = "data:" + m.headers[0].1.replacingOccurrences(of: " ", with: "") + ";base64," + m.body.base64EncodedString()
                }
            }
            added = r
            // network offline/slow keep one entry each, apart from the user's own routes.
            if let net { next.removeAll { $0["net"] as? String == net } } else { next.removeAll { $0["p"] as? String == p && $0["net"] == nil } }
            next.append(r)
            head = net == "offline" ? "t\(id) offline: the page's fetch/XHR fail, navigator.onLine is false"
                : net == "slow" ? "t\(id) slow: the page's fetch/XHR wait \(r["ms"] as? Int ?? 0) ms before they are sent"
                : "routed " + describe(r)
            if r["g"] as? Bool == true, r["k"] as? String == "mock", r["data"] == nil {
                head += "\n\u{1E}answered from 127.0.0.1 (a status, delay, header or a body over 64 KB): Brave lets only pages served from this Mac load that; other pages wait for it"
            }
            if r["g"] as? Bool == true { head += "\n\u{1E}--global: this applies to every Brave tab, the user's too, until `unroute`, t\(id) closes or the daemon exits" }
        case "remove":
            if let net = a["net"] as? String {
                guard list.contains(where: { $0["net"] as? String == net }) else { return "t\(id) was not " + (net == "offline" ? "offline" : "slowed") }
                next.removeAll { $0["net"] as? String == net }
                head = net == "offline" ? "t\(id) online again" : "t\(id) no longer slowed"
            } else if let p = a["pattern"] as? String {
                guard list.contains(where: { $0["p"] as? String == p && $0["net"] == nil }) else {
                    throw ToolError("no route \(p) on t\(id)" + (list.isEmpty ? "" : "; routes: " + list.compactMap { $0["p"] as? String }.joined(separator: ", ")))
                }
                next.removeAll { $0["p"] as? String == p && $0["net"] == nil }
                head = "removed route \(p)"
            } else {
                head = list.isEmpty ? "no routes" : "removed \(list.count) route\(list.count == 1 ? "" : "s")"
                next = []
            }
        default:
            // Asking the page first makes main.js drop a copy we do not stand behind (a stale one,
            // an earlier daemon's), so the list is what applies. A main.js from before leases cannot
            // tell them apart: when it holds routes and we have none for it, they are cleared.
            if let env = try? agentCall(id, ["op": "route"]), let n = env["v"] as? Int, n > 0, routeTag[id] == nil {
                _ = try? agentCall(id, ["op": "route", "list": [Any]()])
            }
            return list.isEmpty ? "no routes on t\(id)" : list.map(describe).joined(separator: "\n")
        }
        routes[id] = next.isEmpty ? nil : next
        let oldTag = routeTag[id]
        retag(id)
        var note: String?
        do {
            note = try applyRoutes(page: id)
        } catch {
            routes[id] = list.isEmpty ? nil : list
            routeTag[id] = oldTag
            if let u = added?["url"] as? String { mocks.remove(url: u) }
            _ = try? applyRoutes(page: id)
            throw error
        }
        for r in list where !next.contains(where: { $0["url"] as? String == r["url"] as? String }) {
            if let u = r["url"] as? String { mocks.remove(url: u) }
        }
        return head + (note.map { "\n\u{1E}" + $0 } ?? "")
    }

    /// After a load in tab `id`: its fetch/XHR routes live in the site's sessionStorage, so a
    /// new site needs them again, and a stale copy left on this site is replaced or cleared.
    /// Dialogs answered in another tab than the call's are labelled.
    func reapplyRoutes(_ id: Int) {
        let n = dialogs.count
        _ = try? sendRoutes(id)
        if id != current, dialogs.count > n { for i in n..<dialogs.count { dialogs[i] = "(t\(id)) " + dialogs[i] } }
    }

    /// What main.js said about tab id's route copy before a call ran (it has just dropped any
    /// copy we did not name): it holds our tag, renewed, or none.
    func routeReport(_ id: Int, _ held: String, _ url: String?) {
        guard routeTag[id] != nil || routeCopies[id] != nil else { return }
        noteCopy(id, url, held)
    }

    /// After any call, for each tab with routes or with copies left on other sites: one now on
    /// a site without its current routes (a click, a script, the user) gets them; a stale copy
    /// on this site is cleared; and one not heard from for `routeRenew` is asked again, which
    /// renews the lease or drops a stale copy wherever the tab is now.
    func followRoutes() {
        if rulesStale {
            rulesStale = false  // once: an extension without the op keeps failing
            _ = try? bridge.call("rules", ["rules": networkRules()], timeout: 5)
        }
        let now = Date()
        for id in Set(routeTag.keys).union(routeCopies.keys).sorted() where tabs[id] != nil {
            if let c = routeCopies[id] {
                let live = c.filter { now.timeIntervalSince($0.value.at) < Tools.routeLease }
                routeCopies[id] = live.isEmpty ? nil : live
            }
            let tag = routeTag[id]
            guard tag != nil || routeCopies[id] != nil else { routeSeen[id] = nil; continue }  // nothing left anywhere
            if routeCopies[id]?[Tools.origin(tabs[id]?.url) ?? ""]?.tag != tag { reapplyRoutes(id) }
            else if now.timeIntervalSince(routeSeen[id] ?? .distantPast) > Tools.routeRenew, !blocked.contains(id) { renewRoutes(id) }
        }
    }


    func emulate(_ a: [String: Any]) throws -> String {
        let id = try resolve(a)
        let f = a["off"] as? Bool == true ? nil : a["features"] as? [String: String]
        let n = try sendMedia(id, f)
        media[id] = f
        guard let f else { return "t\(id) emulates nothing (the page's own media again)" }
        let names = [f["scheme"], f["motion"] == "reduce" ? "reduced-motion" : f["motion"] == nil ? nil : "motion", f["media"]].compactMap { $0 }
        var out = "t\(id) emulating " + names.joined(separator: ", ")
        out += " (\(n.rules) stylesheet\(n.rules == 1 ? "" : "s") rewritten"
        if n.skipped > 0 { out += "; \(n.skipped) cross-origin left as they are" }
        return out + "; matchMedia too)"
    }

    /// Sends the tab's media features (nil: none) to main.js in its page. Rewritten and skipped sheets.
    @discardableResult
    func sendMedia(_ id: Int, _ f: [String: String]?) throws -> (rules: Int, skipped: Int) {
        let payload: Any = f.map { ["f": $0, "t": Int(Tools.routeLease * 1000)] as [String: Any] } ?? NSNull()
        let r = try exec(id, Tools.mainCall("setMedia", [payload]))
        guard let j = (try? JSONSerialization.jsonObject(with: Data(r.utf8))) as? [String: Any] else {
            throw ToolError("This page has no main.js from the Brave CLI Bridge extension (reload the tab, or update the extension with `make install`).")
        }
        if let e = j["e"] as? String { throw ToolError(e.contains("setMedia") ? "The extension's main.js predates emulate; update it with `make install`, then reload the tab." : e) }
        let v = j["v"] as? [String: Any] ?? [:]
        let origin = Tools.origin(tabs[id]?.url) ?? ""
        if f == nil {
            mediaCopies[id]?.remove(origin)
            if mediaCopies[id]?.isEmpty == true { mediaCopies[id] = nil }
        } else { mediaCopies[id, default: []].insert(origin) }
        mediaSent[id] = f == nil ? nil : (origin, Date())
        return (v["r"] as? Int ?? 0, v["s"] as? Int ?? 0)
    }

    /// After each call: tabs that moved to another site get their media features again (a page
    /// loaded since started without them), and long-lived ones a fresh lease.
    func followMedia() {
        for (id, origins) in mediaCopies where media[id] == nil {
            guard let t = tabs[id] else { mediaCopies[id] = nil; continue }
            if origins.contains(Tools.origin(t.url) ?? ""), !blocked.contains(id) { _ = try? sendMedia(id, nil) }
        }
        for (id, f) in media {
            guard let t = tabs[id] else { media[id] = nil; mediaSent[id] = nil; continue }
            let o = Tools.origin(t.url) ?? ""
            if id != callTab, let s = mediaSent[id], s.origin == o, Date().timeIntervalSince(s.at) < Tools.routeRenew { continue }
            if blocked.contains(id) { continue }
            _ = try? sendMedia(id, f)
        }
    }

    /// Between calls that name the tab: asks its page (wherever the tab is now, the user may
    /// have moved it) to renew the copy we name and drop any other. Runs main.js's check
    /// directly, without the agent (nothing injected, no dialogs taken). A routed page left
    /// without its routes gets them again.
    func renewRoutes(_ id: Int) {
        let tag = routeTag[id] ?? ""
        routeSeen[id] = Date()  // tried: not again for routeRenew, whatever the answer
        guard let r = try? exec(id, Tools.mainCall("rchk", [tag])),
              let j = (try? JSONSerialization.jsonObject(with: Data(r.utf8))) as? [String: Any],
              let held = j["v"] as? String else { return }  // no main.js, or one from before leases
        noteCopy(id, nil, held)  // exec has refreshed the tab's address
        if held != tag { reapplyRoutes(id) }
    }

    /// JS for the extension's isolated world that runs one main.js op and returns its reply
    /// (`{"v":…}`, `{"e":…}` for an op main.js lacks), or '' when the page has no main.js.
    /// It skips the agent and its handle check: only for ops that are safe in any tab.
    static func mainCall(_ op: String, _ args: [Any]) -> String {
        let q = jsonString(["op": op, "a": args])
        return "(function(){var r='',h=function(e){r=e.detail};document.addEventListener('__smcp_r',h);"
            + "document.dispatchEvent(new CustomEvent('__smcp_q',{detail:\(jsonString(q))}));document.removeEventListener('__smcp_r',h);return r})()"
    }

    /// The daemon is exiting, and its routes end with it: clears this daemon's copies in the
    /// pages of tabs that have routes or copies of ours, and its network rules, within `budget`
    /// seconds (each call is short: a tab behind a dialog must not hold up the exit). main.js
    /// drops only copies tagged by this daemon; one from before leases has its bare list cleared.
    /// Only tabs whose position Brave's tab id confirms are reached. Copies it cannot reach
    /// (sites the tab is not on now, a page that did not answer) lapse with their lease, or are
    /// dropped when a later daemon contacts the tab.
    func shutdown(budget: TimeInterval) {
        let end = Date().addingTimeInterval(budget)
        func left() -> Double { min(1, end.timeIntervalSinceNow) }
        let ids = Set(routeTag.keys).union(routeCopies.keys).union(media.keys).filter { tabs[$0] != nil }.sorted()
        let rules = !networkRules().isEmpty
        guard (!ids.isEmpty || rules), bridge.connected else { return }
        var cleared = 0
        if !ids.isEmpty {
            // Fresh positions by Brave's tab id: one short call instead of a sync.
            var at: [Int: (w: Int, i: Int)] = [:]
            if let r = try? bridge.call("tabs", [:], timeout: left()), let l = r["ok"] as? [[String: Any]] {
                for t in l { if let x = t["id"] as? Int, let w = t["w"] as? Int, let i = t["i"] as? Int { at[x] = (w, i) } }
            }
            for id in ids where left() > 0.05 {
                guard let t = tabs[id] else { continue }
                // Only where Brave's tab id confirms the position: a main.js call arms dialog
                // answering in the page it reaches, which must never be another tab.
                guard let x = t.xid, let pos = at[x] else { continue }
                func run(_ code: String) -> String? {
                    (try? bridge.call("run", ["w": pos.w, "i": pos.i, "n": -1, "u": "*", "x": x, "code": code], timeout: left()))?["ok"] as? String
                }
                if media[id] != nil { _ = run(Tools.mainCall("setMedia", [NSNull()])) }
                guard let r = run(Tools.mainCall("rchk", ["", session + "."])) else { continue }
                if r.hasPrefix("{\"v\"") { cleared += 1 }
                else if r.hasPrefix("{\"e\""), run(Tools.mainCall("setRoutes", [[Any]()])) != nil { cleared += 1 }
            }
        }
        if rules, left() > 0.05 { _ = try? bridge.call("rules", ["rules": []], timeout: left()) }
        log("exit: route copies cleared in \(cleared) of \(ids.count) tab\(ids.count == 1 ? "" : "s") (where held)" + (rules ? "; network rules cleared" : ""))
    }

    /// Cookies of the tab's site: through the extension (all, HttpOnly too), else `document.cookie`.
    /// `act`: list (or get with `name`), set, del, clear; dump and load serve `brave state`.
    func cookies(_ a: [String: Any]) throws -> String {
        let id = try resolve(a)
        let act = a["act"] as? String ?? "list"
        var m: [String: Any] = ["act": act]
        for k in ["name", "value", "domain", "list"] { if let v = a[k] { m[k] = v } }
        var reply: [String: Any]?
        var tries = 0
        while reply == nil {
            let t = try live(id)
            // `expect` carries this exact URL, so the extension checks the origin as it acts.
            if let want = a["origin"] as? String, let on = Tools.origin(t.url), on != want { throw ToolError("the tab is on \(on), not \(want)") }
            if a["origin"] != nil, Tools.origin(t.url) == nil { throw ToolError("state needs an http(s) page in the tab") }
            let r = try ext.cookies(t.pos, expect(t), m)
            if r["no"] != nil { break }  // a private tab whose cookie store Brave does not name
            if r["stale"] == nil { reply = r; break }
            tries += 1
            if tries == 3 { throw ToolError("Tab t\(id) keeps changing; run `brave tabs`.") }
            try sync()
        }
        let full = reply != nil
        if reply == nil {
            if m["domain"] != nil { throw ToolError("--domain is not available in this private window; only the page's own cookies are visible") }
            let v = try page("cookies", a.merging(m) { $1 }, ["act", "name", "value", "list"])
            reply = (try? JSONSerialization.jsonObject(with: Data(v.utf8))) as? [String: Any] ?? [:]
        }
        let host = URL(string: tabs[id]?.url ?? "")?.host ?? "this site"
        let partial = full ? "" : "\n\u{1E}HttpOnly cookies are not visible here (a private window whose cookie store the extension cannot reach)"
        if act == "load" { return "set \(reply?["ok"] as? Int ?? 0) cookies" + partial }
        let list = reply?["ok"] as? [[String: Any]] ?? []
        if act == "dump" {
            let d = try JSONSerialization.data(withJSONObject: list, options: [.sortedKeys, .withoutEscapingSlashes])
            return String(decoding: d, as: UTF8.self) + partial
        }
        let name = a["name"] as? String
        func line(_ c: [String: Any]) -> String {
            var v = c["value"] as? String ?? ""
            if v.count > 120 { v = v.prefix(119) + "…" }
            var s = "\(c["name"] as? String ?? "") = \(v)"
            if let d = c["domain"] as? String { s += "  \(d)\(c["path"] as? String ?? "/")" }
            if c["httpOnly"] as? Bool == true { s += " httpOnly" }
            if c["secure"] as? Bool == true { s += " secure" }
            if let e = c["exp"] as? Double {
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM-dd"
                s += " until " + f.string(from: Date(timeIntervalSince1970: e))
            } else if c["domain"] != nil { s += " session" }
            return s
        }
        switch act {
        case "set":
            guard let c = list.first else { throw ToolError("Brave did not set cookie \(name ?? "")") }
            return "set " + line(c)
        case "del", "clear":
            if list.isEmpty, let name { throw ToolError("no cookie \(name) on \(host)" + partial.replacingOccurrences(of: "\n\u{1E}", with: "; ")) }
            return (act == "del" ? "deleted \(name ?? "")" : "cleared \(list.count) cookie\(list.count == 1 ? "" : "s") of \(host)") + partial
        default:
            if let name {
                guard let c = list.first else { throw ToolError("no cookie \(name) on \(host)" + partial.replacingOccurrences(of: "\n\u{1E}", with: "; ")) }
                let v = c["value"] as? String ?? ""
                let max = a["max_chars"] as? Int ?? 6000
                return max > 0 && v.count > max ? String(v.prefix(max)) + "\n\u{1E}… \(v.count - max) more chars (--max 0 for all)" : v
            }
            if list.isEmpty { return "(no cookies on \(host))" + partial }
            return list.map(line).joined(separator: "\n") + "\n\u{1E}\(list.count) cookie\(list.count == 1 ? "" : "s") on \(a["domain"] as? String ?? host)" + partial
        }
    }
}
