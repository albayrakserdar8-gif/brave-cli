import Foundation

/// A parsed public CLI operation. Process entry points (--ext, --daemon, etc.) never enter here.
struct Command {
    let tool: String
    let args: [String: Any]
    let out: String?
    let argv: [String]

    init(_ argv: [String], embedded: Bool = false) throws {
        self.argv = argv
        (tool, args, out) = try CLI.parse(embedded ? ["--json"] + argv : argv, allowStdin: !embedded)
        if embedded && ["relaunch", "stop", "video"].contains(tool) {
            throw Usage(msg: "\(tool) must run as a separate command")
        }
    }

    func run() -> Int32 {
        switch tool {
        case "sample": return Metrics.run(args, out: out)
        case "diff-shot": return ShotDiff.run(args, out: out)
        case "help": Out.data(args["text"] as? String ?? CLI.help); return 0
        case "relaunch": return Cdp.relaunch()
        case "downloads": return Downloads.run(args)
        case "pdf": return Pdf.run(args, out: out)
        case "state": return State.run(args)
        case "crawl": return Crawl.run(args, out: out)
        case "usage": return UsageLog.report(args)
        default: return Client.run(tool, args, out: out)
        }
    }
}

/// The whole plan is parsed before any action. No shell, interpolation, or recursive batch.
struct Batch {
    let steps: [Command]

    init(_ rows: [[String]]) throws {
        guard (1...100).contains(rows.count) else { throw Usage(msg: "expected 1–100 argument arrays") }
        steps = try rows.enumerated().map { index, row in
            do { return try Command(row, embedded: true) }
            catch let error as Usage { throw Usage(msg: "step \(index + 1): \(error.msg)") }
        }
    }

    func execute(keepGoing: Bool = false, via: String = "batch") -> [[String: Any]] {
        var results = [[String: Any]]()
        for step in steps {
            let t0 = Date()
            let result = Out.capture { step.run() }
            UsageLog.step(step.argv, via: via, t0: t0, result: result)
            results.append(result)
            if !keepGoing && result["ok"] as? Bool != true { break }
        }
        return results
    }

    static func run(_ argv: [String]) throws -> Int32 {
        guard argv.allSatisfy({ ["--continue", "--json"].contains($0) }),
              let rows = try? JSONDecoder().decode([[String]].self, from: FileHandle.standardInput.readDataToEndOfFile()) else {
            throw Usage(msg: "brave batch [--continue] expects JSON on stdin, e.g. [[\"t3\",\"read\"]]")
        }
        let results = try Batch(rows).execute(keepGoing: argv.contains("--continue"))
        Out.fields["results"] = results
        if let i = results.firstIndex(where: { $0["ok"] as? Bool != true }) {
            return Out.fail("step \(i + 1) failed", kind: "batch")
        }
        return 0
    }
}
