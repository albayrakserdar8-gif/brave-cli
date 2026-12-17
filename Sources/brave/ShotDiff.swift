import CoreGraphics
import Foundation
import ImageIO

/// Pixel comparison runs in the client, independent of Brave and the daemon.
enum ShotDiff {
    struct Raster {
        let width: Int
        let height: Int
        var rgba: [UInt8]

        init(path: String) throws {
            let url = URL(fileURLWithPath: path)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.height > 0, image.width > 0, image.width <= 32_000_000 / image.height
            else { throw ToolError("Cannot decode \(path) or image exceeds 32 megapixels") }
            width = image.width
            height = image.height
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
                else { throw ToolError("Cannot allocate screenshot buffer") }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            rgba = bytes
        }

        func writeMask(_ path: String) throws {
            let data = NSMutableData()
            guard let provider = CGDataProvider(data: Data(rgba) as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
                  let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)
            else { throw ToolError("Cannot create PNG mask") }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { throw ToolError("PNG encoding failed") }
            try (data as Data).write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Reuse the second buffer for the mask. Coordinates start at the top left.
    static func compare(_ baseline: Raster, _ actual: inout Raster, threshold: Int) throws -> [String: Any] {
        let w = baseline.width, h = baseline.height
        guard actual.width == w && actual.height == h else {
            throw ToolError("Screenshot sizes differ: \(w)x\(h) vs \(actual.width)x\(actual.height)")
        }
        var left = w, top = h, right = -1, bottom = -1, count = 0
        for i in stride(from: 0, to: actual.rgba.count, by: 4) {
            var changed = false
            for c in i..<(i + 4) where abs(Int(baseline.rgba[c]) - Int(actual.rgba[c])) > threshold {
                changed = true
                break
            }
            if changed {
                let x = i / 4 % w, y = i / 4 / w
                count += 1
                left = min(left, x); top = min(top, y)
                right = max(right, x); bottom = max(bottom, y)
            }
            actual.rgba[i] = changed ? 255 : 0
            actual.rgba[i + 1] = 0
            actual.rgba[i + 2] = 0
            actual.rgba[i + 3] = changed ? 255 : 0
        }
        var result: [String: Any] = ["changed": count, "pixels": w * h, "width": w, "height": h,
                                     "fraction": Double(count) / Double(w * h), "threshold": threshold]
        if count > 0 { result["bounds"] = [left, top, right - left + 1, bottom - top + 1] }
        return result
    }

    static func run(_ args: [String: Any], out: String?) -> Int32 {
        do {
            guard let files = args["files"] as? [String], files.count == 2, let threshold = args["threshold"] as? Int
            else { throw ToolError("Expected two screenshots and a threshold") }
            let baseline = try Raster(path: files[0])
            var actual = try Raster(path: files[1])
            var fields = try compare(baseline, &actual, threshold: threshold)
            if let out {
                try actual.writeMask(out)
                fields["file"] = out
            }
            if Out.json { Out.fields = fields } else { Out.data(jsonString(fields)) }
            return 0
        } catch let e as ToolError { return Out.fail(e.msg) }
        catch { return Out.fail(error.localizedDescription) }
    }
}
