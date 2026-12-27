import XCTest
@testable import PhoneAgentCore

final class DomainIndexTests: XCTestCase {
    func testExplainWithoutOpeningPrivateData() {
        let question = "Forklar hvad en indbakke er, uden at åbne min mail."
        XCTAssertEqual(AgentChatIntent.classify(question, hasSharedMaterial: false), .conversation)
        XCTAssertEqual(AgentChatIntent.classify(question, hasSharedMaterial: true), .automatic)
        XCTAssertEqual(AgentChatIntent.classify(question + " Find også min aftale.", hasSharedMaterial: false), .automatic)
    }

    func testCompactGoalMenuUsesTheActualPhoneCatalog() throws {
        let menu = try XCTUnwrap(AgentWorkPlan.goalInstructions(AgentToolCatalog.phone))
        XCTAssertTrue(AgentWorkPlan.isGoalSelection(menu))
        XCTAssertFalse(AgentWorkPlan.isGoalSelection(AgentWorkPlan.rules))
        for item in AgentToolCatalog.phone {
            XCTAssertTrue(menu.contains("\n" + item.name + ": "))
        }
        XCTAssertNil(AgentWorkPlan.goalInstructions([]))
        let huge = (0..<60).map { AgentToolSpec("item_\($0)", String(repeating: "a", count: 100)) }
        XCTAssertNil(AgentWorkPlan.goalInstructions(huge))
    }

    func testGoalHintsCannotGrantToolsOrCarryArguments() {
        let allowed = AgentToolCatalog.phone.filter { ["mail_find", "mail_read"].contains($0.name) }
        func hints(_ text: String) -> [String]? { AgentWorkPlan.goalHints(text, allowed: allowed) }
        XCTAssertEqual(hints(#"{"tools":["mail_find","mail_read"]}"#), ["mail_find","mail_read"])
        XCTAssertEqual(hints(#"{"tools":[]}"#), [])
        XCTAssertNil(hints(#"{"tools":["mail_read","mail_read"]}"#))
        XCTAssertNil(hints(#"{"tools":["web_search"]}"#))
        XCTAssertNil(hints(#"{"tools":["mail_read"],"input":"123"}"#))
        XCTAssertNil(hints(#"{"tools":[{"tool":"mail_read","input":"123"}]}"#))
        XCTAssertNil(AgentWorkPlan.goalHints(
            #"{"tools":["date","calendar_list","workspace_list","mail_read","mail_find","web_search"]}"#,
            allowed: AgentToolCatalog.phone))
    }

    func testReadingGoalsSurfaceLookupOnlyWhenPermitted() {
        for (read, lookup) in [("workspace_read","workspace_list"), ("mail_read","mail_find")] {
            let pair = #"{"tools":["\#(lookup)","\#(read)"]}"#
            XCTAssertEqual(AgentWorkPlan.goalHints(pair, allowed: AgentToolCatalog.phone,
                request: "Læs den om bestyrelsen."), [read])
            XCTAssertEqual(AgentWorkPlan.goalHints(pair, allowed: AgentToolCatalog.phone,
                request: "Find den om bestyrelsen og læs den."), [lookup, read])
            XCTAssertNil(AgentWorkPlan.goalHints(pair,
                allowed: AgentToolCatalog.phone.filter { $0.name != lookup }, request: "Læs den om bestyrelsen."))
            let menu = AgentToolDiscovery.compactDescriptions(AgentToolCatalog.phone, domain: nil,
                required: [], described: [], goals: [read])
            XCTAssertTrue(menu.contains(read + ": "))
            XCTAssertTrue(menu.contains(lookup + ": "))
            let restricted = AgentToolDiscovery.compactDescriptions(
                AgentToolCatalog.phone.filter { $0.name != lookup }, domain: nil,
                required: [], described: [], goals: [read])
            XCTAssertFalse(restricted.split(separator: "\n").contains { $0.hasPrefix(lookup + ": ") || String($0) == lookup })
        }
    }

    func testCalendarCapabilitiesAreNotAnAppointment() {
        XCTAssertTrue(AgentToolDiscovery.asksAboutToolsOnly("Hvilke værktøjer kan du bruge til min kalender?"))
        XCTAssertFalse(AgentToolDiscovery.asksAboutToolsOnly("Opret en aftale i min kalender."))
        XCTAssertTrue(AgentToolDiscovery.asksAboutToolsOnly("Hvad kan du med min kalender?"))
        XCTAssertFalse(AgentToolDiscovery.asksAboutToolsOnly("Hvad kan du med min kalender? Vis mine aftaler."))
        XCTAssertFalse(AgentToolDiscovery.asksAboutToolsOnly("Hvilke værktøjer har du? Slå også min aftale op."))
    }
    func testDescriptionBudgetRatherThanJustToolCount() {
        let short = (0..<33).map { AgentToolSpec("item_\($0)", "Find oplysninger") }
        XCTAssertTrue(AgentToolDiscovery.fitsSinglePass(short))
        let long = (0..<25).map { AgentToolSpec("item_\($0)", String(repeating: "a", count: 210)) }
        XCTAssertFalse(AgentToolDiscovery.fitsSinglePass(long))
    }

    func testConversationHidesOptionalToolsButNotRequiredReads() {
        let tools = (0..<10).map { AgentToolSpec("example_\($0)", "detaljer") } + [.publicSearch]
        let text = AgentToolDiscovery.compactDescriptions(tools, domain: "ingen", required: [], described: [])
        XCTAssertFalse(text.contains("web_search"))
        XCTAssertFalse(text.contains("example_"))
        let required = AgentToolDiscovery.compactDescriptions(tools, domain: "ingen",
            required: ["web_search"], described: Set(tools.prefix(9).map(\.name)))
        XCTAssertTrue(required.contains("web_search: " + AgentToolSpec.publicSearch.summary))
    }

    func testDomainIsNotACapabilityGrant() {
        let tools = [AgentToolSpec.publicSearch]
        XCTAssertEqual(AgentToolDiscovery.domainChoice(#"{"domain":"web"}"#, allowed: tools), "web")
        XCTAssertNil(AgentToolDiscovery.domainChoice(#"{"domain":"mail"}"#, allowed: tools))
        XCTAssertNil(AgentToolDiscovery.domainChoice(#"{"domain":"web","tool":"web_search"}"#, allowed: tools))
        XCTAssertNil(AgentToolDiscovery.domainChoice("web", allowed: tools))
        XCTAssertFalse(AgentToolDiscovery.domainPrompt(tools, request: "Hej").contains("mail_find"))
    }

    func testCompactSchemaLimitAndScope() {
        let tools = (0..<30).map { AgentToolSpec("example_\($0)", "detaljer") } + [.publicSearch]
        let normal = AgentToolDiscovery.compactDescriptions(tools, domain: "web", required: [], described: [])
        XCTAssertTrue(normal.contains("web_search: " + AgentToolSpec.publicSearch.summary))
        XCTAssertEqual(normal.split(separator: "\n").filter { $0.contains(": ") }.count, 5)
        let expanded = AgentToolDiscovery.compactDescriptions(tools, domain: "web", required: ["mail_find"],
                                                             described: Set(tools.map(\.name)))
        XCTAssertEqual(expanded.split(separator: "\n").filter { $0.contains(": ") }.count, 8)
        XCTAssertFalse(expanded.contains("mail_find"))
    }

    func testSharedContracts() {
        XCTAssertEqual(AgentToolSpec.publicSearch.fields.field, "query")
        XCTAssertEqual(AgentToolSpec.calculator.fields.field, "expression")
        XCTAssertEqual(AgentToolSpec("calendar_list", "").fields.days, 365)
        XCTAssertTrue(AgentToolSpec("web_read", "").fields.requiresURL)
        XCTAssertTrue(AgentToolSpec.localScript.changesData)
        XCTAssertFalse(AgentToolDiscovery.spec.receiptEligible)
        XCTAssertFalse(AgentToolSpec("receipt_read", "").receiptEligible)
        XCTAssertTrue(AgentToolSpec.publicSearch.receiptEligible)
        let policy = AgentToolPolicy(deniedGroups: ["Web"], deniedTools: [])
        XCTAssertFalse(AgentToolSpec.publicSearch.available(to: policy, web: true, mail: true))
    }
}
