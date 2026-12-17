import AppKit
import Foundation
import UniformTypeIdentifiers

// Screenshots: visible tab, debugger capture of hidden tabs, full page. Details: docs/dev/input-and-capture.md.
extension Tools {
    func screenshot(_ a: [String: Any]) throws -> [Content] {
        let id = try resolve(a)
        let background = a["background"] as? Bool == true
        // Only the visible tab of a window can be captured.
        try sync()
        guard let tab = tabs[id] else { throw gone(id) }
        // The drawn pointer (`Cdp.shown`) stays out of pictures; the next gesture draws it again.
        if pointer[id] != nil, cdpDown() == nil {
            try? guardedOp(id) { pos, e in try brave.cdp(pos, e, [["m": "Overlay.hideHighlight"]]) != nil }
        }
        var back: Tab?
        // A tab that is not showing is captured through the debugger where it is: no tab is selected.
        if !tab.visible, cdpDown() == nil {
            do { return try cdpShot(id, a) } catch is CdpRefused {}  // another extension's frame: select the tab instead
        }
        if !tab.visible {
            guard !background else { throw ToolError("--background cannot capture a tab that is not showing: " + (cdpDown() ?? "") + ". Or drop --background (the tab is shown for a moment).") }
            back = tabs.values.first { $0.pos.wid == tab.pos.wid && $0.visible }
            try guardedOp(id) { try brave.select($0, $1) }
            usleep(350_000)
        }
        // Put the user's visible tab back once the capture is done.
        defer { restoreSelection(back, replacing: id) }
        var o = pick(a, ["ref", "selector"])
        o["op"] = "geom"
        let g = try agentCall(id, o)["v"] as? [String: Any] ?? [:]
        guard let w = tabs[id]?.pos.wid else { throw gone(id) }
        let iw = g["iw"] as? Double ?? 0, ih = g["ih"] as? Double ?? 0
        var region = g["r"] as? [Double]
        if region == nil, let r = a["region"] as? [NSNumber] { region = r.map(\.doubleValue) }
        let maxWidth = a["max_width"] as? Int ?? 1024
        if a["full"] as? Bool == true { return try fullShot(id, w, iw: iw, ih: ih, maxWidth: maxWidth, background: background) }

        // The extension captures the visible tab itself: no Screen Recording permission needed.
        if let jpeg = brave.capture(w) {
            try stillShown(id, w)
            if let shot = Capture.recode(jpeg, viewport: CGSize(width: iw, height: ih), region: region, maxWidth: maxWidth) {
                return [.image(shot.data), .text(shotNote(shot.width, shot.height, k: shot.k, region: region))]
            }
        }

        guard !background else { throw ToolError("--background: Brave could not capture this tab through the extension") }
        let wid = try cg(w)
        let (view, bounds) = try Capture.viewport(wid: wid, iw: iw, ih: ih)
        let z = iw > 0 ? Double(view.width) / iw : 1

        var crop = view
        var origin = (x: 0.0, y: 0.0)
        if let r = region, r.count == 4 {
            crop = CGRect(x: Double(view.minX) + r[0] * z, y: Double(view.minY) + r[1] * z, width: r[2] * z, height: r[3] * z).intersection(view)
            origin = (r[0], r[1])
        }
        let shot: (data: Data, width: Int, height: Int)
        var raised = false
        if Capture.onScreen(wid) {
            shot = try Capture.jpeg(wid: wid, bounds: bounds, crop: crop, maxWidth: maxWidth)
        } else {
            // macOS only renders windows on the active Space. Show Brave for a moment, then
            // go back and let the Space switch finish so the next capture is not mid-animation.
            let front = NSWorkspace.shared.frontmostApplication
            try guardedOp(id) { try brave.raise($0, $1) }
            defer {
                if let front, front.bundleIdentifier != "com.brave.Browser" {
                    front.activate()
                    usleep(700_000)
                }
            }
            var tries = 0
            while !Capture.onScreen(wid) && tries < 20 { usleep(100_000); tries += 1 }
            usleep(250_000)
            shot = try Capture.jpeg(wid: wid, bounds: bounds, crop: crop, maxWidth: maxWidth)
            raised = true
        }
        try stillShown(id, w)

        // Tell the model how image pixels map to the viewport px that act expects.
        let k = Double(crop.width) / z / Double(shot.width)
        var note = shotNote(shot.width, shot.height, k: k, region: origin.x != 0 || origin.y != 0 ? [origin.x, origin.y] : nil)
        if raised { note += "; Brave was brought forward briefly to capture" }
        if !Capture.plainViewport(window: bounds.size, iw: iw, ih: ih) { note += "; sidebar, zoom or docked panel: the crop may include browser chrome" }
        return [.image(shot.data), .text(note)]
    }

    /// A screenshot through the debugger: any tab, wherever it is, without selecting it or raising
    /// Brave. `--full` is one capture beyond the viewport (at most 16000 px tall).
    func cdpShot(_ id: Int, _ a: [String: Any]) throws -> [Content] {
        var o = pick(a, ["ref", "selector"])
        o["op"] = "geom"
        let g = try agentCall(id, o)["v"] as? [String: Any] ?? [:]
        var region = g["r"] as? [Double]
        if region == nil, let r = a["region"] as? [NSNumber] { region = r.map(\.doubleValue) }
        let maxWidth = a["max_width"] as? Int ?? 1024
        func send(_ cmds: [Cdp.Cmd], timeout: Int) throws -> [[String: Any]] {
            var out: (ok: [[String: Any]], fail: String?) = ([], nil)
            try guardedOp(id) { pos, e in
                guard let r = try brave.cdp(pos, e, Cdp.held(cmds), timeout: timeout) else { return false }
                out = r
                return true
            }
            if let fail = out.fail { throw ToolError("The screenshot failed (\(fail)). Retry, or drop --background.") }
            return out.ok
        }
        // Where the viewport is in the page, and how big the page is (CSS px).
        let m = try send([["m": "Page.getLayoutMetrics"]], timeout: 6000).last ?? [:]
        let view = m["cssLayoutViewport"] as? [String: Any] ?? [:], size = m["cssContentSize"] as? [String: Any] ?? [:]
        func n(_ d: [String: Any], _ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }
        let full = a["full"] as? Bool == true
        var clip: [String: Any] = ["scale": 1]
        var w = n(view, "clientWidth"), h = n(view, "clientHeight")
        if full {
            w = max(w, n(size, "width")); h = min(max(h, n(size, "height")), 16000)
            clip["x"] = 0; clip["y"] = 0
        } else if let r = region, r.count == 4 {
            clip["x"] = n(view, "pageX") + r[0]; clip["y"] = n(view, "pageY") + r[1]
            w = r[2]; h = r[3]
        } else {
            clip["x"] = n(view, "pageX"); clip["y"] = n(view, "pageY")
        }
        guard w > 0, h > 0 else { throw ToolError("Could not measure the page.") }
        clip["width"] = w; clip["height"] = h
        let shot = try send([["m": "Page.captureScreenshot", "p": ["format": "jpeg", "quality": 85, "clip": clip, "captureBeyondViewport": full]]], timeout: 12000).last ?? [:]
        guard let b64 = shot["data"] as? String, let jpeg = Data(base64Encoded: b64),
              let out = Capture.recode(jpeg, viewport: CGSize(width: w, height: h), region: nil, maxWidth: maxWidth) else {
            throw ToolError("The screenshot failed.")
        }
        var note = shotNote(out.width, out.height, k: out.k, region: full ? nil : region)
        if full, n(size, "height") > 16000 {
            note += "; top 16000 of \(Int(n(size, "height"))) px (the limit)\n\u{1E}page cut: for the rest, scroll and shot, or `text`"
        }
        return [.image(out.data), .text(note)]
    }

    /// A capture takes whatever the window shows: if the tab is no longer the one on show, the
    /// image may be of another tab (the user's) and is thrown away.
    func stillShown(_ id: Int, _ w: Int) throws {
        try sync(seen: false)
        guard let t = tabs[id], t.visible, t.pos.wid == w else { throw ToolError("the tab was switched away during capture") }
    }

    /// The whole page: scroll one viewport at a time, capture each, and stack them. Fixed and
    /// sticky elements (headers, cookie bars) are hidden after the first screen so they show once.
    func fullShot(_ id: Int, _ w: Int, iw: Double, ih: Double, maxWidth: Int, background: Bool) throws -> [Content] {
        let info = try exec(id, "var d=document.scrollingElement||document.documentElement;[scrollX,scrollY,d.scrollHeight].join(',')").split(separator: ",").compactMap { Double($0) }
        guard info.count == 3, iw > 0, ih > 0 else { throw ToolError("Could not measure the page.") }
        let (x0, y0) = (info[0], info[1])
        let limit = min(16000, ih * 12)
        let total = min(info[2], limit)
        var raised = false
        let front = NSWorkspace.shared.frontmostApplication
        defer {
            _ = try? exec(id, "(window.__smcpHid||[]).forEach(function(e){e[0].style.setProperty('visibility',e[1],e[2])});delete window.__smcpHid;scrollTo(\(x0),\(y0));''")
            if raised, let front, front.bundleIdentifier != "com.brave.Browser" { front.activate() }
        }
        func grab() throws -> CGImage {
            var data = brave.capture(w)
            if data == nil {
                guard !background else { throw ToolError("--background: Brave could not capture this tab through the extension") }
                let wid = try cg(w)
                if !Capture.onScreen(wid) {
                    try guardedOp(id) { try brave.raise($0, $1) }
                    raised = true
                    var tries = 0
                    while !Capture.onScreen(wid) && tries < 20 { usleep(100_000); tries += 1 }
                    usleep(250_000)
                }
                let (view, bounds) = try Capture.viewport(wid: wid, iw: iw, ih: ih)
                data = try Capture.jpeg(wid: wid, bounds: bounds, crop: view, maxWidth: 10000).data
            }
            try stillShown(id, w)
            guard let d = data, let src = CGImageSourceCreateWithData(d as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                throw ToolError("The screenshot failed.")
            }
            return img
        }
        var slices: [(img: CGImage, y: Double)] = []
        var y = 0.0
        while true {
            let at = Double(try exec(id, "scrollTo(0,\(min(y, max(0, total - ih))));scrollY")) ?? y
            usleep(slices.isEmpty ? 250_000 : 400_000)  // paint, lazy images; Brave also limits captures per second
            slices.append((try grab(), at))
            if slices.count == 1 {
                _ = try exec(id, "var H=window.__smcpHid=[];document.querySelectorAll('body *').forEach(function(e){var p=getComputedStyle(e).position;if(p==='fixed'||p==='sticky'){H.push([e,e.style.getPropertyValue('visibility'),e.style.getPropertyPriority('visibility')]);e.style.setProperty('visibility','hidden','important')}});''")
            }
            if at + ih >= total - 1 || slices.count >= 12 { break }
            y = at + ih
        }
        let s = Double(slices[0].img.width) / iw
        let height = min(total, (slices.last!.y) + ih)
        let pw = slices[0].img.width, ph = Int((height * s).rounded())
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ToolError("Image too large.") }
        // CoreGraphics puts y = 0 at the bottom. Later slices overwrite the overlap of earlier ones.
        for sl in slices {
            let top = sl.y * s
            ctx.draw(sl.img, in: CGRect(x: 0, y: Double(ph) - top - Double(sl.img.height), width: Double(sl.img.width), height: Double(sl.img.height)))
        }
        guard let img = ctx.makeImage() else { throw ToolError("Could not build the image.") }
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { throw ToolError("Could not encode the image.") }
        CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(dst), let shot = Capture.recode(data as Data, viewport: CGSize(width: iw, height: height), region: nil, maxWidth: maxWidth) else {
            throw ToolError("Could not encode the image.")
        }
        var note = shotNote(shot.width, shot.height, k: shot.k, region: nil)
        if info[2] > height + 1 {
            note += "; top \(Int(height)) of \(Int(info[2])) px (\(slices.count) screens, the limit)\n\u{1E}page cut: for the rest, scroll and shot, or `text`"
        } else {
            note += "; whole page, \(slices.count) screens"
        }
        if raised { note += "; Brave was brought forward briefly to capture" }
        return [.image(shot.data), .text(note)]
    }

    /// Tells the model how image pixels map to the viewport px that act expects.
    func shotNote(_ w: Int, _ h: Int, k: Double, region: [Double]?) -> String {
        var note = "\(w)x\(h)"
        let ox = region?.first ?? 0, oy = region.map { $0.count > 1 ? $0[1] : 0 } ?? 0
        if abs(k - 1) > 0.01 || ox != 0 || oy != 0 {
            note += "; viewport px = image px × \(String(format: "%.2f", k))"
            if ox != 0 || oy != 0 { note += " + (\(Int(ox)),\(Int(oy)))" }
        }
        return note
    }
}
