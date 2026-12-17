import XCTest
@testable import brave

final class ShotDiffTests: XCTestCase {
    private func icon(_ size: Int) throws -> ShotDiff.Raster {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try ShotDiff.Raster(path: root.appendingPathComponent("Extension/bridge/images/icon-\(size).png").path)
    }

    func testThresholdBoundsAndMask() throws {
        var base = try icon(48)
        base.rgba = Array(repeating: 255, count: base.rgba.count)
        var actual = base
        actual.rgba[4 * (2 * 48 + 1)] = 245
        actual.rgba[4 * (5 * 48 + 9) + 2] = 244
        var copy = actual
        let all = try ShotDiff.compare(base, &copy, threshold: 0)
        XCTAssertEqual(all["changed"] as? Int, 2)
        XCTAssertEqual(all["bounds"] as? [Int], [1, 2, 9, 4])
        let some = try ShotDiff.compare(base, &actual, threshold: 10)
        XCTAssertEqual(some["changed"] as? Int, 1)
        XCTAssertEqual(some["bounds"] as? [Int], [9, 5, 1, 1])
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: path) }
        try actual.writeMask(path.path)
        XCTAssertThrowsError(try copy.writeMask(path.path))
        XCTAssertEqual(try ShotDiff.Raster(path: path.path).rgba, actual.rgba)
    }

    func testInvalidInputs() throws {
        var second = try icon(96)
        XCTAssertThrowsError(try ShotDiff.compare(icon(48), &second, threshold: 0))
        XCTAssertThrowsError(try CLI.parse(["diff-shot", "a", "b", "--threshold", "256"]))
        XCTAssertThrowsError(try CLI.parse(["diff-shot", "a"]))
        XCTAssertThrowsError(try ShotDiff.Raster(path: #filePath))
    }
}
