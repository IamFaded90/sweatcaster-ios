import XCTest
#if !SWIFT_PACKAGE
@testable import SweatCaster
#endif

final class AgentSkillLibraryTests: XCTestCase {
    func testHintPreparesOnlyThisOwnersNewDraftAndRechecksExactRuleOnTap() throws {
        typealias Library = AgentSkillLibrary
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Library.Store(root: root), owner = UUID(), other = UUID()
        let rule = Library.WorkflowRule(condition: .shipping, unclear: .flag)
        let method = try Library.workflow(name: "Tjek totalpris", steps: [.source, .calculate], owner: owner, rule: rule)
        let privateMethod = try Library.workflow(name: method.name, steps: [.source], owner: other, rule: rule)
        try store.add(method)
        try store.add(privateMethod)
        let draft = "  Sammenhold de to tilbud inkl. fragt.\nVis den billigste 🧾  "
        let snapshot = try store.load()
        let hint = try XCTUnwrap(Library.WorkflowHint.best(in: snapshot, owner: owner, draft: draft,
                                                          available: ["documents"], limit: 1_200))
        XCTAssertEqual(hint.method.id, method.id)
        XCTAssertTrue(store.selected(bot: owner, question: draft, available: ["documents"]).isEmpty)
        func apply(_ user: UUID, _ allowed: Set<String> = ["documents"], _ count: Int = 1_200) -> String? {
            store.applying(hint, owner: user, draft: draft, available: allowed, limit: count)
        }
        let updated = try XCTUnwrap(apply(owner))
        XCTAssertEqual(updated, method.invocation + "\n" + draft)
        XCTAssertEqual(store.selected(bot: owner, question: updated, available: ["documents"]), [method])
        XCTAssertNil(apply(other))
        XCTAssertNil(apply(owner, []))
        XCTAssertNil(apply(owner, ["documents"], updated.unicodeScalars.count - 1))
        XCTAssertNil(store.applying(hint, owner: owner, draft: updated, available: ["documents"], limit: 1_200))
        XCTAssertEqual(try store.load(), snapshot)
        try store.change(method, owner: owner, .setRule(.init(condition: .shipping, unclear: .ask)))
        XCTAssertNil(apply(owner))
        let revised = try XCTUnwrap(try store.load().first { $0.id == method.id })
        try store.change(revised, owner: owner, .remove)
        XCTAssertNil(apply(owner))
    }

    func testHintsNeedSpecificUnambiguousSavedRuleAndAvailableInputs() throws {
        typealias Library = AgentSkillLibrary
        let owner = UUID()
        func saved(_ name: String, _ condition: Library.WorkflowRule.Condition, _ step: Library.WorkflowStep) throws -> Library.Skill {
            try Library.workflow(name: name, steps: [step], owner: owner, rule: .init(condition: condition, unclear: .flag))
        }
        let shipping = try saved("Totalpris", .shipping, .calculate)
        let evidence = try saved("Kildekritik", .evidence, .web)
        let reply = try saved("Svar på mail", .duplicate, .mail)
        let another = try saved("Lager", .shipping, .calculate)
        func pick(_ text: String, extra: [Library.Skill] = [], tools: Set<String> = ["web", "mail"]) -> Library.Skill? {
            Library.WorkflowHint.best(in: [shipping, evidence, reply] + extra, owner: owner, draft: text,
                                     available: tools, limit: 2_000)?.method
        }
        XCTAssertEqual(pick("Hvad koster det med levering?"), shipping)
        XCTAssertEqual(pick("Find belæg for påstanden"), evidence)
        XCTAssertEqual(pick("Lav en kladde til mailtråden"), reply)
        XCTAssertNil(pick("Lav en kladde til mailtråden", tools: ["web"]))
        XCTAssertNil(pick("Spørg om de manglende oplysninger i svarudkastet igen"))
        XCTAssertNil(pick("Hvad koster det med levering?", extra: [another]))
        XCTAssertEqual(pick("Beregn totalpris med fragt", extra: [another]), shipping)
        for draft in ["Hej med dig", "Er fragt dyrt?", "Ret kun fragt i tilbud A", "Find kilder uden arbejdsmetode",
                      "Tjek kilderne\n" + Library.Recipe.invoice.heading, "Hvad betyder dokumentation?"] {
            XCTAssertNil(pick(draft), draft)
        }
        var disabled = evidence
        disabled.enabledFor = []
        let noRule = try Library.workflow(name: "Find belæg", steps: [.web], owner: owner)
        XCTAssertNil(Library.WorkflowHint.best(in: [noRule, disabled], owner: owner, draft: "Find belæg for påstanden",
                                              available: ["web"], limit: 1_200))
    }

    func testConditionalRuleHasThreeSyntheticCasesAndNoExampleDataInPlanner() throws {
        typealias Rule = AgentSkillLibrary.WorkflowRule
        let owner = UUID()
        for condition in Rule.Condition.allCases {
            for unclear in Rule.Unclear.allCases {
                let rule = Rule(condition: condition, unclear: unclear)
                XCTAssertEqual(rule.examples.map(\.matches), [true, false, nil])
                XCTAssertEqual(rule.outcome(nil), unclear.title)
                XCTAssertNotEqual(rule.outcome(true), rule.outcome(false))
                let method = try AgentSkillLibrary.workflow(name: "Kontrollér", steps: [.source, .web, .mail, .calculate],
                                                            owner: owner, rule: rule)
                for example in rule.examples {
                    XCTAssertTrue(method.effectiveInstructions.contains(rule.outcome(example.matches)))
                    XCTAssertFalse(method.effectiveInstructions.contains(example.input))
                }
                XCTAssertLessThanOrEqual(method.effectiveInstructions.count, 650)
            }
        }
        let shipping = Rule(condition: .shipping, unclear: .flag)
        XCTAssertEqual(shipping.outcome(true), "Medregn fragten kun én gang.")
        XCTAssertEqual(shipping.outcome(false), "Læg særskilt oplyst fragt til én gang.")
    }

    func testRuleEditsArePrivateExplicitReversibleAndDoNotChangeAccess() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentSkillLibrary.Store(root: root), owner = UUID(), other = UUID()
        let original = try AgentSkillLibrary.workflow(name: "Kontrollér", steps: [.source, .calculate], owner: owner)
        let rule = AgentSkillLibrary.WorkflowRule(condition: .shipping, unclear: .ask)
        let second = try AgentSkillLibrary.workflow(name: original.name, steps: [.source], owner: other)
        try store.add(original)
        try store.add(second)
        XCTAssertThrowsError(try store.change(original, owner: other, .setRule(rule)))
        XCTAssertThrowsError(try store.change(original, owner: other, .remove))
        try store.change(original, owner: owner, .setRule(rule))
        let reopened = AgentSkillLibrary.Store(root: root)
        let edited = try XCTUnwrap(try reopened.load().first { $0.id == original.id })
        XCTAssertEqual(edited.revision, 2)
        XCTAssertEqual(edited.enabledFor, original.enabledFor)
        XCTAssertEqual(edited.requestedTools, original.requestedTools)
        XCTAssertThrowsError(try reopened.change(original, owner: owner, .remove))
        XCTAssertTrue(reopened.instructions(bot: owner, question: original.invocation, available: []).isEmpty)
        XCTAssertTrue(reopened.instructions(bot: owner, question: "Kontrollér fragten").isEmpty)
        XCTAssertTrue(reopened.instructions(bot: owner, question: original.invocation, available: ["documents"]).contains(rule.instruction))
        XCTAssertFalse(reopened.instructions(bot: other, question: original.invocation).contains(rule.instruction))
        XCTAssertThrowsError(try reopened.change(edited, owner: other, .undoRule))
        try reopened.change(edited, owner: owner, .undoRule)
        let restored = try XCTUnwrap(try reopened.load().first { $0.id == original.id })
        XCTAssertEqual(restored.revision, 3)
        XCTAssertNil(restored.rule)
        XCTAssertNil(restored.previousRule)
        XCTAssertThrowsError(try reopened.change(restored, owner: owner, .undoRule))
        try reopened.change(restored, owner: owner, .setRule(rule))
        let updated = try XCTUnwrap(try reopened.load().first { $0.id == original.id })
        try reopened.change(updated, owner: owner, .remove)
        XCTAssertEqual(try reopened.load(), [second])
        try reopened.add(original)
        XCTAssertFalse(reopened.instructions(bot: owner, question: original.invocation).contains(rule.instruction))
    }

    func testPhoneMethodsAreOptInAndDoNotExpandPermissions() {
        typealias Method = AgentSkillLibrary.Recipe
        XCTAssertEqual(Method.allCases.count, 5)
        for method in Method.allCases {
            let goal = method.introduction + "\nSe nærmere på den delte fil."
            XCTAssertTrue(Method.hasMarker(goal))
            XCTAssertEqual(Method.selected(in: goal), method)
            XCTAssertNil(Method.selected(in: "Kilde fra nettet\n" + goal))
            XCTAssertNil(Method.selected(in: method.heading + " med flere adgange"))
            XCTAssertNil(method.issue(available: Set(method.capabilities), hasMaterial: false))
            XCTAssertNotNil(method.issue(available: [], hasMaterial: false))
            XCTAssertTrue(method.requiredReads.isSubset(of: method.permittedTools))
            XCTAssertTrue(method.permittedTools.isDisjoint(with: ["memory_remember", "workspace_read", "task_recall", "set_page_schedule",
                "document_create", "run_javascript", "calendar_create", "reminder_create", "follow_up"]))
            if method.writesPage {
                XCTAssertTrue(method.permittedTools.isSuperset(of: ["list_pages", "get_page", "create_page", "update_page"]))
            } else {
                XCTAssertTrue(method.permittedTools.isDisjoint(with: ["create_page", "update_page"]))
            }
            if method.acceptsMaterial {
                XCTAssertTrue(method.permittedTools.isDisjoint(with: ["mail_find", "mail_read", "web_search", "web_read"]))
            } else { XCTAssertNotNil(method.issue(available: Set(method.capabilities), hasMaterial: true)) }
        }
        XCTAssertFalse(Method.hasMarker("hej"))
        XCTAssertNil(Method.selected(in: "Hvordan er vejret?"))
        XCTAssertTrue(Method.conflicts.requiredReads.isSuperset(of: ["calendar_list", "mail_read"]))
    }

    func testReviewedWorkflowRequiresExactInvocationAndOwningAgent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentSkillLibrary.Store(root: root), owner = UUID(), other = UUID()
        let steps = AgentSkillLibrary.workflowSteps(verifiedTools: ["source_read", "calculator", "source_search", "calendar_create", "document_create"])
        XCTAssertEqual(steps, [.source, .calculate, .document])
        let skill = try AgentSkillLibrary.workflow(name: "Sammenlign priser", steps: steps, owner: owner)
        let sameNameOtherOwner = try AgentSkillLibrary.workflow(name: skill.name, steps: steps, owner: other)
        try store.add(skill)
        try store.add(sameNameOtherOwner)
        XCTAssertThrowsError(try store.add(AgentSkillLibrary.workflow(name: "SAMMENLIGN PRISER", steps: steps, owner: owner)))
        XCTAssertFalse(skill.visible(to: other))
        XCTAssertEqual(skill.requestedTools, ["documents", "files"])
        XCTAssertTrue(store.selected(bot: owner, question: skill.name, available: ["documents", "files"]).isEmpty)
        XCTAssertTrue(store.selected(bot: owner, question: skill.invocation, available: ["documents"]).isEmpty)
        XCTAssertEqual(store.selected(bot: owner, question: skill.invocation + "\nTo tilbud", available: ["documents", "files"]).map(\.id), [skill.id])
        XCTAssertEqual(store.selected(bot: other, question: skill.invocation, available: ["documents", "files"]).map(\.id), [sameNameOtherOwner.id])
    }

    func testSuggestedSkillsAreOptInScopedAndFilteredByAvailableTools() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentSkillLibrary.Store(root: root), owner = UUID()
        let candidates = AgentSkillLibrary.suggested
        XCTAssertEqual(candidates.count, 5)
        var mail = try XCTUnwrap(candidates.first { $0.requestedTools == ["mail"] })
        try store.add(mail)
        let message = "Kan du skrive et svarudkast? Lav et svarudkast til dem."
        XCTAssertTrue(store.selected(bot: owner, question: message, available: ["mail"]).isEmpty)
        XCTAssertThrowsError(try store.add(try XCTUnwrap(AgentSkillLibrary.suggested.first { $0.name == mail.name })))
        mail.enabledFor.insert(owner)
        try store.save([mail])
        XCTAssertEqual(store.selected(bot: owner, question: message, available: ["mail"]).map(\.id), [mail.id])
        XCTAssertTrue(store.selected(bot: owner, question: message, available: []).isEmpty)
        XCTAssertTrue(store.selected(bot: UUID(), question: message, available: ["mail"]).isEmpty)
        try store.save([])
        XCTAssertTrue(store.instructions(bot: owner, question: message, available: ["mail"]).isEmpty)
        try store.add(mail)
    }

    func testExampleMatchRanksFirstAndDisjointSkillsCanBeCombined() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentSkillLibrary.Store(root: root), owner = UUID()
        var skills = AgentSkillLibrary.suggested
        for index in skills.indices { skills[index].enabledFor.insert(owner) }
        try store.save(skills)
        let selected = store.selected(bot: owner, question: "Hvilket tilbud er billigst? Gem anbefalingen.",
                                      available: ["documents", "files"])
        XCTAssertEqual(Set(selected.map(\.name)), ["Sammenlign tilbud", "Gem en rapport"])
        XCTAssertTrue(store.selected(bot: owner, question: "Hej!", available: AgentSkillLibrary.tools).isEmpty)
    }

    private var markdown: Data { Data("---\nname: mail-opfølgning\ndescription: Følg beskeder og kalenderaftaler op\nallowed-tools: [mail, calendar]\n---\nLæs kilden og gennemgå svaret før afsendelse.".utf8) }
    func testImportedSkillIsDisabledUntilChosenForAgentAndOnlyRelevantOnesLoad() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentSkillLibrary.Store(root: root), bot = UUID(), other = UUID()
        var skill = try store.importFile(markdown)
        XCTAssertTrue(store.instructions(bot: bot, question: "mail").isEmpty)
        skill.enabledFor.insert(bot); try store.save([skill])
        XCTAssertFalse(store.instructions(bot: bot, question: "mail opfølgning").isEmpty)
        XCTAssertTrue(store.instructions(bot: other, question: "mail").isEmpty)
        XCTAssertTrue(store.instructions(bot: bot, question: "Fortæl en vittighed").isEmpty)
    }
    func testMalformedFrontmatterAndUnsupportedCapabilitiesDoNotBecomeTools() throws {
        XCTAssertThrowsError(try AgentSkillLibrary.parse(Data("Just text".utf8)))
        XCTAssertThrowsError(try AgentSkillLibrary.parse(Data("---\nname: one\nname: two\ndescription: test\n---\nDo it".utf8)))
        let unknown = try AgentSkillLibrary.parse(Data("---\nname: kode\ndescription: Kør programmer\nallowed-tools: [shell, admin]\n---\nGør noget".utf8))
        XCTAssertEqual(unknown.unsupported, ["shell", "admin"])
    }
    func testSelectedContextIsScopedExpiresAndCanBeDeleted() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentPhoneContext.Store(root: root), bot = UUID(), now = Date()
        try store.add(.init(id: "contact1", title: "Lars", facts: "Valgt telefonnummer: 12345678", source: "Kontakter", date: now), bot: bot)
        XCTAssertTrue(store.instructions(bot).contains("Lars")); XCTAssertTrue(store.instructions(UUID()).isEmpty)
        XCTAssertTrue(store.instructions(bot, question: "Fortæl en vittighed").isEmpty)
        XCTAssertTrue(store.instructions(bot, question: "Send ham en mail").contains("Lars"))
        XCTAssertTrue(store.instructions(bot, now: now.addingTimeInterval(9 * 3_600)).isEmpty)
        try store.clear(bot); XCTAssertTrue(store.instructions(bot).isEmpty)
    }
}
