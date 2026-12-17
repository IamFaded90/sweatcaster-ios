import XCTest
#if !SWIFT_PACKAGE
@testable import SweatCaster
#endif

final class AgentSkillLibraryTests: XCTestCase {
    func testStyleChoicesAreOptionalScopedReversibleAndRespectOneTurnOverrides() throws {
        typealias Preferences = AgentChatPreferences
        typealias Choice = Preferences.StyleChoice
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = UUID(), other = UUID()
        func snapshot() -> [String] { Preferences.values(for: owner, defaults: defaults) }
        Preferences.remember("Svar på engelsk", defaults: defaults)
        XCTAssertTrue(snapshot().isEmpty)
        XCTAssertFalse(Choice.language.set("Send mail", owner: owner, snapshot: [], defaults: defaults))
        XCTAssertTrue(Choice.language.set("Svar på dansk", owner: owner, snapshot: [], defaults: defaults))
        XCTAssertFalse(Choice.length.set("Svar kort", owner: owner, snapshot: [], defaults: defaults))
        XCTAssertTrue(Choice.length.set("Svar kort", owner: owner, snapshot: snapshot(), defaults: defaults))
        XCTAssertTrue(Choice.format.set("Svar i punktform", owner: owner, snapshot: snapshot(), defaults: defaults))
        let turn = Preferences.instructions(for: owner, question: "Svar udførligt kun denne gang", defaults: defaults)
        XCTAssertTrue(turn.contains("Svar på dansk"))
        XCTAssertTrue(turn.contains("Svar i punktform"))
        XCTAssertFalse(turn.contains("Svar kort"))
        XCTAssertEqual(Choice.length.selected(in: snapshot()), "Svar kort")
        XCTAssertTrue(Preferences.values(for: other, defaults: defaults).isEmpty)
        XCTAssertTrue(Choice.language.set(nil, owner: owner, snapshot: snapshot(), defaults: defaults))
        XCTAssertNil(Choice.language.selected(in: snapshot()))
        XCTAssertEqual(Preferences.values(for: nil, defaults: defaults), ["Svar på engelsk"])
        XCTAssertEqual(snapshot().count, 2)
    }

    func testSemanticDraftHintRequiresMarginAndRechecksPermissionsWithoutAutomaticUse() throws {
        typealias Library = AgentSkillLibrary
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Library.Store(root: root), owner = UUID()
        let skill = try Library.workflow(name: "Leveringspris", steps: [.source], owner: owner,
                                         rule: .init(condition: .shipping, unclear: .flag))
        try store.add(skill)
        try store.change(skill, owner: owner, .automaticCheck(true))
        let draft = "Hvad ender jeg med at betale inklusive forsendelse?"
        let scores: [String: Float] = ["shipping": 0.91, "evidence": 0.63, "disagreement": 0.70, "duplicate": 0.55]
        let match = try XCTUnwrap(Library.WorkflowHint.Similarity(draft: draft, scores: scores))
        var tied = scores
        tied["duplicate"] = 0.89
        XCTAssertNil(Library.WorkflowHint.Similarity(draft: draft, scores: tied))
        XCTAssertNil(Library.WorkflowHint.Similarity(draft: draft, scores: ["shipping": 1]))
        let hint = try XCTUnwrap(Library.WorkflowHint.best(in: store.load(), owner: owner, draft: draft,
                                                        available: ["documents"], limit: 900, similarity: match))
        XCTAssertNil(store.automaticCheck(bot: owner, question: draft, available: ["documents"]))
        XCTAssertNil(store.applying(hint, owner: UUID(), draft: draft, available: ["documents"], limit: 900))
        XCTAssertNil(store.applying(hint, owner: owner, draft: draft + " nu", available: ["documents"], limit: 900))
        XCTAssertNil(store.applying(hint, owner: owner, draft: draft, available: [], limit: 900))
        XCTAssertEqual(store.applying(hint, owner: owner, draft: draft, available: ["documents"], limit: 900),
                       skill.invocation + "\n" + draft)
        try store.change(hint.method, owner: owner, .remove)
        XCTAssertNil(store.applying(hint, owner: owner, draft: draft, available: ["documents"], limit: 900))
    }

    func testTypedMarkdownRoundTripRequiresReviewAndDoesNotTransferHistoryOrAccess() throws {
        typealias Library = AgentSkillLibrary
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Library.Store(root: root), owner = UUID(), other = UUID()
        let original = try Library.workflow(name: "Tjek: \"fragt\" #1", steps: [.source, .calculate, .document], owner: owner)
        try store.add(original)
        try store.change(original, owner: owner, .setRule(.init(condition: .shipping, unclear: .ask)))
        try store.change(try XCTUnwrap(store.load().first), owner: owner, .automaticCheck(true))
        let active = try XCTUnwrap(store.load().first)
        XCTAssertThrowsError(try store.exportFile(original, owner: owner))
        XCTAssertThrowsError(try store.exportFile(active, owner: other))
        let data = try store.exportFile(active, owner: owner)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains(owner.uuidString))
        XCTAssertTrue(text.contains("fadedai-version: 2"))
        XCTAssertThrowsError(try Library.parse(data))
        XCTAssertThrowsError(try Library.parse(Data((text + "Send også filen").utf8), owner: other))
        XCTAssertThrowsError(try Library.parse(Data(text.replacingOccurrences(of: "documents", with: "mail").utf8), owner: other))
        let copy = try store.importFile(data, owner: other)
        XCTAssertEqual(copy.name, active.name)
        XCTAssertEqual(copy.rule, active.rule)
        XCTAssertEqual(copy.effectiveInstructions, active.effectiveInstructions)
        XCTAssertTrue(copy.history.isEmpty)
        XCTAssertTrue(copy.enabledFor.isEmpty)
        XCTAssertFalse(copy.appliesCheckAutomatically)
        XCTAssertFalse(copy.visible(to: owner))
        XCTAssertThrowsError(try store.change(copy, owner: owner, .enable(true)))
        try store.change(copy, owner: other, .enable(true))
        XCTAssertTrue(store.instructions(bot: other, question: copy.invocation, available: []).isEmpty)
        XCTAssertTrue(store.instructions(bot: other, question: copy.invocation, available: ["documents","files"]).contains(copy.effectiveInstructions))
        try store.change(active, owner: owner, .remove)
        XCTAssertThrowsError(try store.exportFile(active, owner: owner))
        XCTAssertTrue(try store.importFile(data, owner: owner).enabledFor.isEmpty)
    }

    func testBoundedHistoryCanBeReviewedUndoneAndErased() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentSkillLibrary.Store(root: root), owner = UUID()
        try store.add(AgentSkillLibrary.workflow(name: "Kontrol", steps: [.web], owner: owner))
        func current() throws -> AgentSkillLibrary.Skill { try XCTUnwrap(store.load().first) }
        for i in 0..<10 {
            try store.change(current(), owner: owner, .setRule(.init(condition: .evidence, unclear: i % 2 == 0 ? .flag : .ask)))
        }
        let edited = try current()
        XCTAssertEqual(edited.history.compactMap(\.version), Array((3...10).reversed()))
        XCTAssertThrowsError(try store.change(edited, owner: UUID(), .clearHistory))
        try store.change(edited, owner: owner, .undoRule)
        XCTAssertEqual(try current().history.first?.version, 9)
        XCTAssertEqual(try current().rule?.unclear, .flag)
        try store.change(current(), owner: owner, .clearHistory)
        XCTAssertTrue(try current().history.isEmpty)
        XCTAssertEqual(try current().rule?.unclear, .flag)
        XCTAssertEqual(try current().revision, 12)
    }

    func testLearningFromLateReadRecoveryNeedsSameCheckedWorkflowAndOwner() throws {
        typealias Trace = AgentSkillLibrary.MethodTrace
        let owner = UUID(), current = ["web_read","calculator"]
        let success = Trace(id: UUID(), owner: owner, checked: true, current: current, attempts: [])
        func lesson(_ bot: UUID, _ read: String, _ steps: [String], _ checked: Bool = true) -> AgentSkillLibrary.MethodSuggestion? {
            let prior = Trace(id: UUID(), owner: bot, checked: checked, current: steps,
                              attempts: Array(repeating: ("tool_help", true), count: 103) +
                                [("web_read", false), ("receipt_read", true), (read, true)])
            return AgentSkillLibrary.suggestMethod(success, owner: owner, history: [prior, prior])
        }
        XCTAssertEqual(lesson(owner, "web_read", current)?.occurrences, 2)
        XCTAssertEqual(lesson(owner, "web_read", current)?.recovered, .web)
        XCTAssertNil(lesson(owner, "web_search", current)?.recovered)
        XCTAssertNil(lesson(owner, "card_sales", current)?.recovered)
        XCTAssertNil(lesson(owner, "web_read", current, false)?.lesson)
        XCTAssertNil(lesson(owner, "web_read", ["web_read"])?.lesson)
        XCTAssertNil(lesson(UUID(), "web_read", current)?.lesson)
    }

    func testRecoveryAcrossHelpDoesNotCrossWriteOrUnknownStep() throws {
        typealias Trace = AgentSkillLibrary.MethodTrace
        let owner = UUID()
        func check(_ tool: String) -> AgentSkillLibrary.WorkflowStep? {
            let trace = Trace(id: UUID(), owner: owner, checked: true, current: ["source_read","calculator"],
                attempts: [("source_search", false), (tool, true), ("source_read", true)])
            return AgentSkillLibrary.suggestMethod(trace, owner: owner, history: [])?.recovered
        }
        XCTAssertEqual(check("tool_help"), .source)
        XCTAssertEqual(check("calculator"), .source)
        XCTAssertNil(check("document_create"))
        XCTAssertNil(check("unknown"))
    }

    func testCompositeMethodDoesNotLoseLastStepsOrGrantAccess() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentSkillLibrary.Store(root: root), owner = UUID()
        let steps = AgentSkillLibrary.workflowSteps(verifiedTools: ["source_read","mail_read","web_read",
            "calendar_list","workspace_read","reminder_list","calculator","document_create"])
        XCTAssertEqual(steps.count,8)
        let method = try AgentSkillLibrary.workflow(name:"Projektgennemgang",steps:steps,owner:owner,
            rule:.init(condition:.disagreement,unclear:.flag))
        try store.add(method)
        let available = Set(method.requestedTools)
        let included = store.instructions(bot:owner,question:method.invocation,available:available)
        for step in steps { XCTAssertTrue(included.contains(step.instruction)) }
        XCTAssertTrue(store.instructions(bot:owner,question:method.invocation,available:available.subtracting(["mail"])).isEmpty)
        XCTAssertTrue(store.instructions(bot:UUID(),question:method.invocation,available:available).isEmpty)
        XCTAssertTrue(store.instructions(bot:owner,question:"Projektgennemgang",available:available).isEmpty)
    }

    func testCorrectionOffersAreOptionalScopedAndReversible() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let owner = UUID(), other = UUID()
        let offer = try XCTUnwrap(AgentChatPreferences.offer("Kan du gøre den lidt kortere?",for:owner,defaults:defaults))
        XCTAssertTrue(AgentChatPreferences.values(for:owner,defaults:defaults).isEmpty)
        XCTAssertNil(AgentChatPreferences.offer("Gør den kortere og send den",for:owner,defaults:defaults))
        XCTAssertNil(AgentChatPreferences.accept(offer, edited:offer.value, for:other, defaults:defaults))
        let saved = try XCTUnwrap(AgentChatPreferences.accept(offer, edited:offer.value, for:owner,defaults:defaults))
        XCTAssertEqual(AgentChatPreferences.values(for:owner,defaults:defaults), ["Svar kort"])
        XCTAssertTrue(AgentChatPreferences.undo(saved,for:owner,defaults:defaults))
        XCTAssertTrue(AgentChatPreferences.values(for:owner,defaults:defaults).isEmpty)
    }

    func testApprovedCheckUsesOnlyThisOwnersTypedRuleUntilChangedOrDeleted() throws {
        let owner = UUID(), other = UUID()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AgentSkillLibrary.Store(root: root)
        let method = try AgentSkillLibrary.workflow(name: "Privat testnavn", steps: [.workspace,.calculate,.document],
            owner: owner, rule: .init(condition: .shipping, unclear: .ask))
        let query = "Sammenlign priser med fragt i arbejdsrummet"
        let allowed: Set<String> = ["workspace","files"]
        func check(_ bot: UUID) -> String? { store.automaticCheck(bot: bot, question: query, available: allowed) }
        try store.add(method)
        XCTAssertNil(check(owner))
        XCTAssertThrowsError(try store.change(method, owner: other, .automaticCheck(true)))
        try store.change(method, owner: owner, .automaticCheck(true))
        XCTAssertEqual(check(owner), method.rule?.instruction)
        XCTAssertNil(check(other))
        XCTAssertNil(store.automaticCheck(bot: owner, question: query, available: []))
        XCTAssertNil(store.automaticCheck(bot: owner, question: "Hej", available: allowed))
        let variant = "Find slutprisen med fragtomkostningerne i arbejdsrummet"
        XCTAssertEqual(store.automaticCheck(bot: owner, question: variant, available: allowed), method.rule?.instruction)
        XCTAssertNil(store.automaticCheck(bot: other, question: variant, available: allowed))
        for request in ["Opdater kun priser med fragt", "Beregn priser uden fragt", "Sammenlign priser med fragt uden min gemte regel"] {
            XCTAssertNil(store.automaticCheck(bot: owner, question: request + " i arbejdsrummet", available: allowed))
        }
        XCTAssertEqual(check(owner), method.rule?.instruction)
        XCTAssertTrue(store.instructions(bot: owner, question: query, available: allowed).isEmpty)
        let injected = store.instructions(bot: owner, question: query, available: allowed, allowSavedCheck: true)
        XCTAssertFalse(injected.isEmpty)
        XCTAssertFalse(injected.contains(method.name))
        XCTAssertFalse(injected.contains(method.instructions))
        try store.change(try XCTUnwrap(store.load().first), owner: owner, .setRule(nil))
        XCTAssertNil(check(owner))
        try store.change(try XCTUnwrap(store.load().first), owner: owner, .undoRule)
        XCTAssertNil(check(owner))
        try store.change(try XCTUnwrap(store.load().first), owner: owner, .remove)
        try store.add(method)
        XCTAssertNil(check(owner))
    }
    func testWorkspaceMethodPreservesItsReadAndRequiresSeparateAccess() throws {
        let owner = UUID()
        let steps = AgentSkillLibrary.workflowSteps(verifiedTools: ["workspace_list", "workspace_read", "workspace_read", "calculator", "document_create"])
        XCTAssertEqual(steps, [.workspace, .calculate, .document])
        let method = try AgentSkillLibrary.workflow(name: "Tilbud", steps: steps, owner: owner,
            rule: .init(condition: .shipping, unclear: .ask))
        XCTAssertEqual(Set(method.requestedTools), ["workspace", "files"])
        func hint(_ text: String, _ allowed: Set<String>) -> AgentSkillLibrary.WorkflowHint? {
            AgentSkillLibrary.WorkflowHint.best(in: [method], owner: owner, draft: text, available: allowed, limit: 900)
        }
        let query = "Sammenlign priser med fragt i arbejdsrummet"
        XCTAssertNil(hint(query, ["documents", "files"]))
        XCTAssertNil(hint("Sammenlign priser med fragt fra bilaget", ["workspace", "files"]))
        XCTAssertNotNil(hint(query, ["workspace", "files"]))
    }

    func testLessonsUseOnlyCheckedUniqueTasksForOwnerAndKeepRecoveries() throws {
        typealias Trace = AgentSkillLibrary.MethodTrace
        let owner = UUID(), other = UUID()
        let current = ["source_read", "calculator", "document_create"]
        let trace = Trace(id: UUID(), owner: owner, checked: true, current: current,
                          attempts: [("source_read", false), ("source_search", true)] + Array(repeating: ("calculator", true), count: 100))
        let duplicate = Trace(id: UUID(), owner: owner, checked: true, current: current, attempts: [])
        let foreign = Trace(id: UUID(), owner: other, checked: true, current: current, attempts: [])
        let blocked = Trace(id: UUID(), owner: owner, checked: false, current: current, attempts: [])
        let lesson = try XCTUnwrap(AgentSkillLibrary.suggestMethod(trace, owner: owner, history: [trace, duplicate, duplicate, foreign, blocked]))
        XCTAssertEqual(lesson.occurrences, 2)
        XCTAssertEqual(lesson.recovered, .source)
        XCTAssertEqual(lesson.steps, [.source, .calculate, .document])
        XCTAssertNil(AgentSkillLibrary.suggestMethod(foreign, owner: owner, history: []))
        XCTAssertNil(AgentSkillLibrary.suggestMethod(blocked, owner: owner, history: []))
        let write = Trace(id: UUID(), owner: owner, checked: true, current: current, attempts: [("document_create", false), ("document_create", true)])
        XCTAssertNil(AgentSkillLibrary.suggestMethod(write, owner: owner, history: [])?.lesson)
        XCTAssertNotNil(AgentSkillLibrary.suggestMethod(write, owner: owner, history: [duplicate])?.lesson)
    }

    func testReviewedRevisionIsTypedAndCannotGrantToolsOrSaveAFreeFormPrompt() throws {
        typealias Revision = AgentSkillLibrary.RuleRevision
        let current = AgentSkillLibrary.WorkflowRule(condition: .evidence, unclear: .flag)
        let prompt = try Revision.prompt(current: current, lesson: "Spørg kun ved tvivl")
        XCTAssertTrue(prompt.contains("evidence"))
        let proposal = try Revision.decode(#"{"condition":"evidence","unclear":"ask"}"#)
        XCTAssertEqual(proposal.condition, current.condition)
        XCTAssertEqual(proposal.unclear, .ask)
        XCTAssertThrowsError(try Revision.decode(#"{"condition":"shipping","unclear":"ask","tool":"send"}"#))
        XCTAssertThrowsError(try Revision.decode(#"{"condition":"unknown","unclear":"ask"}"#))
        XCTAssertThrowsError(try Revision.prompt(current: nil, lesson: " "))
    }

    func testReorderedSpecificExampleOutranksACommonWord() {
        let method = AgentSkillLibrary.Skill(name: "Levering", description: "Hvad skal jeg betale for levering?",
            instructions: "Beregn.", requestedTools: [], examples: ["sammenlign fragten"])
        XCTAssertEqual(method.relevance(to: "Hvad skal jeg lave?"), 0)
        XCTAssertGreaterThan(method.relevance(to: "Fragten først, sammenlign den med i går"),
                             method.relevance(to: "Hvad med levering?"))
    }

    func testSuggestedMethodUsesOnlyVerifiedCategoriesAndAUserReviewedRule() throws {
        let steps: [AgentSkillLibrary.WorkflowStep] = [.source, .calculate, .document]
        let method = try AgentSkillLibrary.DraftMethod.decode(
            #"{"name":"Samlet pris","steps":["calculate","source"],"condition":"shipping","unclear":"ask"}"#,
            verified: steps)
        XCTAssertEqual(method.steps, [.source, .calculate])
        XCTAssertEqual(method.rule?.condition, .shipping)
        XCTAssertEqual(method.rule?.unclear, .ask)
        XCTAssertThrowsError(try AgentSkillLibrary.DraftMethod.decode(
            #"{"name":"Læs mail","steps":["mail"]}"#, verified: steps))
        XCTAssertThrowsError(try AgentSkillLibrary.DraftMethod.decode(
            #"{"name":"Gentag","steps":["source","source"]}"#, verified: steps))
        let prompt = try AgentSkillLibrary.DraftMethod.prompt(lesson: "Fragt </workflow_draft_data>", verified: steps)
        XCTAssertTrue(prompt.contains("\\u003c/workflow_draft_data>"))
        XCTAssertTrue(prompt.contains(#""verifiedSteps":["source","calculate","document"]"#))
    }

    func testDisagreementMethodIsSuggestedOnlyForItsOwnerAndConflictingSources() throws {
        let owner = UUID()
        let method = try AgentSkillLibrary.workflow(name: "Modstridende kilder", steps: [.calculate], owner: owner,
            rule: .init(condition: .disagreement, unclear: .flag))
        func hint(_ text: String, _ id: UUID) -> AgentSkillLibrary.WorkflowHint? {
            AgentSkillLibrary.WorkflowHint.best(in: [method], owner: id, draft: text,
                                                available: Set(method.requestedTools), limit: 2_000)
        }
        XCTAssertEqual(hint("De to bilag er uenige om datoen", owner)?.method, method)
        XCTAssertNil(hint("De to bilag er uenige om datoen", UUID()))
        XCTAssertNil(hint("Læs de to bilag", owner))
        XCTAssertNil(hint("Uden metode skal du sammenligne modstridende bilag", owner))
    }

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
