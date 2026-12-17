import CoreGraphics
import Foundation

/// `brave --selftest`: checks the pure functions, with no Brave, daemon, network or files.
/// Hooked into Tests/smoke.sh so a wrong expectation fails without a browser.
enum SelfTest {
    static func run() -> Int32 {
        var total = 0, failed = 0

        func eq<T: Equatable>(_ name: String, _ got: T, _ want: T) {
            total += 1
            guard got == want else {
                failed += 1
                print("FAIL \(name): got \(got), want \(want)")
                return
            }
        }
        /// What a command line parses to; nil (and a failure) when it throws.
        func parse(_ name: String, _ argv: [String]) -> (tool: String, args: [String: Any], out: String?)? {
            total += 1
            do { return try CLI.parse(argv) } catch {
                failed += 1
                print("FAIL \(name): got \(error), want a parse")
                return nil
            }
        }
        /// A command line that must be rejected with Usage.
        func usage(_ name: String, _ argv: [String]) {
            total += 1
            do {
                let (tool, args, _) = try CLI.parse(argv)
                failed += 1
                print("FAIL \(name): got tool \(tool) \(args), want Usage")
            } catch is Usage {
            } catch {
                failed += 1
                print("FAIL \(name): got \(error), want Usage")
            }
        }

        // Tools.topLevelReturn: a return of the expression's own, not one in a block or a word.
        eq("return 1", Tools.topLevelReturn("return 1"), true)
        eq("var a=1; return a", Tools.topLevelReturn("var a=1; return a"), true)
        eq("if(x){y()} return z", Tools.topLevelReturn("if(x){y()} return z"), true)
        eq("1+1", Tools.topLevelReturn("1+1"), false)
        eq("document.title", Tools.topLevelReturn("document.title"), false)
        eq("return in a block", Tools.topLevelReturn("xs.map(x => { return x })"), false)
        eq("return in a string", Tools.topLevelReturn("\"return\""), false)
        eq("return in a line comment", Tools.topLevelReturn("// return\n1"), false)
        eq("return in a block comment", Tools.topLevelReturn("/* return */ 2"), false)
        eq("a.return", Tools.topLevelReturn("a.return"), false)
        eq("returned", Tools.topLevelReturn("returned"), false)
        eq("myreturn", Tools.topLevelReturn("myreturn"), false)

        // Tools.ruleRegex: re: passes through, a glob is anchored, plain text is escaped.
        eq("re: passes the regex", Tools.ruleRegex("re:^a.*b$"), "^a.*b$")
        eq("a.b without a star", Tools.ruleRegex("a.b"), "a\\.b")
        eq("*/api/* is anchored", Tools.ruleRegex("*/api/*"), "^.*\\/api\\/.*$")

        // Tools.origin: scheme, host and port only.
        eq("origin of a page URL", Tools.origin("https://example.com/a?b"), "https://example.com")
        eq("origin keeps the port", Tools.origin("http://127.0.0.1:8765/x"), "http://127.0.0.1:8765")
        eq("origin of nil", Tools.origin(nil), String?.none)
        eq("origin of about:blank", Tools.origin("about:blank"), String?.none)

        // Tools.marker: the mock's id, the last path segment of its URL.
        eq("mock marker", Tools.marker(["url": "http://127.0.0.1:47421/m/abc123"]), "__smcp_m=abc123")

        // Client.split: \u{1E} lines are notes, the rest is the data.
        let plain = Client.split("a\nb")
        eq("split keeps text", plain.data, "a\nb")
        eq("split finds no notes", plain.notes, [])
        let noted = Client.split("a\n\u{1E}note one\nb\n\u{1E}note two")
        eq("split drops the notes from data", noted.data, "a\nb")
        eq("split returns the notes", noted.notes, ["note one", "note two"])

        // Rate.Rule: "10", "8-14", "2.5-4"; nil otherwise.
        eq("rule 10 lo", Rate.Rule("10")?.lo, Optional(10.0))
        eq("rule 10 hi", Rate.Rule("10")?.hi, Optional(10.0))
        eq("rule 8-14 lo", Rate.Rule("8-14")?.lo, Optional(8.0))
        eq("rule 8-14 hi", Rate.Rule("8-14")?.hi, Optional(14.0))
        eq("rule 2.5-4 lo", Rate.Rule("2.5-4")?.lo, Optional(2.5))
        eq("rule 2.5-4 hi", Rate.Rule("2.5-4")?.hi, Optional(4.0))
        eq("rule 10 text", Rate.Rule("10")?.text, Optional("10 s"))
        eq("rule 8-14 text", Rate.Rule("8-14")?.text, Optional("8-14 s"))
        for s in ["soon", "14-8", "-5", "1-2-3", "601", ""] {
            eq("rule \(s.isEmpty ? "\"\"" : s) is nil", Rate.Rule(s) == nil, true)
        }

        // Rate holds (after a block page): per site and its subdomains, until they expire or reset.
        let rate = Rate(persist: false)
        eq("not held", rate.heldFor(host: "cimri.com") == nil, true)
        eq("hold key", rate.hold(host: "www.cimri.com", for: 900), "cimri.com")
        eq("held site", rate.heldFor(host: "cimri.com")?.key, Optional("cimri.com"))
        eq("held subdomain", rate.heldFor(host: "m.cimri.com")?.key, Optional("cimri.com"))
        eq("held for 15 min", (rate.heldFor(host: "cimri.com")?.secs ?? 0) > 890, true)
        eq("other site not held", rate.heldFor(host: "example.com") == nil, true)
        eq("rate list shows the hold", (try? rate.command([:])) ?? "", "cimri.com held 15 min")
        eq("reset ends the hold", rate.reset("cimri.com"), true)
        eq("not held after reset", rate.heldFor(host: "cimri.com") == nil, true)
        eq("reset again finds nothing", rate.reset("cimri.com"), false)
        rate.hold(host: "x.org", for: -1)
        eq("an expired hold is gone", rate.heldFor(host: "x.org") == nil, true)
        _ = try? rate.command(["site": "y.org", "range": "5"])
        rate.hold(host: "y.org", for: 60)
        eq("rate SITE reset keeps the saved rule", (try? rate.command(["site": "y.org", "range": "reset"])) ?? "", "y.org: hold and temporary slowdown ended; keeps 5 s between pages")
        eq("…and the rule stays", (try? rate.command(["site": "y.org"])) ?? "", "y.org 5 s")

        // Tools.withScheme: http for this machine, https for the rest, a scheme kept.
        for (u, w) in [("cimri.com/arama?q=a:b", "https://cimri.com/arama?q=a:b"), ("example.com", "https://example.com"),
                       ("localhost:8765/x", "http://localhost:8765/x"), ("localhost", "http://localhost"), ("127.0.0.1:8765/a", "http://127.0.0.1:8765/a"),
                       ("[::1]:3000/", "http://[::1]:3000/"), ("http://a.b/c", "http://a.b/c"), ("HTTPS://A.b", "HTTPS://A.b"),
                       ("about:blank", "about:blank"), ("data:text/html,x", "data:text/html,x"), ("javascript:void(0)", "javascript:void(0)"),
                       ("blob:https://a.b/1", "blob:https://a.b/1"), ("localhost.example.com", "https://localhost.example.com")] {
            eq("withScheme \(u)", Tools.withScheme(u), w)
        }
        // Tools.isLoopback: no 2-4 s pace floor for a server on this machine.
        for (u, w) in [("http://localhost:8765/", true), ("http://127.0.0.1:8765/", true), ("http://127.1.2.3/", true), ("http://[::1]:3000/", true),
                       ("https://example.com/", false), ("https://localhost.example.com/", false), ("https://127.example.com/", false)] {
            eq("isLoopback \(u)", Tools.isLoopback(URL(string: u)?.host ?? ""), w)
        }

        // Rate.site: lowercase, without a leading www.
        eq("site strips www", Rate.site("WWW.Example.com"), "example.com")
        eq("site keeps a subdomain", Rate.site("sub.example.com"), "sub.example.com")

        // CLI.isRef / CLI.isTab: e12 and f1e5 are refs, t3 a tab.
        for r in ["e12", "f1e5"] { eq("isRef \(r)", CLI.isRef(r), true) }
        for r in ["e", "12", "t3", "e12x", "fe5"] { eq("isRef \(r)", CLI.isRef(r), false) }
        eq("isTab t3", CLI.isTab("t3"), true)
        for t in ["t", "3", "e3"] { eq("isTab \(t)", CLI.isTab(t), false) }

        // CLI.parse: negative numbers are values, "--" ends options, --max=N is inline.
        if let a = parse("scroll -400", ["t5", "scroll", "-400"])?.args {
            eq("scroll -400 has dy", a["dy"] as? Double, Optional(-400.0))
        }
        if let a = parse("read --max=300", ["t5", "read", "--max=300"])?.args {
            eq("read --max=300", a["max_chars"] as? Int, Optional(300))
        }
        usage("click -- -weird is no ref", ["t5", "click", "--", "-weird"])
        usage("unknown verb", ["frob"])

        // --json: any verb, anywhere before "--"; after it, it is text.
        if let a = parse("read --json", ["t5", "read", "--json"])?.args { eq("read --json", a["json"] as? Bool, Optional(true)) }
        if let a = parse("--json first", ["--json", "t5", "click", "e3"])?.args {
            eq("--json first: still a click", a["action"] as? String, Optional("click"))
            eq("--json first", a["json"] as? Bool, Optional(true))
        }
        if let a = parse("fill -- --json", ["t5", "fill", "e4", "--", "--json"])?.args {
            eq("fill -- --json is the text", a["text"] as? String, Optional("--json"))
            eq("fill -- --json is no flag", a["json"] == nil, true)
        }
        eq("wantsJSON stops at --", CLI.wantsJSON(["t5", "type", "--", "--json"]), false)

        // Out.envelope: fixed key order, no empty notes, nav only when true, nested rows.
        eq("envelope order", Out.envelope(["notes": ["n"], "text": "x", "tab": "t5", "ok": true, "url": "https://a.b/", "title": "A", "nav": true]),
           #"{"ok":true,"tab":"t5","url":"https://a.b/","title":"A","nav":true,"text":"x","notes":["n"]}"#)
        eq("envelope drops empty notes and nav false", Out.envelope(["ok": true, "text": "", "notes": [String](), "nav": false]), #"{"ok":true,"text":""}"#)
        eq("envelope rows", Out.envelope(["ok": true, "rows": [["a": "1"]], "pages": 2]), #"{"ok":true,"rows":[{"a":"1"}],"pages":2}"#)
        eq("envelope error", Out.envelope(["error": "Tab t9 is gone", "ok": false, "kind": "gone", "tab": "t9"]),
           #"{"ok":false,"kind":"gone","error":"Tab t9 is gone","tab":"t9"}"#)

        let win = CGSize(width: 1200, height: 800)
        eq("plain viewport", Capture.plainViewport(window: win, iw: 1200, ih: 720), true)
        eq("sidebar or zoom is not plain", Capture.plainViewport(window: win, iw: 960, ih: 720), false)
        eq("zoomed out is not plain", Capture.plainViewport(window: win, iw: 1500, ih: 900), false)
        eq("docked inspector is not plain", Capture.plainViewport(window: win, iw: 1200, ih: 400), false)

        // Capture.frontWindow: the first visible normal window, front to back.
        let layer = kCGWindowLayer as String, num = kCGWindowNumber as String, alpha = kCGWindowAlpha as String
        eq("front skips the menu bar layer", Capture.frontWindow(in: [[layer: 24, num: 1], [layer: 0, num: 2], [layer: 0, num: 3]]), Optional(2))
        eq("front skips an invisible window", Capture.frontWindow(in: [[layer: 0, num: 1, alpha: 0.0], [layer: 0, num: 2, alpha: 1.0]]), Optional(2))
        eq("no front window", Capture.frontWindow(in: []), Int?.none)

        // Tools.recordLines: only the forms the recorder writes survive, re-quoted.
        let head = "# replay: export BRAVE_TAB=<tab>; run each line"
        let good = ["brave go 'https://a.b/?q=1'", "brave click --sel 'a[href=\"/x\"]'", "brave dblclick --sel '#d'", "brave select --sel '#s' 'Large'",
                    "brave fill --sel '#n' 'it'\\''s'", "brave fill --sel '#p' \"$PASSWORD\"", "brave key Enter --sel '#n'", "brave key Escape", "# → https://a.b/next"]
        eq("record: every form round-trips", Tools.recordLines(([head] + good).joined(separator: "\n")).text, ([head] + good).joined(separator: "\n"))
        let multi = "brave fill --sel '#t' 'line one\nline two'"
        eq("record: a quoted newline stays in its value", Tools.recordLines(head + "\n" + multi).text, head + "\n" + multi)
        for (n, l) in [("a second command", "brave click --sel 'a'; rm -rf ~"), ("command substitution", "brave go 'x'$(id)"), ("backticks", "brave go `id`"),
                       ("another program", "rm -rf ~"), ("an unknown verb", "brave js 'x'"), ("an unclosed quote", "brave go 'x"), ("a NUL", "brave go 'a\0b'")] {
            let r = Tools.recordLines(head + "\nbrave key Escape\n" + l + "\nbrave key Escape")
            eq("record drops \(n)", r.dropped, 2)
            eq("record keeps what came before \(n)", Client.split(r.text).data, head + "\nbrave key Escape")
            eq("record notes \(n)", Client.split(r.text).notes.count, 1)
        }
        eq("record: a comment loses control characters", Tools.recordLines("# a\u{1B}[2J\u{1E}b").text, head + "\n# a[2Jb")
        eq("record: a value cannot forge a note", Client.split(Tools.recordLines("brave fill --sel '#t' 'a\n\u{1E}b'").text).notes, [])
        let pw = [
            "import { test, expect } from '@playwright/test';", "", "test('recorded in Brave', async ({ page }) => {",
            "  await page.goto(\"https://a.b/?q=1\");", "  await page.locator(\"a[href=\\\"/x\\\"]\").click();", "  await page.locator(\"#d\").dblclick();",
            "  await page.locator(\"#s\").selectOption({ label: \"Large\" });", "  await page.locator(\"#n\").fill(\"it's\");",
            "  await page.locator(\"#p\").fill(process.env.PASSWORD ?? '');", "  await page.locator(\"#n\").press('Enter');",
            "  await page.keyboard.press('Escape');", "  await expect(page).toHaveURL(\"https://a.b/next\");", "});"]
        eq("record --as playwright: every form", Tools.recordLines(([head] + good).joined(separator: "\n"), playwright: true).text, pw.joined(separator: "\n"))
        eq("record --as playwright: newlines and line separators are escaped",
           Tools.recordLines("brave fill --sel '#t' 'a\nb\u{2028}c\\'", playwright: true).text.components(separatedBy: "\n")[3], "  await page.locator(\"#t\").fill(\"a\\nb\\u2028c\\\\\");")

        // Tools.netStart: --new picks up after the last line shown, through a ring shift.
        eq("net: first call starts at 0", Tools.netStart(["a", "b"], seen: nil), 0)
        eq("net: appended lines", Tools.netStart(["a", "b", "c"], seen: (2, "b")), 2)
        eq("net: same line twice is new", Tools.netStart(["a", "a"], seen: (1, "a")), 1)
        eq("net: after a ring shift", Tools.netStart(["b", "c", "d"], seen: (3, "c")), 2)
        eq("net: a new page starts over", Tools.netStart(["x"], seen: (3, "c")), 0)

        // Tools.mergeNet: browser lines first, page lines after, static types hidden without -p.
        let wr = ["script 200 http://a/x.js 5ms", "document 200 http://a/ 9ms", "xmlhttprequest 200 http://a/api 3ms"]
        eq("net merge hides static, drops fetch", Tools.mergeNet(wr, from: 0, page: "n1 GET 200 api 3ms", pattern: nil, limit: 30, isNew: false),
           "(1 images/scripts/styles hidden; pass -p to include them)\ndocument 200 http://a/ 9ms\nn1 GET 200 api 3ms")
        eq("net merge with a pattern", Tools.mergeNet(wr, from: 0, page: "(no entries)", pattern: "X\\.JS", limit: 30, isNew: false), "script 200 http://a/x.js 5ms")
        eq("net merge: nothing new", Tools.mergeNet(wr, from: 3, page: "(nothing new)", pattern: nil, limit: 30, isNew: true), "(nothing new)")
        eq("net merge keeps the last lines", Tools.mergeNet(wr, from: 1, page: "n1\nn2", pattern: nil, limit: 2, isNew: false), "n1\nn2")
        eq("net merge: the reload hint stays last", Tools.mergeNet(wr, from: 1, page: "(this page was loaded before x)", pattern: nil, limit: 30, isNew: false),
           "document 200 http://a/ 9ms\n(this page was loaded before x)")

        // Cdp: Brave's argument list out of a KERN_PROCARGS2 buffer, and the key builder.
        var procargs: [UInt8] = [3, 0, 0, 0] + Array("/x/Brave".utf8) + [0, 0, 0]
        for a in ["Brave", "--a", Cdp.flag] { procargs += Array(a.utf8) + [0] }
        procargs += Array("ENV=--not-an-arg".utf8) + [0]
        eq("Cdp.args: argc strings, no environment", Cdp.args(procargs), ["Brave", "--a", Cdp.flag])
        eq("Cdp.args: a short buffer", Cdp.args([1, 0]), [])
        func keyP(_ combo: String) -> [String: Any] { ((try? Cdp.key(combo))?.first?["p"] as? [String: Any]) ?? [:] }
        eq("Cdp.key cmd+a: meta and the editing command", "\(keyP("cmd+a")["modifiers"] ?? 0) \(keyP("cmd+a")["commands"] as? [String] ?? [])", "4 [\"selectAll\"]")
        eq("Cdp.key cmd+a: no text", keyP("cmd+a")["text"] == nil, true)
        eq("Cdp.key Enter: types a return", "\(keyP("Enter")["type"] ?? "") \(keyP("Enter")["windowsVirtualKeyCode"] ?? 0)", "keyDown 13")
        eq("Cdp.key shift+Tab: back tab", keyP("shift+Tab")["commands"] as? [String] ?? [], ["insertBacktab"])
        eq("Cdp.key A: shift+a", "\(keyP("A")["modifiers"] ?? 0) \(keyP("A")["code"] ?? "") \(keyP("A")["text"] ?? "")", "8 KeyA A")
        eq("Cdp.key ş: no US key, still typed", "\(keyP("ş")["code"] == nil) \(keyP("ş")["text"] ?? "")", "true ş")
        eq("Cdp.key: unknown modifier is refused", (try? Cdp.key("hyper+a")) == nil, true)
        eq("Cdp.type: two events a character, Enter for a line break", (try? Cdp.type("ab\nc"))?.count ?? 0, 8)
        eq("Cdp.type: long text goes in at once", (try? Cdp.type(String(repeating: "x", count: 501)))?.count ?? 0, 1)
        eq("Cdp.click double: clickCount 1 then 2", Cdp.click(1, 2, count: 2).compactMap { ($0["p"] as? [String: Any])?["clickCount"] as? Int }, [0, 1, 1, 2, 2])
        eq("Cdp.held: focus emulation first", Cdp.held([]).first?["m"] as? String ?? "", "Emulation.setFocusEmulationEnabled")
        // Cdp.shown: the same events in the same order, moves and waits added.
        var rng = Seeded(seed: 7)
        func kinds(_ c: [Cdp.Cmd]) -> [String] { c.compactMap { ($0["p"] as? [String: Any])?["type"] as? String } }
        func waits(_ c: [Cdp.Cmd]) -> Int { c.reduce(0) { $0 + (($1["w"] as? Int) ?? 0) } }
        let sc = Cdp.shown(Cdp.click(400, 300), from: (10, 10), dpr: 2, height: 800, rng: &rng)
        eq("Cdp.shown click: press and release keep their order, after the moves", kinds(sc.cmds).filter { $0 != "mouseMoved" }, ["mousePressed", "mouseReleased"])
        let lastMove = sc.cmds.last { ($0["p"] as? [String: Any])?["type"] as? String == "mouseMoved" }?["p"] as? [String: Any]
        eq("Cdp.shown click: the path ends on the target", "\(lastMove?["x"] ?? 0) \(lastMove?["y"] ?? 0)", "400.0 300.0")
        eq("Cdp.shown click: the pointer is left on the target", "\(sc.at?.x ?? 0) \(sc.at?.y ?? 0)", "400.0 300.0")
        let travel = waits(sc.cmds)
        eq("Cdp.shown click: takes a person's time (0.3 to 1.2 s)", travel >= 300 && travel <= 1200, true)
        eq("Cdp.shown click: the arrow is drawn at half the point at dpr 2", (sc.cmds.last?["p"] as? [String: Any])?["quad"].map { ($0 as? [Double])?.prefix(2).map { $0 } ?? [] } ?? [], [200, 150])
        let sd = Cdp.shown(Cdp.drag(10, 10, toX: 300, toY: 10), from: (10, 10), dpr: 1, height: 800, rng: &rng)
        let held = sd.cmds.filter { ($0["p"] as? [String: Any])?["buttons"] as? Int == 1 && ($0["p"] as? [String: Any])?["type"] as? String == "mouseMoved" }
        eq("Cdp.shown drag: one path with the button held, ending on the drop", (held.last?["p"] as? [String: Any])?["x"] as? Double ?? 0, 300)
        eq("Cdp.shown drag: press before the held moves, release after", kinds(sd.cmds).filter { $0 != "mouseMoved" }, ["mousePressed", "mouseReleased"])
        let st = Cdp.shown(try! Cdp.type("hello"), from: nil, dpr: 1, height: 800, rng: &rng)
        eq("Cdp.shown type: no pointer, same keys", "\(st.at == nil) \(st.cmds.count)", "true 10")
        eq("Cdp.shown type: a pace between keys, none before the first", st.cmds.first?["w"] == nil && waits(st.cmds) >= 4 * 70, true)
        let long = Cdp.shown(try! Cdp.type(String(repeating: "x", count: 300)), from: nil, dpr: 1, height: 800, rng: &rng)
        eq("Cdp.shown type: over 200 characters keeps no pace", waits(long.cmds), 0)
        eq("Cdp.fill keys: short text typed key by key", (try? Cdp.fill("ab", keys: true))?.count ?? 0, 6)
        eq("Cdp.fill keys: a line break still goes in at once", (try? Cdp.fill("a\nb", keys: true))?.last?["m"] as? String ?? "", "Input.insertText")
        print("selftest: \(total) checks, \(failed) failed")
        return failed == 0 ? 0 : 1
    }
}

/// A repeatable generator for the checks of `Cdp.shown` (SplitMix64).
struct Seeded: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E3779B97F4A7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
