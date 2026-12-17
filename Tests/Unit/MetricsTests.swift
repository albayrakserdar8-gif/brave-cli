import XCTest
@testable import brave

final class MetricsTests: XCTestCase {
    func testSamplesStayOnTheRequestedTab() throws {
        let plan = try Metrics(count: 3, interval: 250)
        var sleeps = [Double]()
        let values = try plan.collect(tab: "t9", send: { tab in
            XCTAssertEqual(tab, "t9")
            return ["ok": true, "tab": tab, "text": "{\"Nodes\":2}"]
        }, sleep: { sleeps.append($0) })
        XCTAssertEqual(values, Array(repeating: ["Nodes": 2], count: 3))
        XCTAssertEqual(sleeps, [0.25, 0.25])
        for bad in [["ok": false, "kind": "gone"], ["ok": true, "tab": "t8", "text": "{\"Nodes\":2}"],
                    ["ok": true, "tab": "t9", "text": "invalid"]] as [[String: Any]] {
            XCTAssertThrowsError(try plan.collect(tab: "t9", send: { _ in bad }, sleep: { _ in XCTFail() }))
        }
    }

    func testSamplingLimits() {
        XCTAssertThrowsError(try CLI.parse(["t1", "metrics", "--interval", "100"]))
        XCTAssertThrowsError(try CLI.parse(["t1", "metrics", "--samples", "121"]))
        XCTAssertThrowsError(try CLI.parse(["t1", "metrics", "--samples", "2", "--interval", "0"]))
    }
}
