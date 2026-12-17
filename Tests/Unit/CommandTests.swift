import XCTest
@testable import brave

final class CommandTests: XCTestCase {
    func testPlanValidation() throws {
        for invalid in [["js", "-"], ["js"], ["batch"], ["--ext", "reload"], ["stop"], ["mcp"], []] {
            XCTAssertThrowsError(try Batch([["help"], invalid]))
        }
        XCTAssertThrowsError(try Batch([]))
        XCTAssertThrowsError(try Batch(Array(repeating: ["help"], count: 101)))
        let input = "quotes ' \" $(echo unsafe)\nİstanbul"
        let plan = try Batch([["t1", "js", input], ["t2", "table"]])
        XCTAssertEqual(plan.steps[0].args["code"] as? String, input)
        XCTAssertEqual(plan.steps[1].args["json"] as? Bool, true)
    }

    func testOutputScope() throws {
        let result = Out.capture {
            Out.note("outside")
            let bad = Out.capture { Out.fields["tab"] = "t1"; return Out.fail("bad") }
            XCTAssertEqual(bad["error"] as? String, "bad")
            let steps = try! Batch([["help", "read"], ["help", "fill"]]).execute()
            XCTAssertEqual(steps.count, 2)
            XCTAssertTrue((steps[1]["text"] as? String)?.hasPrefix("brave [T] fill") == true)
            return 0
        }
        XCTAssertNil(result["tab"])
        XCTAssertNil(result["error"])
        XCTAssertNil(result["text"])
        XCTAssertEqual(result["notes"] as? [String], ["outside"])
    }

    func testRPC() throws {
        var rpc = MCP()
        XCTAssertNotNil(rpc.respond("{")?["error"])
        XCTAssertNil(rpc.respond(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        let initReply = rpc.respond(#"{"jsonrpc":"2.0","method":"initialize","params":{"protocolVersion":"2025-06-18"},"id":0}"#)
        XCTAssertEqual((initReply?["result"] as? MCP.Object)?["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNotNil(rpc.respond(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)?["result"])
        let call = #"{"jsonrpc":"2.0","id":"a","method":"tools/call","params":{"name":"brave","arguments":{"steps":[["help","read"]]}}}"#
        XCTAssertEqual(rpc.respond(call)?["id"] as? String, "a")
        XCTAssertNotNil(rpc.respond(call)?["result"])
        XCTAssertNotNil(rpc.respond(call.replacingOccurrences(of: "help", with: "invalid"))?["error"])
    }
}
