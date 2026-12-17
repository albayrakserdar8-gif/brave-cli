import Foundation

/// `brave T crawl`: table → next page → table…, merged into one TSV (or JSON array).
/// The loop runs here in the client, so every page load goes through the site's pacing slot
/// and the shared daemon is never held for the whole crawl.
enum Crawl {
    /// The next page's URL: rel=next, else a visible link or button named like "Next"/"Sonraki"
    /// (or exactly the --next text). Empty when there is none.
    private static func nextJS(_ q: String?) -> String {
        """
        var q=\(jsonString(q ?? "")).toLowerCase(),d=document;
        function nm(e){return((e.innerText||'')+'').trim().toLowerCase()||(e.getAttribute('aria-label')||e.title||'').trim().toLowerCase()}
        function ok(e){return e.getClientRects().length>0&&(e.href||e.getAttribute('data-href'))&&!/disabled/.test(e.className+'')&&e.getAttribute('aria-disabled')!=='true'}
        var all=[].filter.call(d.querySelectorAll('a[href]'),ok),a=null;
        if(q){a=all.find(function(e){return nm(e)===q})||all.find(function(e){return nm(e).indexOf(q)===0})||all.find(function(e){return nm(e).indexOf(q)>=0})}
        else{a=d.querySelector('a[rel~=next][href],link[rel~=next][href]');
          // "Next →" and "« Sonraki" count too: arrows around the word are dropped.
          if(!a)a=all.find(function(e){var n=nm(e);return/^(›|»|>|→)$/.test(n)||/^(next|next page|sonraki|sonraki sayfa|ileri|weiter|suivant|siguiente)$/.test(n.replace(/^[\\s←‹«<]+|[\\s→›»>]+$/g,''))})}
        return a?(a.href||''):''
        """
    }

    static func run(_ args: [String: Any], out: String?) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        guard let tab = args["tab"] as? String else { return Out.fail("brave: crawl needs a tab id") }
        let pages = args["pages"] as? Int ?? 5
        let json = args["json"] as? Bool == true
        var tableArgs: [String: Any] = ["tab": tab, "max_chars": 0]
        for k in ["selector", "rows", "json"] { if let v = args[k] { tableArgs[k] = v } }

        var header: [String]?
        var rows: [[String]] = []
        var objs: [[String: String]] = []
        // Dictionaries compare by contents regardless of JSON key order.
        var seenIDs = Set<String>()
        var seenObjects = Set<[String: String]>()
        var seenRows = Set<[String]>()
        var visited = Set<String>()
        var status: Int32 = 0
        var failure = ""
        var failureKind = "error"
        var pagesDone = 0

        let note = Out.note
        /// The crawl stops here; what it has so far is still the result. With --json the message
        /// is the envelope's error, otherwise a note.
        func failed(_ m: String, kind: String = "error") {
            failure = m
            failureKind = kind
            status = 1
            if !Out.json { note(m) }
        }

        do {
            // A page that adds no new rows (a "Next" link back to the same content) does not count;
            // two of them in a row end the crawl.
            var p = 0, loads = 0, empty = 0
            defer { pagesDone = p }
            while p < pages && loads < pages + 3 {
                loads += 1
                let r = try Client.send("table", tableArgs)
                guard r["ok"] as? Bool == true else {
                    failed("brave: page \(p + 1): " + Client.split(r["text"] as? String ?? "").data, kind: r["kind"] as? String ?? "error")
                    break
                }
                let data = Client.split(r["text"] as? String ?? "").data
                var added = 0, total = 0
                if json {
                    guard let list = try? JSONDecoder().decode([[String: String]].self, from: Data(data.utf8)) else {
                        failed("brave: page \(loads): invalid table JSON")
                        break
                    }
                    total = list.count
                    for o in list {
                        let id = o["id"] ?? ""
                        let fresh = id.isEmpty ? seenObjects.insert(o).inserted : seenIDs.insert(id).inserted
                        if fresh { objs.append(o); added += 1 }
                    }
                } else {
                    let lines = data.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
                    guard let h = lines.first, Set(h).count == h.count,
                          lines.dropFirst().allSatisfy({ $0.count == h.count }) else {
                        failed("brave: page \(loads): ambiguous or malformed table")
                        break
                    }
                    let columns = header ?? h
                    guard Set(columns) == Set(h) else {
                        failed("brave: page \(loads) has other columns: \(h.joined(separator: ", ")); use --json for varying columns")
                        break
                    }
                    header = columns
                    let order = columns.compactMap { h.firstIndex(of: $0) }
                    let idCol = columns.firstIndex(of: "id")
                    for line in lines.dropFirst() {
                        total += 1
                        let row = order.map { line[$0] }
                        let id = idCol.map { row[$0] } ?? ""
                        let fresh = id.isEmpty ? seenRows.insert(row).inserted : seenIDs.insert(id).inserted
                        if fresh { rows.append(row); added += 1 }
                    }
                }
                if added == 0 && loads > 1 {
                    empty += 1
                    note("same rows again (\(total), 0 new); not counted")
                    if empty >= 2 { note("no new rows; done"); break }
                } else {
                    empty = 0
                    p += 1
                    note("page \(p)/\(pages) · \(total) rows, \(added) new")
                }
                if p == pages { break }

                let nx = try Client.send("js", ["tab": tab, "code": "return (function(){" + nextJS(args["next"] as? String) + "})()"])
                guard nx["ok"] as? Bool == true else {
                    failed("brave: finding the next page: " + Client.split(nx["text"] as? String ?? "").data,
                           kind: nx["kind"] as? String ?? "error")
                    break
                }
                // Some sites escape their hrefs twice (`&amp;amp;`), which leaves `&amp;` in the URL.
                let next = Client.split(nx["text"] as? String ?? "").data
                    .trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&amp;", with: "&")
                guard next.hasPrefix("http") else { note("no next page; done"); break }
                guard visited.insert(next).inserted else { note("next page already visited; done"); break }

                var go: [String: Any] = ["tab": tab, "url": next, "fallback": [3.0, 6.0]]
                if let d = args["delay"] { go["delay"] = d }
                let (waited, _) = try Client.pace("navigate", &go)
                let g = try Client.send("navigate", go)
                guard g["ok"] as? Bool == true else {
                    failed("brave: " + Client.split(g["text"] as? String ?? "").data, kind: g["kind"] as? String ?? "error")
                    break
                }
                let line = Client.split(g["text"] as? String ?? "").data
                note("→ " + line + (waited >= 0.5 ? " (waited \(String(format: "%.1f", waited)) s)" : ""))
            }
        } catch let f as Client.Failure {
            failed(f.msg, kind: f.kind)
        } catch {
            failed("brave: \(error)")
        }

        let text: String
        if json {
            text = jsonString(objs)
        } else {
            text = ([header ?? []] + rows).map { $0.joined(separator: "\t") }.joined(separator: "\n")
        }
        let count = json ? objs.count : rows.count
        if Out.json {
            Out.fields["tab"] = tab
            Out.fields["pages"] = pagesDone
        }
        // Only publish a complete crawl. Partial rows remain available on stdout.
        if let out, status == 0 {
            let path = (out as NSString).expandingTildeInPath
            do { try Data((text + "\n").utf8).write(to: URL(fileURLWithPath: path), options: .atomic) } catch {
                return Out.fail("brave: cannot write \(path): \(error.localizedDescription)", tab: tab)
            }
            if Out.json {
                Out.fields["file"] = path
                Out.fields["chars"] = text.unicodeScalars.count
            } else { Out.data("wrote \(count) rows → \(path)") }
        } else if Out.json {
            Out.fields["rows"] = objs
        } else if count > 0 || header != nil {
            Out.data(text)
        }
        if status != 0, Out.json { return Out.fail(failure, kind: failureKind, tab: tab) }
        return status
    }
}
