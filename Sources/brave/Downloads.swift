import Foundation

/// `brave downloads`: Brave's recent downloads, from its own download list through the
/// extension (`downloads` op). Runs in the client, which asks the daemon once per look, so a
/// `--wait` never holds up the daemon other agents share.
enum Downloads {
    private struct Item {
        let key: Int
        let url: String
        let path: String
        let added: Date
        let finished: Bool
        let failed: String?
        let got: Int
        let total: Int
        let gone: Bool

        var host: String { URLComponents(string: url)?.host ?? url }
        var done: Bool { finished || failed != nil }

        var line: String {
            if let e = failed { return "failed  \(url)" + (e == "USER_CANCELED" ? "  (cancelled)" : "  (\(e))") }
            if finished {
                let size = ByteCountFormatter.string(fromByteCount: Int64(got), countStyle: .file)
                return "\(path)  \(size)  \(ago(added)) ago" + (gone || !FileManager.default.fileExists(atPath: path) ? "  (moved or deleted since)" : "")
            }
            // No path yet: Brave has the bytes but not where to put them.
            if path.isEmpty && -added.timeIntervalSinceNow > 2 {
                return "waiting  \(url)  (Brave is asking the user where to save it, or to allow downloads from \(host); to save without asking, turn off \"Ask where to save each file before downloading\" in brave://settings/downloads)"
            }
            let pct = total > 0 ? " \(got * 100 / total)%" : ""
            return "downloading\(pct)  \(path.isEmpty ? url : path)"
        }
    }

    private static func ago(_ d: Date) -> String {
        let s = Int(-d.timeIntervalSinceNow)
        return s < 120 ? "\(s) s" : "\(s / 60) min"
    }

    /// Downloads started in the last `within` seconds, newest first. Throws when the extension is not connected.
    private static func items(within: TimeInterval) throws -> [Item] {
        let r = try Client.send("ext", ["op": "downloads", "args": ["limit": 30]])
        guard r["ok"] as? Bool == true else { throw Client.Failure(msg: r["text"] as? String ?? "downloads failed") }
        let reply = (try? JSONSerialization.jsonObject(with: Data((r["text"] as? String ?? "").utf8))) as? [String: Any]
        let now = Date()
        return (reply?["ok"] as? [[String: Any]] ?? []).compactMap { e -> Item? in
            let added = Date(timeIntervalSince1970: (e["start"] as? Double ?? 0) / 1000)
            guard now.timeIntervalSince(added) <= within else { return nil }
            let state = e["state"] as? String ?? ""
            return Item(key: e["k"] as? Int ?? 0, url: e["url"] as? String ?? "", path: e["path"] as? String ?? "", added: added,
                        finished: state == "complete", failed: state == "interrupted" ? (e["error"] as? String ?? "interrupted") : nil,
                        got: e["got"] as? Int ?? 0, total: e["total"] as? Int ?? 0, gone: e["gone"] != nil)
        }.sorted { $0.added > $1.added }
    }

    /// Exit status: 0; 1 when --wait ends on a failed download or nothing finished in time.
    struct Snapshot {
        let start: Date
        let keys: Set<Int>
    }

    static func snapshot() -> Snapshot {
        Snapshot(start: Date(), keys: Set(((try? items(within: 60)) ?? []).map(\.key)))
    }

    static func afterAction(_ prior: Snapshot, timeout: TimeInterval = 5) -> (paths: [String], line: String) {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            // Brave's clock for a download can be a moment ahead of ours: the list from before decides.
            let found = ((try? items(within: max(30, -prior.start.timeIntervalSinceNow + 5))) ?? []).filter { !prior.keys.contains($0.key) }
            if found.count > 1 { return ([], "multiple downloads detected; check brave downloads") }
            // One that waits for the user's answer will not end by waiting here.
            let asking = found.contains { !$0.done && $0.path.isEmpty && -$0.added.timeIntervalSinceNow > 2 }
            if !found.isEmpty && (found.allSatisfy(\.done) || asking) || Date() > deadline {
                let ok = found.filter { $0.finished && $0.failed == nil }
                if found.isEmpty { return ([], "download started; `brave downloads --wait` shows when it ends") }
                if !found.allSatisfy(\.done) { return (ok.map(\.path), (asking ? "download " : "download in progress: ") + found.map(\.line).joined(separator: "; ") + " (`brave downloads --wait`)") }
                return (ok.map(\.path), "downloaded: " + found.map(\.line).joined(separator: "; "))
            }
            usleep(300_000)
        }
    }

    static func run(_ a: [String: Any]) -> Int32 {
        guard a["wait"] as? Bool == true else {
            let found: [Item]
            do { found = try items(within: 600) } catch let f as Client.Failure { return Out.fail(f.msg) } catch { return Out.fail("\(error)") }
            Out.data(found.isEmpty ? "(no downloads in the last 10 minutes)" : found.map(\.line).joined(separator: "\n"))
            return 0
        }
        // Waits for the downloads started in the last 2 minutes to end.
        let deadline = Date().addingTimeInterval(min(a["timeout"] as? Double ?? 30, 120))
        while true {
            let found: [Item]
            do { found = try items(within: 120) } catch let f as Client.Failure { return Out.fail(f.msg) } catch { return Out.fail("\(error)") }
            if !found.isEmpty && found.allSatisfy(\.done) {
                Out.data(found.map(\.line).joined(separator: "\n"))
                return found.first?.failed == nil ? 0 : 1
            }
            if Date() > deadline {
                let msg = found.isEmpty ? "no download started in the last 2 minutes" : found.map(\.line).joined(separator: "\n")
                return Out.fail(msg, kind: "timeout")
            }
            usleep(500_000)
        }
    }
}
