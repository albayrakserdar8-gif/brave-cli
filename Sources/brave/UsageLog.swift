import Foundation

/// A local record of the public commands run (`usage.jsonl` beside the token): verb, option names,
/// exit status, error kind and message, notes, duration, site host and who ran it (Claude Code,
/// opencode, a terminal). No option values, typed text, page content or full URLs: URLs in errors
/// and notes are cut to their host. `brave usage` summarises it; BRAVE_USAGE=0 turns it off.
enum UsageLog {
    static var path: String { ProcessInfo.processInfo.environment["BRAVE_USAGE_FILE"] ?? Paths.root + "/usage.jsonl" }
    static let enabled = ProcessInfo.processInfo.environment["BRAVE_USAGE"] != "0"
    private static var current: (argv: [String], via: String, t0: Date)?

    /// The process runs one public command; `Out.end` finishes the entry.
    static func begin(_ argv: [String], via: String = "cli") { current = (argv, via, Date()) }

    static func finish(code: Int32, kind: String?, error: String?, url: String?, tab: String?, notes: [String]) {
        guard let c = current else { return }
        current = nil
        record(c.argv, via: c.via, t0: c.t0, code: code, kind: kind, error: error, url: url, tab: tab, notes: notes)
    }

    /// One step of `batch` or of an MCP call, from its captured result.
    static func step(_ argv: [String], via: String, t0: Date, result r: [String: Any]) {
        let ok = r["ok"] as? Bool == true, kind = r["kind"] as? String
        record(argv, via: via, t0: t0, code: ok ? 0 : (kind == "usage" ? 2 : 1), kind: ok ? nil : kind,
               error: ok ? nil : r["error"] as? String, url: r["url"] as? String, tab: r["tab"] as? String, notes: r["notes"] as? [String] ?? [])
    }

    // MARK: writing

    /// `tb`, the tab id, lets the report give a command that read no address the site of its tab.
    static func record(_ argv: [String], via: String, t0: Date, code: Int32, kind: String?, error: String?, url: String?, tab: String?, notes: [String]) {
        guard enabled else { return }
        let (verb, opts, target) = shape(argv)
        guard verb != "usage" else { return }
        var e: [String: Any] = ["t": ISO8601DateFormatter().string(from: t0), "v": verb, "rc": Int(code),
                                "ms": Int(Date().timeIntervalSince(t0) * 1000), "via": via, "a": agent]
        if !opts.isEmpty { e["f"] = opts }
        if let h = host(url) ?? host(target) { e["h"] = h }
        if let t = tab ?? argv.first(where: CLI.isTab), CLI.isTab(t) { e["tb"] = t }
        if code != 0 {
            e["k"] = kind ?? (code == 2 ? "usage" : "error")
            if let m = error { e["e"] = clean(m, 300) }
        }
        let n = notes.prefix(4).map { clean($0, 160) }
        if !n.isEmpty { e["n"] = n }
        if !Paths.profile.isEmpty { e["p"] = Paths.profile }
        if let o = ProcessInfo.processInfo.environment["BRAVE_OWNER"], !o.isEmpty { e["o"] = String(o.prefix(32)) }
        append(jsonString(e) + "\n")
    }

    private static func append(_ line: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var st = stat()
        if stat(path, &st) == 0, st.st_size > 20_000_000 { rename(path, path + ".1") }  // one old file kept
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = line.utf8CString.withUnsafeBufferPointer { write(fd, $0.baseAddress, $0.count - 1) }
    }

    /// Who ran the command, from the environment the agent harness sets.
    static var agent: String {
        let env = ProcessInfo.processInfo.environment
        if env["CLAUDECODE"] != nil { return "claude-code" }
        if env.keys.contains(where: { $0.hasPrefix("OPENCODE") }) { return "opencode" }
        if env.keys.contains(where: { $0.hasPrefix("CODEX_") }) { return "codex" }
        return isatty(0) != 0 ? "terminal" : "script"
    }

    /// Verb, option names (never their values) and the first positional argument (open/go's URL).
    static func shape(_ argv: [String]) -> (verb: String, opts: [String], target: String?) {
        var rest = argv.prefix { $0 != "--" }.filter { $0 != "--json" }
        if let f = rest.first, CLI.isTab(f) { rest.removeFirst() }
        guard let v = rest.first else { return ("(none)", [], nil) }
        rest.removeFirst()
        let verb = v.wholeMatch(of: #/-{0,2}[a-z][a-z-]{0,19}/#) != nil ? v : "(other)"
        var opts: [String] = [], target: String?
        for a in rest {
            if a.hasPrefix("-"), Double(a) == nil, a != "-" {
                let name = String(a.prefix { $0 != "=" })
                if name.wholeMatch(of: #/--?[a-z][a-z-]{0,23}/#) != nil, !opts.contains(name) { opts.append(name) }
            } else if target == nil { target = a }
        }
        if argv.contains("--json") { opts.append("--json") }
        return (verb, opts, ["open", "go"].contains(verb) ? target : nil)
    }

    static func host(_ s: String?) -> String? {
        guard let s, !s.isEmpty, !["back", "forward", "reload"].contains(s), s.contains(".") || s.contains("localhost") else { return nil }
        return URL(string: s.contains("://") ? s : "https://" + s)?.host?.lowercased()
    }

    /// URLs become their host; the text is cut to `max` characters.
    static func clean(_ s: String, _ max: Int) -> String {
        let t = s.replacing(#/[a-z][a-z0-9+.-]*:\/\/[^\s"'`)<>|]+/#) { m in host(String(m.output)).map { "<\($0)>" } ?? "<url>" }
        return t.count > max ? String(t.prefix(max - 1)) + "…" : t
    }
}
