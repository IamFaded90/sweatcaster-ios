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

    func testDanishLookupBreaksSemanticTieWithoutPromotingWrites() {
        let catalog: [AgentToolSpec] = [
            .init("read", "Læs detaljer om en post", inputSources: ["lookup"]),
            .init("send", "Send kalenderen", changesData: true),
            .init("lookup", "Søg i din kalender"), .init("unsafe", "Søg", approval: true)
        ]
        let scores: [String:Float] = ["read":0.84, "lookup":0.84, "send":1, "unsafe":1, "mail_find":1]
        let q = "Hvad sker der i kalenderen?"
        XCTAssertEqual(AgentToolDiscovery.localReadOrder(catalog, scores: scores, query: q).map(\.name),
                       ["lookup","send","read","unsafe"])
        let task = AgentRecord(owner: UUID(), goal: q, model: "phone")
        XCTAssertEqual(AgentToolDiscovery.ordered(catalog, task: task, required: [], semantic: scores).first?.name, "lookup")
        XCTAssertEqual(AgentToolDiscovery.ordered(catalog, task: task, required: ["read"], semantic: scores).first?.name, "read")
        XCTAssertEqual(AgentToolDiscovery.localReadOrder(catalog, scores: ["read":0.79,"lookup":0.79], query: q).first?.name, "read")
        XCTAssertEqual(AgentToolDiscovery.localReadOrder(catalog, scores: scores, query: "Kan du lige").first?.name, "read")
    }

    func testLongTurnToolDiscovery() {
        let generic = (0..<120).map { AgentToolSpec("generic_\($0)", "Billede") }
        let tools = generic + [AgentToolSpec("events","Kalender"), AgentToolSpec("stock","Lagerstatus"),
                               AgentToolSpec("write","Kalender",changesData:true), AgentToolDiscovery.spec]
        let q = String(repeating:"🌊",count:160) + " lagerstatus " + String(repeating:"x ",count:160) + " se kalenderen"
        let list = AgentToolDiscovery.embeddingCandidates(tools, query:q)
        XCTAssertEqual(list.count,16)
        XCTAssertTrue(list.contains { $0.name == "events" })
        XCTAssertTrue(list.contains { $0.name == "stock" })
        XCTAssertFalse(list.contains { $0.name == "write" || $0.name == "tool_help" })
    }

    func testBoundedShortlistIncludesLateDanishMatchAndRespectsScope() throws {
        let generic = (0..<21).map { AgentToolSpec("generic_\($0)", "Billede") }
        let calendar = AgentToolSpec("events", "Notater om kalender")
        let all = generic + [.init("send","Kalenderen",changesData:true), .init("open","Kalenderen",approval:true),
                             .init("other","Kalenderen",replaySafe:false), AgentToolDiscovery.spec, calendar]
        let query = "kalenderen"
        let list = AgentToolDiscovery.embeddingCandidates(all, query:query)
        XCTAssertEqual(list.count,16)
        XCTAssertEqual(list.first?.name, "events")
        XCTAssertEqual(try AgentToolDiscovery.names(#"{"query":"kalenderen"}"#, allowed:[calendar]), ["events"])
        XCTAssertTrue(list.allSatisfy { $0.name == "events" || $0.name.hasPrefix("generic_") })
        XCTAssertFalse(AgentToolDiscovery.embeddingCandidates(Array(all.dropLast()), query:query).contains { $0.name == "events" })
        XCTAssertEqual(AgentToolDiscovery.embeddingCandidates(generic, query:"").map(\.name), generic.prefix(16).map(\.name))
    }

    func testEmbeddingMemoIsOwnerModelDimensionAndContentScoped() {
        let cache = AgentToolVectorCache()
        let owner = UUID(), tool = AgentToolSpec("events", "Læs kalender")
        var count = 0
        func vector(_ item: AgentToolSpec, _ id: UUID, _ model: String, _ d: Int) -> [Float]? {
            cache.vector(for: item, owner: id, model: model, dimension: d) { text in
                XCTAssertEqual(text, "\(item.name): \(item.title)")
                count += 1
                return Array(repeating:1, count:d)
            }
        }
        XCTAssertEqual(vector(tool, owner, "a", 2), [1,1])
        XCTAssertEqual(vector(tool, owner, "a", 2), [1,1])
        XCTAssertEqual(count, 1)
        XCTAssertEqual(vector(tool, UUID(), "a", 2), [1,1])
        XCTAssertEqual(vector(tool, owner, "b", 2), [1,1])
        XCTAssertEqual(vector(tool, owner, "a", 3), [1,1,1])
        XCTAssertEqual(vector(.init("events", "Nyt indhold"), owner, "a", 2), [1,1])
        XCTAssertNil(vector(.init("events", "Læs kalender", approval:true), owner, "a", 2))
        XCTAssertEqual(count, 5)
    }

    func testInvalidVectorsNeverPoisonCache() {
        let cache = AgentToolVectorCache()
        let owner = UUID(), tool = AgentToolSpec("lookup", "Søg")
        for value: [Float] in [[.nan, 1],[0,0],[1],[1,.infinity]] {
            XCTAssertNil(cache.vector(for: tool, owner: owner, model:"a", dimension:2) { _ in value })
        }
        XCTAssertEqual(cache.vector(for: tool, owner: owner, model:"a", dimension:2) { _ in [1,0] }, [1,0])
    }
}
