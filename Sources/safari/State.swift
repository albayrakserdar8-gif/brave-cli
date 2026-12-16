import Foundation

/// `safari T state save|load FILE`: the site's cookies, localStorage and sessionStorage as one
/// JSON file. Runs in the client over existing tools (`cookies`, `storage`, `js`, `navigate`).
/// Every step that reads or writes site data names the origin, and the daemon or the page agent
/// refuses it if the tab is elsewhere by then.
enum State {
    private static let readJS = """
        var f=function(st){var o={};for(var i=0;i<st.length;i++){var k=st.key(i);if(k.indexOf('__smcp_')!==0)o[k]=st.getItem(k)}return o};
        return JSON.stringify({origin:location.origin,url:location.href,local:f(localStorage),session:f(sessionStorage)})
        """

    static func run(_ args: [String: Any]) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        guard let path = args["file"] as? String else { return fail("safari: state needs a file") }
        var base: [String: Any] = [:]
        if let t = args["tab"] { base["tab"] = t }
        func call(_ tool: String, _ a: [String: Any]) throws -> (data: String, notes: [String]) {
            let r = try Client.send(tool, base.merging(a) { $1 })
            // Later steps stay on the tab the first one used, whatever becomes the default.
            if base["tab"] == nil, let t = r["tab"] { base["tab"] = t }
            let s = Client.split(r["text"] as? String ?? "")
            guard r["ok"] as? Bool == true else { throw Client.Failure(msg: s.data) }
            return s
        }
        func json(_ s: String) -> Any? { try? JSONSerialization.jsonObject(with: Data(s.utf8)) }
        do {
            if args["act"] as? String == "save" {
                guard let page = json(try call("js", ["code": readJS, "max_chars": 0]).data) as? [String: Any],
                      let origin = page["origin"] as? String, origin.hasPrefix("http") else {
                    return fail("safari: state needs an http(s) page in the tab")
                }
                let c = try call("cookies", ["act": "dump", "origin": origin])
                let cookies = json(c.data) as? [Any] ?? []
                let file: [String: Any] = ["origin": origin, "url": page["url"] ?? "", "saved": ISO8601DateFormatter().string(from: Date()),
                                           "cookies": cookies, "local": page["local"] ?? [:], "session": page["session"] ?? [:]]
                let d = try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                // Session tokens: readable by the user only.
                guard FileManager.default.createFile(atPath: path, contents: d, attributes: [.posixPermissions: 0o600]) else {
                    return fail("safari: cannot write \(path)")
                }
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
                Out.data("saved \(cookies.count) cookies, \((page["local"] as? [String: Any])?.count ?? 0) local, \((page["session"] as? [String: Any])?.count ?? 0) session keys of \(origin) → \(path)")
                c.notes.forEach(Out.note)
                return 0
            }
            guard let d = FileManager.default.contents(atPath: path), let file = json(String(decoding: d, as: UTF8.self)) as? [String: Any],
                  let want = file["origin"] as? String, want.hasPrefix("http") else {
                return fail("safari: cannot read \(path) as a state file")
            }
            let cookies = file["cookies"] as? [Any] ?? []
            let local = file["local"] as? [String: Any] ?? [:], session = file["session"] as? [String: Any] ?? [:]
            do {
                let c = try call("cookies", ["act": "load", "list": cookies, "origin": want])
                let put = try call("storage", ["load": ["local": local, "session": session], "origin": want])
                guard put.data.hasPrefix("loaded ") else { return fail("safari: the page did not take the stored keys; reload the tab and retry") }
                let r = try call("navigate", ["url": "reload"])
                Out.data("loaded \(c.data.split(separator: " ").dropFirst().first ?? "0") of \(cookies.count) cookies, \(local.count) local, \(session.count) session keys; reloaded: \(r.data.split(separator: "\n").first ?? "")")
                c.notes.forEach(Out.note)
                return 0
            } catch let f as Client.Failure where f.msg.hasPrefix("the tab is on ") {
                let on = f.msg.dropFirst("the tab is on ".count).prefix { $0 != "," }
                return fail("safari: \(path) is for \(want); open it in this tab first (the tab is on \(on))")
            }
        } catch let f as Client.Failure {
            return fail(f.msg.hasPrefix("safari") ? f.msg : "safari: " + f.msg)
        } catch {
            return fail("safari: \(error)")
        }
    }

    private static func fail(_ msg: String) -> Int32 { Out.fail(msg) }
}
