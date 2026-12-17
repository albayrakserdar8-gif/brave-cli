import XCTest
@testable import brave

final class OwnerTests: XCTestCase {
    func testIndependentDefaultsAndRestoration() {
        var tabs = TabOwners()
        tabs.current = 10
        tabs.active = "one"
        XCTAssertNil(tabs.current)
        XCTAssertFalse(tabs.permits(10))
        tabs.add(1)
        tabs.current = 1
        tabs.active = "two"
        tabs.add(2)
        tabs.current = 2
        XCTAssertFalse(tabs.permits(1))
        let saved = tabs.saved([1, 2])
        tabs.retain([1, 10])
        XCTAssertTrue(tabs.defaultLost)
        tabs.active = "one"
        XCTAssertEqual(tabs.current, 1)
        XCTAssertFalse(tabs.defaultLost)
        tabs.release(1)
        XCTAssertFalse(tabs.permits(1))
        tabs.active = ""
        XCTAssertTrue(tabs.permits(1))
        XCTAssertEqual(tabs.current, 10)
        var restored = TabOwners()
        restored.restore(saved, opened: [1])
        XCTAssertFalse(restored.permits(1))
        XCTAssertTrue(restored.permits(2))
        restored.active = "one"
        XCTAssertTrue(restored.permits(1))
    }

    func testProfileAndOwnerValidation() {
        for bad in ["..", "/a", "a\nb", "Türk", String(repeating: "a", count: 33)] {
            XCTAssertFalse(TabOwners.valid(bad))
            XCTAssertFalse(Paths.validProfile(bad))
        }
        XCTAssertTrue(TabOwners.valid("run_1-A"))
        XCTAssertTrue(Paths.validProfile("work2"))
        XCTAssertFalse(Paths.validProfile("Work"))
        XCTAssertEqual(Bridge.proof("ext", "n", profile: ""), "ext:n")
        XCTAssertEqual(Bridge.proof("srv", "n", profile: "work"), "srv:work:n")
    }

    func testProbeAndGroupParsing() throws {
        XCTAssertThrowsError(try CLI.parse(["t1","group","t1"]))
        XCTAssertThrowsError(try CLI.parse(["t1","group","other"]))
        XCTAssertThrowsError(try CLI.parse(["t1","ax","--offset","-1"]))
        XCTAssertEqual(try CLI.parse(["t1","group","t2"]).args["ids"] as? [String], ["t1","t2"])
        XCTAssertEqual(try CLI.parse(["t3","ax","-q","Kaydet"]).args["query"] as? String, "Kaydet")
    }
}
