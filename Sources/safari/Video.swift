import AVFoundation
import Foundation
import ScreenCaptureKit
import VideoToolbox

/// `safari video start|stop`: a recording of one Safari window. The daemon spawns
/// `safari --video <json>`, which streams the window through ScreenCaptureKit into an HEVC
/// (hvc1, 8-bit Main) .mp4 until it gets SIGINT or SIGTERM, or after `Video.maxSeconds`.
/// It runs in its own process for the same reason screenshots do: a capture that stops calling
/// back must never hold up the daemon. State is in `video.json` (pid, file, tab), so a daemon
/// that restarted in between can still stop it.
/// Set by the recording helper's SIGINT/SIGTERM handler.
nonisolated(unsafe) var videoStopRequested: sig_atomic_t = 0

enum Video {
    static let maxSeconds: Double = 600
    static var statePath: String { Paths.dir + "/video.json" }
    /// Written by the helper: "recording", "done …" or "error: …".
    static var statusPath: String { Paths.dir + "/video.status" }

    struct State {
        let pid: pid_t
        let file: String
        let tab: String
    }

    static func currentStatus() -> String {
        (try? String(contentsOfFile: statusPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func state() -> State? {
        guard let d = FileManager.default.contents(atPath: statePath),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let pid = j["pid"] as? Int, let file = j["file"] as? String else { return nil }
        return State(pid: pid_t(pid), file: file, tab: j["tab"] as? String ?? "")
    }

    static func alive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    private static func status(_ s: String) {
        try? s.write(toFile: statusPath, atomically: true, encoding: .utf8)
    }

    /// Starts the helper for window `wid` and waits (≤ 4 s) until its first frame is written.
    static func start(wid: Int, file: String, tab: String) throws -> String {
        if let s = state(), alive(s.pid) { throw ToolError("Already recording \(s.tab) into \(s.file); `safari video stop` first.") }
        guard Capture.onScreen(wid) else {
            throw ToolError("The tab's window is not on this desktop (another Space, minimized or hidden): macOS does not draw it there, so a recording would stay blank. Move it here (`safari show` brings it forward), then start again.")
        }
        guard let exe = Bundle.main.executableURL else { throw ToolError("Cannot locate the safari binary for the video helper.") }
        let dir = (file as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(atPath: file)
        try? FileManager.default.removeItem(atPath: statusPath)
        let p = Process()
        p.executableURL = exe
        p.arguments = ["--video", jsonString(["wid": wid, "out": file])]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        try jsonString(["pid": Int(p.processIdentifier), "file": file, "tab": tab]).write(toFile: statePath, atomically: true, encoding: .utf8)
        let t0 = Date()
        while Date().timeIntervalSince(t0) < 4 {
            usleep(100_000)
            let st = currentStatus()
            if st == "recording" { return "recording \(tab) → \(file) (`safari video stop` ends it; at most \(Int(maxSeconds / 60)) min)" }
            if st.hasPrefix("error: ") { try? FileManager.default.removeItem(atPath: statePath); throw ToolError(String(st.dropFirst(7))) }
            if !p.isRunning { break }
        }
        kill(p.processIdentifier, SIGKILL)
        try? FileManager.default.removeItem(atPath: statePath)
        throw ToolError("The recording did not start (no frame from the window in 4 s). Recording needs Screen Recording permission for the app running safari (your terminal), and the window on this desktop.")
    }

    /// Stops the recording and waits (≤ 10 s) for the file to be finished.
    static func stop() throws -> String {
        guard let s = state() else { throw ToolError("Not recording.") }
        defer { try? FileManager.default.removeItem(atPath: statePath) }
        if alive(s.pid) {
            kill(s.pid, SIGINT)
            let t0 = Date()
            while alive(s.pid) && Date().timeIntervalSince(t0) < 10 { usleep(100_000) }
            if alive(s.pid) { kill(s.pid, SIGKILL) }
        }
        let st = currentStatus()
        let size = (try? FileManager.default.attributesOfItem(atPath: s.file)[.size] as? Int) ?? 0
        guard size > 0 else { throw ToolError("The recording failed" + (st.hasPrefix("error: ") ? ": " + st.dropFirst(7) : "") + "; no video was written.") }
        let info = st.hasPrefix("done ") ? " (" + st.dropFirst(5) + ")" : ""
        return "\(s.file) " + ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) + info
    }

    /// Kills a recording whose daemon is exiting (it would otherwise run to maxSeconds).
    static func stopQuietly() { if state() != nil { _ = try? stop() } }

    // MARK: helper process

    private final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        var stream: SCStream?
        var started = false
        var frames = 0
        var firstPTS = CMTime.zero
        var lastPTS = CMTime.zero
        var failure: String?
        let q = DispatchQueue(label: "video")

        init(out: URL, width: Int, height: Int) throws {
            writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
            // HEVC Main (8-bit) through VideoToolbox; AVFoundation tags it hvc1.
            input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String,
                    AVVideoExpectedSourceFrameRateKey: 60,
                ] as [String: Any],
            ])
            input.expectsMediaDataInRealTime = true
            super.init()
            guard writer.canAdd(input) else { throw ToolError("The HEVC encoder is not available.") }
            writer.add(input)
        }

        func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen, sb.isValid,
                  let att = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = att.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sb)
            if !started {
                guard writer.startWriting() else { failure = writer.error?.localizedDescription ?? "the writer did not start"; return }
                writer.startSession(atSourceTime: pts)
                firstPTS = pts
                started = true
                Video.status("recording")
            }
            if input.isReadyForMoreMediaData, input.append(sb) {
                frames += 1
                lastPTS = pts
            }
        }

        func stream(_ stream: SCStream, didStopWithError error: Error) {
            failure = error.localizedDescription
        }

        func finish() {
            let done = DispatchSemaphore(value: 0)
            if let stream { stream.stopCapture { _ in done.signal() }; _ = done.wait(timeout: .now() + 3) }
            q.sync {}
            guard started else { return }
            input.markAsFinished()
            writer.endSession(atSourceTime: lastPTS)
            writer.finishWriting { done.signal() }
            _ = done.wait(timeout: .now() + 5)
        }
    }

    /// Entry point of `safari --video <json>`.
    static func helperMain(_ json: String) -> Int32 {
        guard let spec = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let wid = spec["wid"] as? Int, let out = spec["out"] as? String else { return 2 }
        func fail(_ m: String) -> Int32 { status("error: " + m); return 1 }
        _ = CGMainDisplayID()  // a command-line process must touch the window server first
        var window: SCWindow?
        var err: String?
        let got = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { content, e in
            window = content?.windows.first { Int($0.windowID) == wid }
            err = e?.localizedDescription
            got.signal()
        }
        let t0 = Date()
        while got.wait(timeout: .now()) == .timedOut {
            if Date().timeIntervalSince(t0) > 5 { return fail("ScreenCaptureKit did not answer") }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        guard let w = window else {
            return fail("Could not find the window to record (\(err ?? "not listed")). Recording needs Screen Recording permission for the app running safari (your terminal).")
        }
        let filter = SCContentFilter(desktopIndependentWindow: w)
        let scale = CGFloat(filter.pointPixelScale)
        // Even sizes for the encoder.
        let width = Int(w.frame.width * scale) & ~1, height = Int(w.frame.height * scale) & ~1
        let cfg = SCStreamConfiguration()
        cfg.width = width
        cfg.height = height
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.showsCursor = true
        cfg.ignoreShadowsSingleWindow = true
        cfg.queueDepth = 6
        let rec: Recorder
        do { rec = try Recorder(out: URL(fileURLWithPath: out), width: width, height: height) } catch let e as ToolError { return fail(e.msg) } catch { return fail("\(error)") }
        let stream = SCStream(filter: filter, configuration: cfg, delegate: rec)
        rec.stream = stream
        do { try stream.addStreamOutput(rec, type: .screen, sampleHandlerQueue: rec.q) } catch { return fail("\(error.localizedDescription)") }
        var startErr: String?
        let started = DispatchSemaphore(value: 0)
        stream.startCapture { e in startErr = e?.localizedDescription; started.signal() }
        while started.wait(timeout: .now()) == .timedOut { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        if let startErr { return fail(startErr) }

        // SIGINT/SIGTERM end the recording (a plain handler: it only sets a flag); so does the time limit.
        signal(SIGINT) { _ in videoStopRequested = 1 }
        signal(SIGTERM) { _ in videoStopRequested = 1 }
        let begin = Date()
        while videoStopRequested == 0 && rec.failure == nil && Date().timeIntervalSince(begin) < maxSeconds {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
        }
        rec.finish()
        if let f = rec.failure, rec.frames == 0 { return fail(f) }
        let secs = rec.started ? CMTimeGetSeconds(CMTimeSubtract(rec.lastPTS, rec.firstPTS)) : 0
        status(String(format: "done %.1f s, %d frames, %dx%d HEVC", secs, rec.frames, width, height))
        return 0
    }
}
