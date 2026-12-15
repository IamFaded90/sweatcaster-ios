import XCTest
@testable import PhoneAgentCore

final class LocalReadOrderTests: XCTestCase {
    func testSpecialistCanOnlyReorderEligibleReads() {
        let items: [AgentToolSpec] = [.calculator, .init("send","",changesData:true),
            .init("ask","",approval:true), .init("open","",replaySafe:false),
            AgentToolDiscovery.spec, .init("files",""), .init("other","")]
        let scores: [String:Float] = ["calculator":0.65,"send":1,"ask":1,"open":1,"tool_help":1,"files":0.93,"missing":1]
        XCTAssertEqual(AgentToolDiscovery.localReadOrder(items, scores: scores).map(\.name),
                       ["files","send","ask","open","tool_help","calculator","other"])
        for value in [Float.nan, .infinity, 1.1, 0.92, 0.93] {
            var ambiguous = scores
            ambiguous["calculator"] = value
            XCTAssertEqual(AgentToolDiscovery.localReadOrder(items, scores: ambiguous).map(\.name), items.map(\.name))
        }
    }
}
