import Foundation

/// Collect samples on the client. Other agents can use the daemon between samples.
/// Each one goes through normal tab resolution, even after a reconnect.
struct Metrics {
    let count: Int
    let interval: Int

    init(count: Int, interval: Int) throws {
        guard (1...120).contains(count), (100...60000).contains(interval) else {
            throw Usage(msg: "metrics needs 1–120 samples and an interval of 100–60000 ms")
        }
        self.count = count
        self.interval = interval
    }

    func collect(tab: String, send: (String) throws -> [String: Any],
                 sleep: (Double) -> Void = Thread.sleep(forTimeInterval:)) throws -> [[String: Double]] {
        var samples = [[String: Double]]()
        for i in 0..<count {
            if i > 0 { sleep(Double(interval) / 1000) }
            let reply = try send(tab)
            let value = try Client.checkedText(reply)
            guard reply["tab"] as? String == tab,
                  let counters = try? JSONDecoder().decode([String: Double].self, from: Data(value.data.utf8)),
                  !counters.isEmpty else { throw Client.Failure(msg: "Unexpected performance sample for \(tab)") }
            samples.append(counters)
        }
        return samples
    }

    static func run(_ args: [String: Any], out: String?) -> Int32 {
        guard let tab = args["tab"] as? String, let count = args["samples"] as? Int,
              let interval = args["interval"] as? Int else { return Out.fail("Missing sample settings") }
        do {
            let plan = try Metrics(count: count, interval: interval)
            let samples = try plan.collect(tab: tab, send: { try Client.send("metrics", ["tab": $0]) })
            if let out {
                try Data((jsonString(samples) + "\n").utf8).write(to: URL(fileURLWithPath: out), options: .withoutOverwriting)
                Out.fields["file"] = out
                Out.data(out)
            } else if Out.json { Out.fields["samples"] = samples }
            else { Out.data(jsonString(samples)) }
            Out.fields["tab"] = tab
            return 0
        } catch let error as Client.Failure { return error.report(tab: tab) }
        catch { return Out.fail(error.localizedDescription, tab: tab) }
    }
}
