import AppKit
import Foundation

/// Trusted input through the extension's `cdp` op (chrome.debugger). Everything here is a pure
/// builder: one gesture is one command list, which `Tools.cdpAct` sends as a single message.
/// A new gesture is a new builder here plus a case in `cdpAct`.
enum Cdp {
    typealias Cmd = [String: Any]

    /// Brave shows its "started debugging this browser" bar in every window while an extension's
    /// debugger is attached, unless it was started with this switch (there is no brave://flags entry).
    static let flag = "--silent-debugger-extension-api"

    /// Actions that use the debugger whenever it is available.
    static let auto: Set = ["click", "dblclick", "rclick", "hover", "type", "key", "fill"]
    /// Actions that use it only when asked (`--cdp`): their in-page form is exact and reports more.
    static let onRequest: Set = ["scroll", "drag"]

    /// Whether the running Brave was started with `flag`. Read before anything attaches.
    static func quiet() -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.brave.Browser").first else { return false }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, app.processIdentifier]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return false }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return false }
        return args(Array(buf.prefix(size))).contains(flag)
    }

    /// The argument list in a KERN_PROCARGS2 buffer: argc, the executable's path, padding, then
    /// argc strings (the environment follows and is left out).
    static func args(_ buf: [UInt8]) -> [String] {
        guard buf.count > 4 else { return [] }
        let argc = Int(buf[0]) | Int(buf[1]) << 8 | Int(buf[2]) << 16 | Int(buf[3]) << 24
        var i = 4
        while i < buf.count, buf[i] != 0 { i += 1 }
        while i < buf.count, buf[i] == 0 { i += 1 }
        var out: [String] = []
        while out.count < argc, i < buf.count {
            var j = i
            while j < buf.count, buf[j] != 0 { j += 1 }
            out.append(String(decoding: buf[i..<j], as: UTF8.self))
            i = j + 1
        }
        return out
    }

    /// `brave relaunch`: quits Brave and starts it again with `flag`, its windows reopened
    /// (`--restore-last-session`, whatever the "On startup" setting says; private windows and
    /// what was typed into pages are lost). It closes the user's browser, so it runs only from a
    /// terminal: a person, not a script.
    static func relaunch() -> Int32 {
        if quiet() { Out.data("Brave already runs with trusted input."); return 0 }
        guard isatty(STDIN_FILENO) == 1 else {
            return Out.fail("brave relaunch restarts the user's Brave, so only they run it, in a terminal. Ask them.", kind: "setup")
        }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.brave.Browser")
        for app in apps { app.terminate() }
        // Brave can take half a minute to write its session and quit.
        let end = Date().addingTimeInterval(60)
        while apps.contains(where: { !$0.isTerminated }) {
            guard Date() < end else { return Out.fail("Brave did not quit within a minute (a page may be asking whether to leave). Once it has, run brave relaunch again.") }
            usleep(200_000)
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.brave.Browser") else { return Out.fail("Brave Browser is not installed.") }
        let conf = NSWorkspace.OpenConfiguration()
        conf.arguments = [flag, "--restore-last-session"]
        let sem = DispatchSemaphore(value: 0)
        var failure: String?
        NSWorkspace.shared.openApplication(at: url, configuration: conf) { _, e in failure = e?.localizedDescription; sem.signal() }
        _ = sem.wait(timeout: .now() + 20)
        if let failure { return Out.fail("Brave did not start: \(failure)") }
        for _ in 0..<50 where !quiet() { usleep(200_000) }
        guard quiet() else { return Out.fail("Brave started, but without \(flag).") }
        Out.data("Brave restarted with trusted input and its windows reopened. It lasts until Brave is next started another way (the Dock, a login item).")
        return 0
    }

    // MARK: mouse

    static func mouse(_ type: String, _ x: Double, _ y: Double, button: String = "none", buttons: Int = 0, count: Int = 0, more: Cmd = [:]) -> Cmd {
        var p: Cmd = ["type": type, "x": x, "y": y, "button": button, "buttons": buttons, "clickCount": count, "pointerType": "mouse"]
        for (k, v) in more { p[k] = v }
        return ["m": "Input.dispatchMouseEvent", "p": p]
    }

    static func hover(_ x: Double, _ y: Double) -> [Cmd] { [mouse("mouseMoved", x, y)] }

    /// `count` 2 is a double click: two presses, the second with clickCount 2, as a mouse sends them.
    static func click(_ x: Double, _ y: Double, count: Int = 1, right: Bool = false) -> [Cmd] {
        var out = hover(x, y)
        for c in 1...max(1, count) {
            var press = mouse("mousePressed", x, y, button: right ? "right" : "left", buttons: right ? 2 : 1, count: c)
            // The press follows the move by a moment: sent in the same instant it was sometimes dropped.
            if c == 1 { press["w"] = 40 }
            out.append(press)
            out.append(mouse("mouseReleased", x, y, button: right ? "right" : "left", count: c))
        }
        return out
    }

    static func wheel(_ x: Double, _ y: Double, dy: Double) -> [Cmd] {
        // Only what a wheel needs: with `button` and `buttons` given, Brave 1.101 scrolled the page
        // without sending it a wheel event.
        [["m": "Input.dispatchMouseEvent", "p": ["type": "mouseWheel", "x": x, "y": y, "deltaX": 0, "deltaY": dy]]]
    }

    /// Pointer drag (sortable lists, sliders). HTML5 drag and drop is the in-page `drag`.
    static func drag(_ x: Double, _ y: Double, toX: Double, toY: Double) -> [Cmd] {
        var out = hover(x, y)
        out.append(mouse("mousePressed", x, y, button: "left", buttons: 1, count: 1))
        for s in 1...6 {
            var m = mouse("mouseMoved", x + (toX - x) * Double(s) / 6, y + (toY - y) * Double(s) / 6, button: "left", buttons: 1)
            m["w"] = 30
            out.append(m)
        }
        out.append(mouse("mouseReleased", toX, toY, button: "left", count: 1))
        // Libraries finish a drop with an animation, which only runs while the page is rendering:
        // the hold lasts a little longer (seen: a board's card stayed lifted over its list).
        out.append(["m": "Page.getLayoutMetrics", "w": 700])
        return out
    }

    // MARK: keyboard

    private static let named: [String: (key: String, vk: Int, text: String?)] = [
        "enter": ("Enter", 13, "\r"), "return": ("Enter", 13, "\r"), "tab": ("Tab", 9, nil), "space": (" ", 32, " "), " ": (" ", 32, " "),
        "backspace": ("Backspace", 8, nil), "escape": ("Escape", 27, nil), "esc": ("Escape", 27, nil),
        "delete": ("Delete", 46, nil), "del": ("Delete", 46, nil), "home": ("Home", 36, nil), "end": ("End", 35, nil),
        "pageup": ("PageUp", 33, nil), "pgup": ("PageUp", 33, nil), "pagedown": ("PageDown", 34, nil), "pgdn": ("PageDown", 34, nil),
        "arrowleft": ("ArrowLeft", 37, nil), "left": ("ArrowLeft", 37, nil), "arrowup": ("ArrowUp", 38, nil), "up": ("ArrowUp", 38, nil),
        "arrowright": ("ArrowRight", 39, nil), "right": ("ArrowRight", 39, nil), "arrowdown": ("ArrowDown", 40, nil), "down": ("ArrowDown", 40, nil),
    ]

    /// macOS performs editing keys as commands of the text system, which a debugger key event
    /// must name itself (as Playwright does). Keyed by modifiers in the order shift, ctrl, alt, meta.
    private static let editing: [String: String] = [
        "Backspace": "deleteBackward", "Enter": "insertNewline", "Tab": "insertTab", "Escape": "cancelOperation", "Delete": "deleteForward",
        "ArrowUp": "moveUp", "ArrowDown": "moveDown", "ArrowLeft": "moveLeft", "ArrowRight": "moveRight",
        "Home": "scrollToBeginningOfDocument", "End": "scrollToEndOfDocument", "PageUp": "scrollPageUp", "PageDown": "scrollPageDown",
        "shift+Backspace": "deleteBackward", "shift+Enter": "insertNewline", "shift+Tab": "insertBacktab",
        "shift+ArrowUp": "moveUpAndModifySelection", "shift+ArrowDown": "moveDownAndModifySelection",
        "shift+ArrowLeft": "moveLeftAndModifySelection", "shift+ArrowRight": "moveRightAndModifySelection",
        "shift+Home": "moveToBeginningOfDocumentAndModifySelection", "shift+End": "moveToEndOfDocumentAndModifySelection",
        "alt+Backspace": "deleteWordBackward", "alt+Delete": "deleteWordForward", "alt+ArrowLeft": "moveWordLeft", "alt+ArrowRight": "moveWordRight",
        "shift+alt+ArrowLeft": "moveWordLeftAndModifySelection", "shift+alt+ArrowRight": "moveWordRightAndModifySelection",
        "meta+Backspace": "deleteToBeginningOfLine", "meta+ArrowUp": "moveToBeginningOfDocument", "meta+ArrowDown": "moveToEndOfDocument",
        "meta+ArrowLeft": "moveToLeftEndOfLine", "meta+ArrowRight": "moveToRightEndOfLine",
        "shift+meta+ArrowUp": "moveToBeginningOfDocumentAndModifySelection", "shift+meta+ArrowDown": "moveToEndOfDocumentAndModifySelection",
        "shift+meta+ArrowLeft": "moveToLeftEndOfLineAndModifySelection", "shift+meta+ArrowRight": "moveToRightEndOfLineAndModifySelection",
        "meta+a": "selectAll", "meta+c": "copy", "meta+x": "cut", "meta+v": "paste", "meta+z": "undo", "shift+meta+z": "redo",
    ]

    /// `code` and the virtual key of a character a US keyboard has a key for; pages that match
    /// shortcuts on `code` (KeyJ) see the key they expect whatever layout the user types on.
    private static func physical(_ ch: String) -> (code: String, vk: Int)? {
        guard let u = ch.unicodeScalars.first, ch.unicodeScalars.count == 1, u.isASCII else { return nil }
        let up = ch.uppercased()
        if u.properties.isAlphabetic { return ("Key" + up, Int(up.unicodeScalars.first!.value)) }
        if ("0"..."9").contains(ch) { return ("Digit" + ch, Int(u.value)) }
        return nil
    }

    /// One key press. `combo` is like "Enter", "cmd+a", "shift+Tab", "ctrl+.", "A".
    static func key(_ combo: String) throws -> [Cmd] {
        var parts = combo.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        // "cmd++" splits into ["cmd", "", ""]: the key is "+".
        if parts.count >= 2, parts.last == "", parts[parts.count - 2] == "" { parts.removeLast(2); parts.append("+") }
        guard let last = parts.popLast(), !last.isEmpty else { throw ToolError("key required") }
        var shift = false, ctrl = false, alt = false, meta = false
        for p in parts {
            switch p.lowercased() {
            case "cmd", "meta": meta = true
            case "ctrl": ctrl = true
            case "alt", "option": alt = true
            case "shift": shift = true
            default: throw ToolError("unknown modifier \(p)")
            }
        }
        var p: Cmd = [:]
        var name: String
        if let n = named[last.lowercased()] {
            name = n.key
            p = ["key": n.key, "code": n.key == " " ? "Space" : n.key, "windowsVirtualKeyCode": n.vk]
            if let t = n.text, !ctrl, !alt, !meta { p["text"] = t }
        } else {
            guard last.count == 1 else { throw ToolError("unknown key \(combo)") }
            // A shortcut names the key in lower case (cmd+A is cmd+a); alone, `A` is shift+a.
            let chord = ctrl || alt || meta
            if !chord, last != last.lowercased() { shift = true }
            let ch = chord ? last.lowercased() : last
            name = ch
            p["key"] = shift && chord ? ch.uppercased() : ch
            if let k = physical(ch) { p["code"] = k.code; p["windowsVirtualKeyCode"] = k.vk }
            if !chord { p["text"] = ch }
        }
        let mods = (alt ? 1 : 0) | (ctrl ? 2 : 0) | (meta ? 4 : 0) | (shift ? 8 : 0)
        p["modifiers"] = mods
        let id = [shift ? "shift" : nil, ctrl ? "ctrl" : nil, alt ? "alt" : nil, meta ? "meta" : nil].compactMap { $0 }.joined(separator: "+")
        if let c = editing[id.isEmpty ? name : id + "+" + name] { p["commands"] = [c] }
        var down = p, up = p
        down["type"] = p["text"] == nil ? "rawKeyDown" : "keyDown"
        up["type"] = "keyUp"
        up["text"] = nil
        up["commands"] = nil
        return [["m": "Input.dispatchKeyEvent", "p": down], ["m": "Input.dispatchKeyEvent", "p": up]]
    }

    /// Text typed key by key, so key handlers run; a line break is Enter. Long text goes in at once.
    static func type(_ text: String) throws -> [Cmd] {
        if text.count > 500 { return insert(text) }
        var out: [Cmd] = []
        for ch in text {
            if ch == "\n" { out += try key("Enter"); continue }
            let s = String(ch)
            var p: Cmd = ["key": s, "text": s, "modifiers": s != s.lowercased() && physical(s) != nil ? 8 : 0]
            if let k = physical(s) { p["code"] = k.code; p["windowsVirtualKeyCode"] = k.vk }
            var down = p, up = p
            down["type"] = "keyDown"
            up["type"] = "keyUp"
            up["text"] = nil
            out += [["m": "Input.dispatchKeyEvent", "p": down], ["m": "Input.dispatchKeyEvent", "p": up]]
        }
        return out
    }

    static func insert(_ text: String) -> [Cmd] { [["m": "Input.insertText", "p": ["text": text]]] }

    /// Replaces what the focused field holds. With `keys` (a tab that is showing) short text on one
    /// line is typed key by key, as a person fills a field; otherwise it goes in at once.
    static func fill(_ text: String, keys: Bool = false) throws -> [Cmd] {
        if keys, !text.isEmpty, text.count <= 200, !text.contains("\n") { return try key("cmd+a") + type(text) }
        return try key("cmd+a") + (text.isEmpty ? try key("Backspace") : insert(text))
    }

    // MARK: shown
    /// The pointer drawn in the inspector's overlay (not the page's DOM): an arrow with its tip at
    /// the viewport point. Overlay quads land at `dpr` times the point given (measured in Brave
    /// 1.101 at devicePixelRatio 2, page zoom 100%), so the point is divided by it.
    static func arrow(_ x: Double, _ y: Double, dpr: Double, pressed: Bool = false) -> Cmd {
        let k = 1 / max(dpr, 0.25)
        let shape: [(Double, Double)] = [(0, 0), (0, 18), (4.8, 13.8), (12.6, 12.8)]
        let quad = shape.flatMap { [(x + $0.0) * k, (y + $0.1) * k] }
        let fill: Cmd = pressed ? ["r": 29, "g": 78, "b": 216, "a": 0.95] : ["r": 59, "g": 130, "b": 246, "a": 0.9]
        return ["m": "Overlay.highlightQuad", "p": ["quad": quad, "color": fill, "outlineColor": ["r": 255, "g": 255, "b": 255, "a": 1]]]
    }

    /// The gesture as it plays in a tab the user can see: the drawn pointer travels from where it
    /// was (`from`; the first time from below left of the target) along a slight curve that speeds
    /// up and slows down, a run of moves (a drag) becomes one such path, a press follows a short
    /// pause and is held for a moment, and keys come at a typing pace (2.4 s at most for 200
    /// characters; more than that keep no pace). Events, their order and their targets stay the
    /// same; only moves are added and waits lengthened. Returns where the pointer was left.
    static func shown<R: RandomNumberGenerator>(_ cmds: [Cmd], from: (x: Double, y: Double)?, dpr: Double, height: Double, rng: inout R) -> (cmds: [Cmd], at: (x: Double, y: Double)?) {
        var out: [Cmd] = []
        var at = from
        let typed = cmds.filter { ($0["p"] as? [String: Any])?["type"] as? String == "keyDown" }.count
        let pace = typed > 200 ? 0 : min(120, max(25, 2400 / Double(max(typed, 1))))
        var keys = 0
        func wait(_ c: Cmd) -> Int { (c["w"] as? Int) ?? (c["w"] as? Double).map { Int($0) } ?? 0 }
        func isMove(_ c: Cmd) -> Bool { c["m"] as? String == "Input.dispatchMouseEvent" && (c["p"] as? [String: Any])?["type"] as? String == "mouseMoved" }
        func travel(_ p: [String: Any], _ x: Double, _ y: Double, first: Int) {
            let a = at ?? (x: max(4, x - 160), y: y + 100 < height ? y + 100 : max(4, y - 100))
            at = (x, y)
            let dx = x - a.x, dy = y - a.y, dist = (dx * dx + dy * dy).squareRoot()
            let steps = dist < 1 ? 1 : min(30, max(6, Int(dist / 22)))
            let dt = dist < 1 ? 0 : Int(min(750, max(220, 180 + dist * 0.5)) / Double(steps))
            // A bend to one side, as a wrist makes; the curve's control points sit off the straight line.
            let bend = Double.random(in: 0.06...0.2, using: &rng) * (Bool.random(using: &rng) ? 1 : -1) * dist
            let nx = dist < 1 ? 0 : -dy / dist, ny = dist < 1 ? 0 : dx / dist
            let c1 = (x: a.x + dx * 0.3 + nx * bend, y: a.y + dy * 0.3 + ny * bend)
            let c2 = (x: a.x + dx * 0.75 + nx * bend * 0.5, y: a.y + dy * 0.75 + ny * bend * 0.5)
            let held = (p["buttons"] as? Int ?? 0) != 0
            for s in 1...steps {
                let t = Double(s) / Double(steps)
                let e = t * t * t * (10 - 15 * t + 6 * t * t)  // minimum-jerk easing
                let u = 1 - e
                var px = u * u * u * a.x + 3 * u * u * e * c1.x + 3 * u * e * e * c2.x + e * e * e * x
                var py = u * u * u * a.y + 3 * u * u * e * c1.y + 3 * u * e * e * c2.y + e * e * e * y
                if s == steps { px = x; py = y }
                px = max(0, px); py = max(0, py)
                var draw = arrow(px, py, dpr: dpr, pressed: held)
                draw["w"] = s == 1 ? max(first, dt) : dt
                var q = p
                q["type"] = "mouseMoved"; q["x"] = px; q["y"] = py; q["clickCount"] = 0
                out += [draw, ["m": "Input.dispatchMouseEvent", "p": q]]
            }
        }
        for (i, c0) in cmds.enumerated() {
            var c = c0
            let p = c["p"] as? [String: Any] ?? [:]
            let type = p["type"] as? String ?? ""
            if c["m"] as? String == "Input.dispatchMouseEvent", let x = p["x"] as? Double, let y = p["y"] as? Double {
                if type == "mouseMoved" {
                    if i + 1 < cmds.count, isMove(cmds[i + 1]) { continue }
                    travel(p, x, y, first: wait(c))
                    continue
                }
                if at.map({ abs($0.x - x) > 0.5 || abs($0.y - y) > 0.5 }) ?? true {
                    var q = p
                    q["button"] = "none"; q["buttons"] = 0
                    travel(q, x, y, first: 0)
                }
                switch type {
                case "mousePressed":
                    var draw = arrow(x, y, dpr: dpr, pressed: true)
                    let again = (p["clickCount"] as? Int ?? 1) > 1
                    draw["w"] = max(wait(c), again ? Int.random(in: 60...110, using: &rng) : Int.random(in: 80...160, using: &rng))
                    c["w"] = 15
                    out += [draw, c]
                case "mouseReleased":
                    c["w"] = max(wait(c), Int.random(in: 50...110, using: &rng))
                    out += [c, arrow(x, y, dpr: dpr)]
                default:
                    out.append(c)
                }
            } else if c["m"] as? String == "Input.dispatchKeyEvent", type == "keyDown" || type == "rawKeyDown" {
                if keys > 0 {
                    let base = type == "keyDown" ? pace : 90
                    if base > 0 { c["w"] = max(wait(c), Int(base * Double.random(in: 0.6...1.5, using: &rng))) }
                }
                keys += 1
                out.append(c)
            } else {
                out.append(c)
            }
        }
        return (out, at)
    }

    /// The gesture with the page kept rendering for its length: a tab that is not showing answers
    /// a mouse move only on its next frame (measured in Brave 1.101: 5.1 s) and a wheel never. The
    /// extension ends the hold. The first event waits 60 ms: a press sent right after the hold
    /// began was dropped in one run out of three, its release and the move still arriving.
    static func held(_ cmds: [Cmd]) -> [Cmd] {
        var rest = cmds
        if !rest.isEmpty { rest[0]["w"] = 60 }
        return [["m": "Emulation.setFocusEmulationEnabled", "p": ["enabled": true]]] + rest
    }
}
