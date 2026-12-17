import AppKit
import Foundation
import UniformTypeIdentifiers

// act (in-page, trusted and --os input), wait, js and cookies. Details: docs/dev/page-agent.md, docs/dev/input-and-capture.md.
extension Tools {
    /// Sets the viewport of the tab's window to W x H. Only in a window that holds nothing but
    /// tabs opened with `open`, so the user's own windows never change size.
    func resize(_ a: [String: Any]) throws -> String {
        guard let w = a["width"] as? Int, let h = a["height"] as? Int else { throw ToolError("width and height required") }
        let id = try resolve(a)
        try sync()
        guard var t = tabs[id] else { throw gone(id) }
        // Resizing resizes the whole window: a tab that shares one with the user's tabs (or with
        // other agent tabs) first moves into a window of its own.
        var moved = ""
        guard opened.contains(id) else { throw ToolError("Only tabs opened by brave can be resized.") }
        // A Brave window cannot be narrower than 500 px, a popup window (no tab strip) can: a
        // narrower viewport moves the tab into one.
        let shares = tabs.values.contains(where: { $0.pos.wid == t.pos.wid && $0.id != id }), narrow = w < 500
        if shares || narrow {
            guard !t.priv else {
                throw ToolError(shares ? "t\(id) is a private tab in a shared window; open one with `brave open URL --private --window` and resize that."
                                : "a private tab cannot be made narrower than 500 px (that needs a window of another kind, and Brave does not move private tabs)")
            }
            let cur = try live(id), before = cur.pos.wid
            try brave.moveToWindow(cur.pos, xid: cur.xid, popup: narrow)
            try sync()
            guard let now = tabs[id] else { throw gone(id) }
            t = now
            if now.pos.wid != before { moved = "moved t\(id) to a window of its own · " }
        }
        func size() throws -> [Int] {
            // The outer size comes from the extension: Brave's fingerprinting protection makes a
            // page's outerWidth/outerHeight its inner size plus a few random pixels.
            let v = try exec(id, "[innerWidth,innerHeight].join(',')").split(separator: ",").compactMap { Int($0) }
            guard v.count == 2, let o = brave.windowSize(t.pos.wid) else { throw ToolError("Could not read the window size (page not responding).") }
            return [o.width, o.height] + v
        }
        // The window frame includes the toolbar: aim the outer size at viewport + chrome, twice
        // because the chrome can change with the width (a toolbar that wraps).
        // Brave re-lays out its toolbar a moment after a resize, so measure until it settles.
        func settled() throws -> [Int] {
            var v = try size()
            for _ in 0..<6 {
                usleep(150_000)
                let n = try size()
                if n == v { break }
                v = n
            }
            return v
        }
        var v = try size()
        for _ in 0..<3 {
            if v[2] == w && v[3] == h { break }
            try sync(seen: false)
            guard let now = tabs[id], now.xid == t.xid, now.pos.wid == t.pos.wid, opened.contains(id),
                  !tabs.values.contains(where: { $0.pos.wid == t.pos.wid && $0.id != id }) else {
                throw ToolError("The window changed before resize.")
            }
            try brave.resize(t.pos.wid, xid: t.xid, width: w + v[0] - v[2], height: h + v[1] - v[3])
            usleep(200_000)
            v = try settled()
        }
        let note = v[2] == w && v[3] == h ? "" : " (asked \(w)x\(h); the screen or Brave's minimum window size limits it)"
        return moved + "t\(id) viewport \(v[2])x\(v[3])" + note
    }

    /// Why trusted input is not available right now; nil when it is.
    func cdpDown() -> String? {
        if !Cdp.quiet() { return "Brave was started without \(Cdp.flag), so trusted input would put a debugging bar in every window. Ask the user to run `brave relaunch` (it restarts Brave)" }
        if !brave.cdpReady { return "the Brave CLI Bridge extension has no debugger permission yet; update it with `make install`" }
        return nil
    }

    /// Whether this action goes through the debugger: one of `Cdp.auto` while trusted input is
    /// available, or asked for with --cdp (then anything in the way is an error, kind `setup`).
    func usesCdp(_ action: String, _ a: [String: Any]) throws -> Bool {
        let asked = a["cdp"] as? Bool == true
        if a["os"] as? Bool == true || a["synthetic"] as? Bool == true { return false }
        guard asked || Cdp.auto.contains(action) else { return false }
        var why: String?
        var kind = "error"
        if !Cdp.auto.contains(action), !Cdp.onRequest.contains(action) { why = "\(action) has no --cdp mode; drop --cdp" }
        else if a["fields"] != nil { why = "--cdp fills one field at a time: fill R TEXT --cdp" }
        else if let down = cdpDown() { why = "--cdp: " + down; kind = "setup" }
        if let why {
            if asked { throw ToolError(why, kind: kind) }
            return false
        }
        return true
    }

    /// Trusted mouse and keyboard input through the extension's debugger, sent to the tab where it
    /// is: Brave is not raised, no tab is selected and the pointer stays put. nil: this target is
    /// one for the in-page action (not asked with --cdp). Delivery is checked by `cdpFinish`.
    func cdpAct(_ id: Int, _ action: String, _ a: [String: Any]) throws -> (String, [String: Any])? {
        let asked = a["cdp"] as? Bool == true
        var o = pick(a, ["ref", "x", "y", "selector", "action", "text", "submit", "background", "to", "to_sel"])
        o["op"] = "tin"
        let aimed = o["ref"] != nil || o["selector"] != nil || o["x"] != nil
        var frame = try frameOf(&o, id)
        // Keys without a target go where focus is: the frame of the last targeted action.
        if !aimed, action == "key" || action == "type" { frame = focusFrame[id] ?? 0 }
        let token = UUID().uuidString
        if frame != 0, aimed {
            _ = try agentCall(id, ["op": "fprep"])
            o["ftok"] = token
        }
        let env = try inFrame(frame) { try agentCall(id, o) }
        let verified = verifiedURL
        func back(_ why: String) throws -> (String, [String: Any])? {
            _ = try? inFrame(frame) { try agentCall(id, ["op": "tout"]) }
            if asked { throw ToolError(why) }
            return nil
        }
        // A page from before this build carries an agent without the op.
        guard let g = env["v"] as? [String: Any] else { return try back("reload this tab before using --cdp") }
        var x = g["x"] as? Double, y = g["y"] as? Double
        var iw = g["iw"] as? Double ?? 0, ih = g["ih"] as? Double ?? 0
        let d = g["d"] as? String ?? ""
        let note = g["note"] as? String ?? ""
        if g["off"] != nil { return try back("--cdp: \(d) is outside the visible page") }
        if let cover = g["cover"] as? String, ["click", "dblclick", "rclick", "hover", "type", "fill", "drag"].contains(action) {
            return try back("\(d) is covered by \(cover) at its centre, where a real click would land. Close what covers it, or drop --cdp.")
        }
        // A target in a frame: its point is the frame's place in the page plus the point inside it.
        var shift = (x: 0.0, y: 0.0)
        if frame != 0, aimed {
            guard g["top"] as? Int == 1 else { return try back("--cdp reaches frames directly in the page, not frames inside frames; drop --cdp") }
            var at: [String: Any]?
            for _ in 0..<8 where at == nil {
                at = try agentCall(id, ["op": "fwhere", "tok": token, "px": x ?? 0, "py": y ?? 0])["v"] as? [String: Any]
                if at == nil { usleep(30_000) }
            }
            guard let at, let fx = at["x"] as? Double, let fy = at["y"] as? Double else { return try back("--cdp could not find where the frame sits in the page; drop --cdp") }
            if at["off"] != nil { return try back("--cdp: the frame is outside the visible page") }
            if let cover = at["cover"] as? String { return try back("the frame is covered by \(cover) where a real click would land. Close what covers it, or drop --cdp.") }
            shift = (fx, fy)
            if let px = x, let py = y { x = fx + px; y = fy + py }
            else { x = fx + (at["w"] as? Double ?? 0) / 2; y = fy + (at["h"] as? Double ?? 0) / 2; iw = 0; ih = at["h"] as? Double ?? ih }
        }
        if aimed { focusFrame[id] = frame }
        // A real click on a new-tab link makes Brave open the tab in front and come forward itself
        // (seen: the app activated). The in-page click opens such a link in the background instead.
        if !asked, let p = g["p"] as? String, !p.isEmpty { return try back("") }
        let text = a["text"] as? String ?? ""
        // In a tab the user can see, the gesture plays at a person's pace with a drawn pointer.
        let dpr = g["dpr"] as? Double
        let shown = g["vis"] != nil && dpr != nil
        func point() throws -> (Double, Double) {
            guard let x, let y else {
                _ = try? agentCall(id, ["op": "tout"])
                throw ToolError("pass a ref, --sel or --xy (find the element with read -q \"…\")")
            }
            return (x, y)
        }
        var cmds: [Cdp.Cmd]
        var what: String
        switch action {
        case "click": let p = try point(); cmds = Cdp.click(p.0, p.1); what = "clicked " + d
        case "dblclick": let p = try point(); cmds = Cdp.click(p.0, p.1, count: 2); what = "double-clicked " + d
        case "rclick": let p = try point(); cmds = Cdp.click(p.0, p.1, right: true); what = "right-clicked " + d
        case "hover": let p = try point(); cmds = Cdp.hover(p.0, p.1); what = "hovered " + d
        case "type", "fill":
            // Checkboxes, selects, sliders and pickers are set by the in-page action, which knows them.
            if x == nil ? g["ed"] == nil : g["tx"] == nil { return try back("--cdp \(action) needs a text field") }
            cmds = []
            if let x, let y, action == "fill" || g["fo"] == nil {
                cmds += Cdp.click(x, y)
                // The click put the caret where it landed; typing appends.
                if action == "type" { cmds += try Cdp.key("cmd+ArrowDown") }
            }
            var typed = action == "fill" ? try Cdp.fill(text, keys: shown) : try Cdp.type(text)
            if !cmds.isEmpty, !typed.isEmpty { typed[0]["w"] = 120 }
            cmds += typed
            if a["submit"] != nil { cmds += try Cdp.key("Enter") }
            what = (action == "fill" ? "filled " : "typed into ") + d
        case "key":
            guard let k = a["key"] as? String else { throw ToolError("key required") }
            cmds = []
            if let x, let y, g["fo"] == nil { cmds += Cdp.click(x, y) }
            // A key sent in the same instant as the click that focuses its target can be lost to the
            // page's own handling of that click (seen: MUI's slider ignored Right, then took it alone).
            var keys = try Cdp.key(k)
            if !cmds.isEmpty { keys[0]["w"] = 120 }
            cmds += keys
            what = "key " + k
        case "scroll":
            cmds = Cdp.wheel(x ?? iw / 2, y ?? ih / 2, dy: (a["dy"] as? NSNumber)?.doubleValue ?? (ih * 0.8).rounded())
            what = ""
        case "drag":
            let p = try point()
            var q: [String: Any] = ["op": "geom"]
            if let r = o["to"] { q["ref"] = r } else { q["selector"] = o["to_sel"] }
            guard let t = try inFrame(frame, { try agentCall(id, q) })["v"] as? [String: Any], let tx = t["x"] as? Double, let ty = t["y"] as? Double else {
                return try back("drag needs --to: a ref or a CSS selector to drop on")
            }
            cmds = Cdp.drag(p.0, p.1, toX: shift.x + tx, toY: shift.y + ty)
            what = "dragged \(d) to \(t["d"] as? String ?? "the target") (pointer events)"
        default:
            return try back("\(action) has no --cdp mode; drop --cdp")
        }
        var leftAt: (x: Double, y: Double)?
        if shown, let dpr {
            var rng = SystemRandomNumberGenerator()
            let r = Cdp.shown(cmds, from: pointer[id], dpr: dpr, height: frame == 0 ? ih : .infinity, rng: &rng)
            cmds = r.cmds
            leftAt = r.at
        }
        var fail: String?
        do {
            try guardedOp(id) { pos, e in
                guard let r = try brave.cdp(pos, e, Cdp.held(cmds)) else { return false }
                fail = r.fail
                return true
            }
        } catch let e as CdpRefused {
            verifiedURL = verified
            return try back("--cdp: Brave refused the debugger for this tab (\(e.why)); another extension's frame in the page, often a password manager's, does that. Drop --cdp.")
        }
        if let leftAt { pointer[id] = leftAt }
        verifiedURL = verified
        if let fail {
            _ = try? inFrame(frame) { try agentCall(id, ["op": "tout"]) }
            verifiedURL = verified
            throw ToolError("\(action): Brave did not take the input (\(fail)). It may still arrive: check the page before retrying.")
        }
        usleep(60_000)
        var e = env
        if g["fr"] != nil { e["nocheck"] = true }
        e["note"] = note
        e["frame"] = frame
        if let verb = ["click": "clicked ", "dblclick": "double-clicked ", "rclick": "right-clicked ", "hover": "hovered "][action] { e["verb"] = verb }
        return (what + note, e)
    }

    /// After a debugger action that left the page in place: fails unless the page saw trusted
    /// input, and returns the result as the in-page action words it (the target as it is named
    /// now, the field's value, what a key did, the scroll position).
    func cdpFinish(_ id: Int, _ a: [String: Any], _ result: String, _ env: [String: Any]) throws -> String {
        let action = a["action"] as? String ?? ""
        if action == "scroll" { usleep(300_000) }
        let frame = env["frame"] as? Int ?? 0
        guard let out = (try? inFrame(frame) { try agentCall(id, ["op": "tout", "action": action, "key": a["key"] as? String ?? ""]) })?["v"] as? [String: Any] else { return result }
        // Refs in a frame's answer are named as the model knows them (f1e7).
        func named(_ s: String) -> String {
            guard frame != 0, let alias = frameIDs[id]?.firstIndex(of: frame).map({ "f\($0 + 1)" }) else { return s }
            return Tools.frameRefs(s, alias)
        }
        // A wheel over a page with nothing to scroll may never reach it as an event: the position says what happened.
        if action != "scroll", env["nocheck"] == nil, out["nw"] == nil, out["hit"] as? Int != 1 {
            throw ToolError("\(action): the page did not see the input arrive where it was aimed. It may be late or have gone elsewhere: check the page, then retry once; if it fails again add --synthetic.")
        }
        if out["bl"] != nil { throw ToolError("--background refused a new tab or window, a focus request or a system panel; page handlers may have run. Check the page; to let it open, repeat without --background (a new tab is reported as → opened tN)") }
        let note = env["note"] as? String ?? ""
        switch action {
        case "scroll": return out["s"] as? String ?? "scrolled"
        case "type", "fill": return named((out["f"] as? String).map { (action == "fill" ? "filled " : "typed into ") + $0 + note } ?? result)
        case "key": return named("key " + (a["key"] as? String ?? "") + (out["k"] as? String ?? "") + note)
        default:
            if let verb = env["verb"] as? String, let d = out["d"] as? String { return named(verb + d + note) }
            return named(result)
        }
    }

    func act(_ a: [String: Any]) throws -> String {
        guard let action = a["action"] as? String else { throw ToolError("action required") }
        let background = a["background"] as? Bool == true
        if background && a["os"] as? Bool == true { throw ToolError("--background cannot use --os") }
        let id = try resolve(a)
        if action == "select", a["os"] as? Bool == true { throw ToolError("select does not take --os") }
        if action == "wait" { return try waitFor(id, a) }
        if action == "dialog" {
            try sync(seen: false)
            if background, blocked.contains(id) { throw ToolError("--background cannot answer a native dialog") }
            if !background, let r = try nativeDialog(id, a["text"] as? String ?? "accept") { return r }
        }
        // Tabs Brave creates from here on may be popups of this action (adoptPopups).
        let mayPop = ["click", "dblclick", "key"].contains(action) || a["submit"] != nil
        var viaCdp = try usesCdp(action, a)
        let quiet = background
        if mayPop && !quiet { try sync(seen: false) }
        let bornN = mayPop && !quiet ? brave.born(after: nil)?.n : nil
        let dlN = mayPop && !quiet ? tabs[id].flatMap { brave.downloads($0.pos, xid: $0.xid) } : nil
        dlBase = dlN
        defer { dlBase = nil }
        let visBefore = tabs[id].flatMap { t in tabs.values.first { $0.pos.wid == t.pos.wid && $0.visible }?.id }
        var result: String
        var env: [String: Any]
        var frame = 0
        var done: (String, [String: Any])?
        // A window.open from a trusted click brings Brave forward with its new tab; the app in front goes back.
        let trusted = viaCdp || (mayPop && !quiet && cdpDown() == nil)
        let front = trusted ? NSWorkspace.shared.frontmostApplication : nil
        if viaCdp {
            done = try cdpAct(id, action, a)
            viaCdp = done != nil
        }
        if let done {
            (result, env) = done
            frame = env["frame"] as? Int ?? 0
            if frame != 0 {
                // Page changes are judged by the top document.
                env["u"] = tabs[id]?.url ?? ""
                env["u0"] = env["u"]
                env["r"] = "complete"
            }
        } else if action == "upload" || action == "drop" {
            var o = pick(a, ["ref", "selector", "x", "y", "background"])
            o["op"] = "act"
            o["action"] = action
            if let t = a["text"] as? String, !t.isEmpty { o["files"] = try files(t) }
            if let t = a["dtext"] as? String { o["text"] = t }
            env = try agentCall(id, o)
            result = env["v"] as? String ?? "ok"
        } else if a["os"] as? Bool == true {
            (result, env) = try osAct(id, action, a)
        } else {
            var o = pick(a, ["action", "ref", "x", "y", "text", "key", "dy", "fields", "selector", "to", "to_sel", "submit", "background"])
            o["op"] = "act"
            frame = try frameOf(&o, id)
            let targeted = o["ref"] != nil || o["selector"] != nil || o["x"] != nil || o["fields"] != nil
            if targeted { focusFrame[id] = frame }
            if background, !targeted, action == "key" || action == "type", let f = focusFrame[id], f != 0 {
                // Do not retry on the top document if the intended frame refused the action.
                frame = f
                env = try inFrame(f) { try agentCall(id, o) }
            } else if !targeted, action == "key" || action == "type", let f = focusFrame[id], f != 0,
               let e = try? inFrame(f, { try agentCall(id, o) }) {
                frame = f
                env = e
            } else {
                env = try inFrame(frame) { try agentCall(id, o) }
            }
            result = env["v"] as? String ?? "ok"
            if frame != 0, let alias = frameIDs[id]?.firstIndex(of: frame).map({ "f\($0 + 1)" }) {
                // Report frame refs as the model knows them, and judge page changes by the top document.
                result = Tools.frameRefs(result, alias)
                env["u"] = tabs[id]?.url ?? ""
                env["u0"] = env["u"]
                env["r"] = "complete"
            }
        }
        if viaCdp, action == "scroll" { return try cdpFinish(id, a, result, env) }
        if action == "scroll", cdpDown() == nil {
            // A tab that is not showing draws no frames, so its scroll events never fire and a page
            // that loads more on scroll waits (seen: an infinite list stayed at two items). A moment
            // of rendering lets them out.
            try? guardedOp(id) { pos, e in try brave.cdp(pos, e, Cdp.held([["m": "Page.getLayoutMetrics", "w": 250]])) != nil }
        }
        if ["scroll", "dialog"].contains(action) { return result }
        let twice = ["click", "dblclick", "rclick", "drag", "key", "hover"].contains(action) || a["submit"] != nil
        // The address from before the action, so a pushState route change shows up as one.
        let settled = settle(id, href: env["u0"] as? String ?? env["u"] as? String ?? "", tabURL: verifiedURL,
                             wasReady: env["r"] as? String == "complete", twice: twice)
        if case .navigated(let page, let status) = settled {
            navigated = true
            // The new page may be a bot check or a block page; an error names the action that led there.
            do { return result + " → " + (try passCheck(id, page, status)) } catch let e as ToolError { throw ToolError(result + " → " + e.msg, kind: e.kind) }
        }
        if viaCdp { result = try cdpFinish(id, a, result, env) }
        let noChange = " (no change on the page yet)"
        var unchanged = settled == .unchanged
        if a["os"] as? Bool == true {
            // osAct already put the user's visible tab back.
            let opens = (try? agentCall(id, ["op": "pops"]))?["v"] as? [[String: Any]] ?? []
            let pop = adoptPopups(id, after: bornN, link: osLink, asked: opens.compactMap { $0["u"] as? String }, visible: nil)
            osLink = ""
            return result + (unchanged && pop.isEmpty ? noChange : "") + pop
        }
        // Pages often react a moment later (a timer, an animation): give them up to 1.2 s more.
        if frame == 0, unchanged {
            let t0 = Date()
            while Date().timeIntervalSince(t0) < 1.2 {
                // A tab the action opened is a change too, and Brave has come forward with it.
                if trusted, let n = bornN, brave.born(after: n)?.list.isEmpty == false {
                    if let front, front.bundleIdentifier != "com.brave.Browser" { front.activate() }
                    break
                }
                usleep(150_000)
                if peek(id)?.changed == true { unchanged = false; break }
            }
        }
        // The page may still be waiting for its own requests (adding to a cart, an address lookup):
        // let them finish, so what they change is part of this result.
        let start = Date()
        var waited = false
        while Date().timeIntervalSince(start) < 2,
              let n = try? inFrame(frame, { try agentCall(id, ["op": "pend"])["v"] as? Int }), n > 0 {
            usleep(150_000)
            waited = true
        }
        if waited { usleep(150_000) }
        // Same page, changed in place: the new lines (a form result, a message), other fields that
        // changed (an address lookup, a reset) and failed requests, so the model need not read again.
        var extra = ""
        var changed = false
        if let d = try? inFrame(frame, { try agentCall(id, ["op": "delta"])["v"] as? [String: Any] }) {
            if twice, let t = d["t"] as? String, !t.isEmpty { extra += " · new text: " + t; changed = true }
            if var c = d["c"] as? String, !c.isEmpty {
                if frame != 0, let alias = frameIDs[id]?.firstIndex(of: frame).map({ "f\($0 + 1)" }) {
                    c = Tools.frameRefs(c, alias)
                }
                extra += " · also changed: " + c
                changed = true
            }
            if let f = d["f"] as? String, !f.isEmpty { extra += " · failed: " + f }
            if d["dl"] as? Int == 1 { download = true }
            let opens = d["o"] as? [[String: Any]] ?? []
            let blocked = opens.filter { $0["b"] as? Int == 1 }.compactMap { $0["u"] as? String }
            let pop = quiet ? "" : adoptPopups(id, after: bornN, link: d["p"] as? String ?? "",
                                  asked: opens.filter { $0["b"] as? Int != 1 }.compactMap { $0["u"] as? String }, visible: visBefore, real: trusted, own: !viaCdp, front: front)
            if !pop.isEmpty { extra += pop; changed = true }
            if !blocked.isEmpty, a["popups"] as? Bool == true, !background {
                let opened = openBlocked(id, blocked)
                extra += opened.isEmpty ? " · popup blocked: " + blocked.prefix(3).map { clip($0, 100) }.joined(separator: ", ") + " (not opened)" : opened
                changed = true
            } else if !blocked.isEmpty {
                extra += " · popup blocked: " + blocked.prefix(3).map { clip($0, 100) }.joined(separator: ", ") + (["click", "dblclick", "key"].contains(action) && !background ? " (use --popups for supported links)" : " (check whether the form was submitted before retrying)")
                changed = true
            }
        }
        // A download leaves the page as it was; the client waits for it and names the file (reply `dl`).
        if !download, let n = dlN, let t = tabs[id], let now = brave.downloads(t.pos, xid: t.xid), now > n { download = true }
        if download { changed = true }
        // A dialog in a frame reaches the top document by postMessage, after the frame call returned.
        if frame != 0 { _ = try? agentCall(id, ["op": "nop"]) }
        // settle judges the top document right after the action; later or in-frame changes count too.
        if changed { unchanged = false }
        // A real hover changes what CSS shows, which nothing here observes: no claim either way.
        if viaCdp, action == "hover" { unchanged = false }
        return result + (unchanged ? noChange : "") + extra
    }

    /// Answers a dialog Brave shows natively, via Accessibility. Only tried when the tab's last
    /// call timed out (walking AX wakes the page); otherwise act dialog sets the agent's answer.
    func restoreSelection(_ back: Tab?, replacing id: Int) {
        guard let back, (try? sync(seen: false)) != nil,
              tabs[id]?.visible == true, tabs[id]?.pos.wid == back.pos.wid,
              let prior = tabs[back.id], prior.xid == back.xid, prior.pos.wid == back.pos.wid else { return }
        _ = try? brave.select(prior.pos, expect(prior))
        try? sync(seen: false)
    }

    func nativeDialog(_ id: Int, _ answer: String) throws -> String? {
        guard blocked.contains(id) else { return nil }
        guard Input.trusted(prompt: false), let t = tabs[id] else {
            throw ToolError("Answering this dialog needs Accessibility permission for the app running brave (your terminal) (System Settings > Privacy & Security > Accessibility), or answer it in Brave.")
        }
        if t.visible {
            if let msg = try Capture.dialog(wid: cg(t.pos.wid), answer: answer) {
                blocked.remove(id)
                return "answered dialog \(jsonString(clip(msg, 120))) (\(answer))"
            }
            return nil
        }
        // Brave only shows a background tab's dialog once the tab is selected.
        let back = tabs.values.first { $0.pos.wid == t.pos.wid && $0.visible }
        try guardedOp(id) { try brave.select($0, $1) }
        usleep(400_000)
        defer { restoreSelection(back, replacing: id) }
        let msg = try Capture.dialog(wid: cg(t.pos.wid), answer: answer)
        blocked.remove(id)
        guard let msg else { return "no dialog found in t\(id)" }
        return "answered dialog \(jsonString(clip(msg, 120))) (\(answer))" + (back.map { "; t\($0.id) is visible again" } ?? "")
    }

    /// Polls the page until the text, ref or selector appears (or with gone, disappears).
    /// Keeps going across navigations, so it also works for "wait for the next page".
    func waitFor(_ id: Int, _ a: [String: Any]) throws -> String {
        if a["load"] as? Bool == true {
            // The page has finished loading and is not a bot check (after the user solved one).
            let limit = min(max(a["timeout"] as? Double ?? 15, 0.5), 30)
            let (text, _, status) = waitLoad(id, marked: false, from: nil, timeout: limit, grace: 0)
            return try passCheck(id, text, status)
        }
        var o = pick(a, ["ref", "selector", "text"])
        guard !o.isEmpty else { throw ToolError("wait needs text, ref or selector") }
        o["op"] = "has"
        let frame = try frameOf(&o, id)
        let gone = a["gone"] as? Bool == true
        var limit = a["timeout"] as? Double ?? 10
        if limit > 100 { limit /= 1000 }  // given in milliseconds
        limit = min(max(limit, 0.5), 30)
        let what = (a["text"] as? String).map { "text " + jsonString($0) } ?? (a["ref"] as? String ?? (a["selector"] as? String).map { "selector " + $0 } ?? "")
        let start = Date()
        var first = true
        while true {
            if let env = try? inFrame(frame, { try agentCall(id, o) }), let v = env["v"] as? Bool, v != gone {
                if first && !gone { return "\(what) already present (it may be from before; wait for something new)" }
                return "\(what) \(gone ? "gone" : "present") after \(String(format: "%.1f", Date().timeIntervalSince(start)))s"
            }
            first = false
            if Date().timeIntervalSince(start) > limit {
                throw ToolError("timed out after \(String(format: "%g", limit))s waiting for \(what) to \(gone ? "disappear" : "appear")", kind: "timeout")
            }
            usleep(150_000)
        }
    }

    /// Files for an upload, base64-encoded for the page agent.
    func files(_ list: String) throws -> [[String: String]] {
        let paths = list.split(separator: ",").map { NSString(string: $0.trimmingCharacters(in: .whitespaces)).expandingTildeInPath }
        guard !paths.isEmpty else { throw ToolError("upload needs the file path(s)") }
        var total = 0
        return try paths.map { p in
            guard let data = FileManager.default.contents(atPath: p) else { throw ToolError("cannot read \(p)") }
            total += data.count
            guard total <= 10_000_000 else { throw ToolError("upload is limited to 10 MB in total") }
            let ext = (p as NSString).pathExtension
            let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
            return ["n": (p as NSString).lastPathComponent, "t": mime, "b": data.base64EncodedString()]
        }
    }

    func osAct(_ id: Int, _ action: String, _ a: [String: Any]) throws -> (String, [String: Any]) {
        guard Input.trusted(prompt: true) else {
            throw ToolError("Real input needs Accessibility permission for the app running brave (your terminal) (System Settings > Privacy & Security > Accessibility). Grant it and retry, or drop --os.")
        }
        // Real input goes to whatever is on screen, so the tab is shown first. The user's
        // visible tab and front app are put back afterwards.
        try sync()
        guard let w = tabs[id]?.pos.wid else { throw gone(id) }
        let back = tabs.values.first { $0.pos.wid == w && $0.visible && $0.id != id }
        let front = NSWorkspace.shared.frontmostApplication
        try guardedOp(id) { try brave.raise($0, $1) }
        defer {
            restoreSelection(back, replacing: id)
            if let front, front.bundleIdentifier != "com.brave.Browser" { front.activate() }
        }
        let wid = try cg(w)
        var tries = 0
        while !Capture.onScreen(wid) && tries < 20 { usleep(100_000); tries += 1 }
        // The window came from another desktop (a full-screen app was in front): macOS is still
        // sliding to it, and keys sent meanwhile are lost (seen: cmd+a and Backspace did nothing).
        usleep(tries > 0 ? 1_000_000 : 250_000)

        // Measure only now: a background tab can lay out differently from the shown one.
        var o = pick(a, ["ref", "x", "y", "selector"])
        o["op"] = "geom"
        let env = try agentCall(id, o)
        let verified = verifiedURL
        let g = env["v"] as? [String: Any] ?? [:]
        osLink = ["click", "dblclick"].contains(action) ? g["p"] as? String ?? "" : ""
        let iw = g["iw"] as? Double ?? 0, ih = g["ih"] as? Double ?? 0
        if let cover = g["cover"] as? String, ["click", "dblclick", "rclick", "type", "fill"].contains(action) {
            throw ToolError("\(g["d"] as? String ?? "target") is covered by \(cover) at its centre; not clicking. Close what covers it, or use --xy.")
        }
        // The on-screen point is worked out only for an event that needs one: the exact viewport
        // can walk Accessibility, so keyboard-only input and untargeted scrolls never reach it.
        let hasTarget = g["x"] is Double && g["y"] is Double
        var point: CGPoint?
        func needPoint() throws -> CGPoint {
            if let point { return point }
            guard let x = g["x"] as? Double, let y = g["y"] as? Double else { throw ToolError("pass a ref or --xy x,y") }
            let view = try Capture.viewport(wid: wid, iw: iw, ih: ih, exact: true).rect
            let z = iw > 0 ? Double(view.width) / iw : 1
            let p = CGPoint(x: Double(view.minX) + x * z, y: Double(view.minY) + y * z)
            point = p
            return p
        }
        let text = a["text"] as? String ?? ""
        // Real input lands on whatever is in front: stop if that stops being this tab's window
        // (the user switched app, window or tab). Brave may still be coming forward at first.
        func inFront(wait: Bool = false) throws {
            var tries = 0
            while !Capture.isFront(wid) {
                // Coming from a full-screen app's desktop, that app's window stays in front for the length of the slide (seen: over 1.5 s).
                guard wait, tries < 30 else { throw ToolError("Brave's window is no longer in front, so no more input was sent. Retry, or drop --os.") }
                usleep(100_000)
                tries += 1
                // Asked for while macOS was still sliding back to the app that was in front (a second
                // --os call right after the first), the raise is lost: ask again.
                if tries == 12 { try? guardedOp(id) { try brave.raise($0, $1) } }
            }
            try sync(seen: false)
            guard let t = tabs[id], t.visible, t.pos.wid == w else { throw ToolError("t\(id) is no longer the visible tab, so no more input was sent. Retry, or drop --os.") }
        }
        guard wid > 0 else { throw ToolError("Brave window not found; run `brave tabs`.") }
        try inFront(wait: true)

        switch action {
        case "click": Input.click(try needPoint())
        case "rclick": Input.click(try needPoint(), right: true)
        case "dblclick": Input.click(try needPoint(), count: 2)
        case "hover": Input.move(try needPoint())
        case "type", "fill":
            if !hasTarget, g["ed"] == nil { throw ToolError("nothing is focused; pass a ref") }
            // A click would drop the caret or selection already in the focused field.
            if hasTarget, action == "fill" || g["fo"] == nil { Input.click(try needPoint()); usleep(200_000) }
            if action == "fill" { try inFront(); try Input.key("cmd+a") }
            try Input.type(text) { try inFront() }
            if a["submit"] != nil { usleep(50_000); try inFront(); try Input.key("return") }
        case "key":
            guard let k = a["key"] as? String else { throw ToolError("key required") }
            if hasTarget, g["fo"] == nil { Input.click(try needPoint()); usleep(200_000); try inFront() }
            try Input.key(k)
        case "scroll":
            let dy = (a["dy"] as? Double).map { Int($0) } ?? Int(ih * 0.8)
            if hasTarget {
                Input.scroll(at: try needPoint(), dy: dy)
            } else {
                let view = try Capture.viewport(wid: wid, iw: iw, ih: ih).rect
                Input.scroll(at: CGPoint(x: view.midX, y: view.midY), dy: dy)
            }
        default:
            throw ToolError("\(action) has no os mode; drop --os.")
        }
        verifiedURL = verified
        usleep(150_000)  // let the event land before the user's tab comes back
        let what = (g["d"] as? String).map { " on " + $0 } ?? ""
        return ("real \(action)\(what)", env)
    }

    /// Whether the code has a `return` of its own, outside strings, comments and nested
    /// functions or blocks: `xs.map(x => { return x })` is still a bare expression.
    static func topLevelReturn(_ code: String) -> Bool {
        let c = Array(code.unicodeScalars)
        var i = 0, depth = 0
        func word(at j: Int) -> Bool {
            let w = Array("return".unicodeScalars)
            guard j + w.count <= c.count, Array(c[j..<j + w.count]) == w else { return false }
            func ident(_ u: Unicode.Scalar) -> Bool { u == "_" || u == "$" || u == "." || CharacterSet.alphanumerics.contains(u) }
            if j > 0, ident(c[j - 1]) { return false }
            if j + w.count < c.count, ident(c[j + w.count]), c[j + w.count] != "." { return false }
            return true
        }
        while i < c.count {
            let ch = c[i]
            switch ch {
            case "\"", "'", "`":
                i += 1
                while i < c.count, c[i] != ch { if c[i] == "\\" { i += 1 }; i += 1 }
            case "/" where i + 1 < c.count && c[i + 1] == "/":
                while i < c.count, c[i] != "\n" { i += 1 }
            case "/" where i + 1 < c.count && c[i + 1] == "*":
                i += 2
                while i + 1 < c.count, !(c[i] == "*" && c[i + 1] == "/") { i += 1 }
                i += 1
            case "{", "(", "[": depth += 1
            case "}", ")", "]": depth = max(0, depth - 1)
            case "r" where depth == 0 && word(at: i): return true
            default: break
            }
            i += 1
        }
        return false
    }

    func js(_ a: [String: Any]) throws -> String {
        guard var code = a["code"] as? String else { throw ToolError("code required") }
        let id = try resolve(a)
        if media[id] != nil || mediaCopies[id] != nil { _ = try sendMedia(id, media[id]) }
        let slot = nextID("s")
        // js skips `__smcp.call`, which is where a page drops a route copy we no longer stand behind.
        if routeTag[id] != nil || routeCopies[id] != nil { _ = try? agentCall(id, ["op": "nop"]) }
        var prelude = ""
        if a["ref"] != nil || a["selector"] != nil || a["x"] != nil {
            // Mark the element in the DOM, which both the page's world and the extension's see.
            var o = pick(a, ["ref", "selector", "x", "y"])
            o["op"] = "mark"
            o["slot"] = slot
            let env = try agentCall(id, o)
            if let e = env["e"] as? String { throw ToolError(e) }
            prelude = "var el=document.querySelector('[data-smcp-el=\"\(slot)\"]');if(!el)throw new Error('the element is gone');el.removeAttribute('data-smcp-el');\n"
        }
        var href = ""
        func start(_ src: String) throws {
            href = try agent(id) { h in
                "if(__smcp.h!==\(jsonString(h)))return JSON.stringify({m:__smcp.h||''});var S=__smcp.slot('\(slot)');var u=location.href;(async function(){\(src)\n})().then(S.done,S.fail);return JSON.stringify({v:1,u:u})"
            }["u"] as? String ?? ""
        }
        // A bare expression is the common case; fall back to statements if it does not parse.
        while let last = code.last, last == ";" || last.isWhitespace { code.removeLast() }
        let hasReturn = Tools.topLevelReturn(code)
        var note = ""
        var inMain = false
        do {
            // The extension's own scripts cannot see page globals; run in the page via main.js.
            func startMain(_ src: String) throws -> String {
                let env = try agent(id) { h in
                    "if(__smcp.h!==\(jsonString(h)))return JSON.stringify({m:__smcp.h||''});var u=location.href;return JSON.stringify({v:__smcp.mrun('\(slot)',\(jsonString(src))),u:u})"
                }
                href = env["u"] as? String ?? ""
                return env["v"] as? String ?? ""
            }
            var v = try startMain(prelude + (hasReturn ? code : "return (\n\(code)\n)"))
            if v.hasPrefix("syntax") && !hasReturn { v = try startMain(prelude + code) }
            if v.hasPrefix("syntax") { throw ToolError("SyntaxError: " + v.dropFirst(8)) }
            if v == "ok" { inMain = true } else {
                note = v == "csp" ? " (page CSP blocks eval: ran in the extension's context, page globals not visible)"
                    : " (page loaded before the extension: ran in the extension's context, page globals not visible; reload the page)"
            }
        }
        if !inMain { do {
            try start(prelude + (hasReturn ? code : "return (\n\(code)\n)"))
        } catch is ScriptEmpty {
            do {
                try start(prelude + code)
            } catch is ScriptEmpty {
                let why = poll(id, "(function(){try{new Function(\(jsonString(code)))}catch(e){return e instanceof SyntaxError?String(e):''}return ''})()")?.result ?? ""
                throw ToolError(why.isEmpty ? "The script did not run (page still loading, showing a dialog, or not a web page)." : why)
            }
        } }

        let before = verifiedURL
        let started = Date()
        var delay: useconds_t = 10_000
        while Date().timeIntervalSince(started) < 15 {
            usleep(delay)
            delay = min(delay * 2, 250_000)
            guard let r = poll(id, "window.__smcp?__smcp.take('\(slot)'):'{\"x\":1}'"),
                  let env = (try? JSONSerialization.jsonObject(with: Data(r.result.utf8))) as? [String: Any] else { continue }
            if env["p"] != nil { continue }
            tabs[id]?.url = r.url
            if env["x"] != nil {
                navigated = true
                let w = waitLoad(id, marked: false, from: nil, timeout: 10)
                do { return "(page navigated before the script returned) " + (try passCheck(id, w.text, w.status)) } catch let e as ToolError {
                    throw ToolError("the script navigated → " + e.msg, kind: e.kind)
                }
            }
            if let e = env["e"] as? String { throw ToolError(clip(e, 600)) }
            var v = env["v"] as? String ?? "undefined"
            // A string result prints as itself, not as a JSON literal, so shell tools can use it.
            if v.hasPrefix("\""), let d = v.data(using: .utf8), let str = try? JSONSerialization.jsonObject(with: d, options: .fragmentsAllowed) as? String { v = str }
            // Notes start with \u{1E} and are not data (Client.split); the page's result cannot make one.
            v.removeAll { $0 == "\u{1E}" }
            let max = a["max_chars"] as? Int ?? 4000
            var out = max > 0 && v.count > max ? String(v.prefix(max)) : v
            // The script sent the tab somewhere else: wait, so the next call sees the new page.
            var navigated = r.url != before
            if !navigated, code.range(of: #"location|history\.|\.submit\(|\.click\(|\.open\("#, options: .regularExpression) != nil {
                // In a tab that is not showing, a timer the extension keeps for the page (main.js
                // `fastTimers`) can be some 100 ms late: a script that navigates from one gets longer.
                let timed = code.range(of: #"setTimeout|setInterval"#, options: .regularExpression) != nil
                let end = Date().addingTimeInterval(timed ? 0.5 : 0.12)
                repeat {
                    usleep(120_000)
                    if let s = peek(id) { navigated = s.tabURL != before || s.url != href || s.ready != "complete" } else { navigated = true }
                } while !navigated && Date() < end
            }
            if navigated {
                self.navigated = true
                let w = waitLoad(id, marked: false, from: href, timeout: 10, grace: 6)
                do { out += " → " + (try passCheck(id, w.text, w.status)) } catch let e as ToolError {
                    throw ToolError("the script navigated → " + e.msg, kind: e.kind)
                }
            }
            // Notes last, each on its own line, after the data and the page it led to.
            if max > 0 && v.count > max { out += "\n\u{1E}… \(v.count - max) more chars (--max 0 for all, or -o FILE)" }
            if !note.isEmpty { out += "\n\u{1E}" + note.trimmingCharacters(in: .whitespaces) }
            // Nothing on stdout is easy to take for a failure.
            if out.isEmpty { out = "\n\u{1E}(the script returned an empty string)" }
            return out
        }
        throw ToolError("js still running after 15 s; result discarded (the code may keep running in the page)", kind: "timeout")
    }
}
