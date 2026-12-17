import Foundation

let argv = Array(CommandLine.arguments.dropFirst())

// `brave --grab <json>` is the screenshot helper the daemon spawns for one capture.
if argv.count == 2, argv[0] == "--grab" {
    exit(Capture.helperMain(argv[1]))
}

// `brave --video <json>` is the recording helper `video start` spawns (it runs until SIGINT).
if argv.count == 2, argv[0] == "--video" {
    exit(Video.helperMain(argv[1]))
}

// Brave starts the native messaging host with the calling extension's origin as its argument.
// It answers the extension's one request (the shared token) and stays until Brave closes the
// port, which keeps the extension's service worker alive.
if let a = argv.first, a.hasPrefix("chrome-extension://") {
    exit(NativeHost.main(origin: a))
}

// The daemon keeps tab ids and the extension connection between commands. Requests are
// handled in order on the main thread, whose run loop must stay free when idle: the first
// window-server call (capture, Accessibility) registers the process, which then expects it to take
// events and otherwise reports it as "Not Responding" after the next app switch.
if argv == ["--daemon"] {
    Daemon.main()
}

do {
    // `brave --parse …` prints what a command maps to without running it (tests).
    if argv.first == "--parse" {
        let (tool, args, out) = try CLI.parse(Array(argv.dropFirst()))
        let d = try JSONSerialization.data(withJSONObject: ["tool": tool, "args": args, "out": (out as Any?) ?? NSNull()], options: [.sortedKeys, .withoutEscapingSlashes])
        Out.data(String(decoding: d, as: UTF8.self))
        Out.end(0)
    }
    // `brave --selftest` checks the pure functions without Brave or the daemon (tests).
    if argv == ["--selftest"] {
        Out.end(SelfTest.run())
    }
    // `brave --reserve URL [lo hi]` asks for a pacing slot without sleeping or navigating (tests).
    if argv.first == "--reserve", argv.count >= 2 {
        var a: [String: Any] = ["url": argv[1]]
        if argv.count == 4, let lo = Double(argv[2]), let hi = Double(argv[3]) { a["delay"] = [lo, hi] }
        let r = try Client.send("reserve", a)
        Out.data(String(format: "%.1f", r["wait"] as? Double ?? 0))
        Out.end(0)
    }
    // `brave --ext OP [JSON]` sends one raw op to the extension (debugging the bridge).
    if argv.first == "--ext", argv.count >= 2 {
        var a: [String: Any] = ["op": argv[1]]
        if argv.count > 2, let d = argv[2].data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { a["args"] = o }
        let r = try Client.send("ext", a)
        Out.data(r["text"] as? String ?? "")
        Out.end(r["ok"] as? Bool == true ? 0 : 1)
    }
    Out.json = CLI.wantsJSON(argv)
    let (tool, args, out) = try CLI.parse(argv)
    if tool == "help" {
        Out.data(args["text"] as? String ?? CLI.help)
        Out.end(0)
    }
    if tool == "relaunch" { Out.end(Cdp.relaunch()) }
    if tool == "downloads" { Out.end(Downloads.run(args)) }
    if tool == "pdf" { Out.end(Pdf.run(args, out: out)) }
    if tool == "state" { Out.end(State.run(args)) }
    if tool == "crawl" { Out.end(Crawl.run(args, out: out)) }
    Out.end(Client.run(tool, args, out: out))
} catch let u as Usage {
    Out.end(Out.fail("brave: " + u.msg, code: 2, kind: "usage"))
} catch let f as Client.Failure {
    Out.end(Out.fail(f.msg))
}
