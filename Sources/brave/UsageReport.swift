import Foundation

/// `brave usage [--days N]`: what the usage log says about the last N days (7; 0 = all):
/// which verbs and options were used and how often, which failed and how, slow verbs, retries,
/// frequent notes, sites, and verbs never used.
extension UsageLog {
    static func report(_ args: [String: Any]) -> Int32 {
        let days = args["days"] as? Int ?? 7
        let cut = days > 0 ? Date().addingTimeInterval(-Double(days) * 86400) : .distantPast
        let iso = ISO8601DateFormatter()
        var es: [[String: Any]] = []
        for p in [path + ".1", path] {
            guard let s = try? String(contentsOfFile: p, encoding: .utf8) else { continue }
            for l in s.split(separator: "\n") {
                guard var e = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any],
                      let t = (e["t"] as? String).flatMap(iso.date(from:)), t >= cut else { continue }
                e["date"] = t
                es.append(e)
            }
        }
        es.sort { ($0["date"] as! Date) < ($1["date"] as! Date) }
        // A command that read no address gets the site its tab was last seen on.
        var site: [String: String] = [:]
        for i in es.indices {
            guard let t = es[i]["tb"] as? String else { continue }
            if let h = es[i]["h"] as? String { site[t] = h } else if let h = site[t] { es[i]["h"] = h }
        }
        guard !es.isEmpty else {
            Out.data(enabled ? "no commands logged \(days > 0 ? "in the last \(days) days" : "yet") (\(path))" : "the usage log is off (BRAVE_USAGE=0)")
            return 0
        }
        Out.data(summary(es, days: days))
        return 0
    }

    static func summary(_ es: [[String: Any]], days: Int) -> String {
        func s(_ e: [String: Any], _ k: String) -> String { e[k] as? String ?? "" }
        func rc(_ e: [String: Any]) -> Int { e["rc"] as? Int ?? 0 }
        func top<K>(_ d: [K: Int], _ n: Int) -> [(K, Int)] { Array(d.sorted { $0.value > $1.value }.prefix(n)) }
        func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "0%" : "\(Int((Double(a) * 100 / Double(b)).rounded()))%" }
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd HH:mm"
        var out: [String] = []
        let fails = es.filter { rc($0) == 1 }.count, usage = es.filter { rc($0) == 2 }.count
        var agents: [String: Int] = [:]
        es.forEach { agents[s($0, "a"), default: 0] += 1 }
        out.append("\(es.count) commands, \(day.string(from: es.first!["date"] as! Date)) – \(day.string(from: es.last!["date"] as! Date))" + (days > 0 ? " (last \(days) days)" : ""))
        out.append("by: " + top(agents, 9).map { "\($0.0) \($0.1)" }.joined(separator: ", "))
        out.append("failed: \(fails) (\(pct(fails, es.count))), usage errors: \(usage) (\(pct(usage, es.count)))")

        // Verbs: count, failures, usage errors, median and p90 duration.
        var by: [String: [[String: Any]]] = [:]
        es.forEach { by[s($0, "v"), default: []].append($0) }
        out.append("\n## verbs (n, failed, usage errors, median / p90 ms)")
        for (v, list) in by.sorted(by: { $0.value.count > $1.value.count }) {
            let ms = list.compactMap { $0["ms"] as? Int }.sorted()
            let q = { (f: Double) in ms.isEmpty ? 0 : ms[min(ms.count - 1, Int(Double(ms.count) * f))] }
            out.append(v.padding(toLength: max(12, v.count), withPad: " ", startingAt: 0) + String(format: " %5d %5d %5d   %d / %d", list.count, list.filter { rc($0) == 1 }.count, list.filter { rc($0) == 2 }.count, q(0.5), q(0.9)))
        }
        let unused = CLI.verbs.map(\.name).filter { by[$0] == nil && $0 != "usage" }
        if !unused.isEmpty { out.append("never used: " + unused.joined(separator: " ")) }

        var opts: [String: Int] = [:]
        es.forEach { e in (e["f"] as? [String] ?? []).forEach { opts[s(e, "v") + " " + $0, default: 0] += 1 } }
        if !opts.isEmpty {
            out.append("\n## options")
            out.append(top(opts, 20).map { "\($0.1)\t\($0.0)" }.joined(separator: "\n"))
        }

        func group(_ title: String, _ list: [[String: Any]], _ key: ([String: Any]) -> String) {
            var d: [String: Int] = [:]
            list.forEach { d[key($0), default: 0] += 1 }
            guard !d.isEmpty else { return }
            out.append("\n## " + title)
            out.append(top(d, 12).map { "\($0.1)\t\($0.0)" }.joined(separator: "\n"))
        }
        group("usage errors", es.filter { rc($0) == 2 }) { s($0, "v") + ": " + norm(s($0, "e")) }
        group("failures (kind, verb: message)", es.filter { rc($0) == 1 }) { s($0, "k") + " " + s($0, "v") + ": " + norm(s($0, "e")) }

        // A failure followed within 60 s by the same verb from the same caller: a retry.
        var retries: [String: Int] = [:]
        for (i, e) in es.enumerated() where rc(e) != 0 {
            let t = e["date"] as! Date
            if es[(i + 1)...].prefix(5).contains(where: { s($0, "v") == s(e, "v") && s($0, "a") == s(e, "a") && ($0["date"] as! Date).timeIntervalSince(t) < 60 }) {
                retries[s(e, "v"), default: 0] += 1
            }
        }
        if !retries.isEmpty {
            out.append("\n## retried within 60 s after a failure")
            out.append(top(retries, 10).map { "\($0.1)\t\($0.0)" }.joined(separator: "\n"))
        }

        var notes: [String: Int] = [:]
        es.forEach { e in (e["n"] as? [String] ?? []).forEach { notes[s(e, "v") + ": " + norm($0), default: 0] += 1 } }
        if !notes.isEmpty {
            out.append("\n## notes")
            out.append(top(notes, 12).map { "\($0.1)\t\($0.0)" }.joined(separator: "\n"))
        }

        var sites: [String: (Int, Int)] = [:]
        es.forEach { e in guard let h = e["h"] as? String else { return }; let x = sites[h] ?? (0, 0); sites[h] = (x.0 + 1, x.1 + (rc(e) == 1 ? 1 : 0)) }
        if !sites.isEmpty {
            out.append("\n## sites (commands, failed)")
            out.append(sites.sorted { $0.value.0 > $1.value.0 }.prefix(12).map { "\($0.value.0)\t\($0.value.1)\t\($0.key)" }.joined(separator: "\n"))
        }
        return out.joined(separator: "\n")
    }

    /// Messages that differ only in ids, numbers or quoted page text count as one.
    static func norm(_ s: String) -> String {
        var t = String(s.split(separator: "\n").first ?? "")
        t = t.replacing(#/"[^"]*"/#, with: "\"…\"")
        t = t.replacing(#/\b(f\d+)?e\d+\b/#, with: "eN").replacing(#/\bt\d+\b/#, with: "tN").replacing(#/\d+([.,]\d+)*/#, with: "N")
        return t.count > 110 ? String(t.prefix(109)) + "…" : t
    }
}
