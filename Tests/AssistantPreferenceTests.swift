import XCTest
@testable import SweatCaster

final class AssistantPreferenceTests: XCTestCase {
    func testAgentConfigurationSurvivesReopeningAndDoesNotChangeOtherAgents() throws {
        let suite = "agent-settings-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let lumi = UUID(), adam = UUID()
        var settings = AgentBehaviorSettings()
        settings.tone = .warm; settings.length = .detailed; settings.instructions = "Brug eksempler fra mine spil."
        try settings.save(lumi, defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(AgentBehaviorSettings.load(lumi, defaults: reopened), settings)
        XCTAssertEqual(AgentBehaviorSettings.load(adam, defaults: reopened), .init())
        XCTAssertTrue(settings.prompt.contains("grundig"))
        XCTAssertTrue(settings.prompt.contains(settings.instructions))
        XCTAssertFalse(settings.prompt.contains("Hold svar korte"))
    }
    func testDamagedAgentSettingsRecoverWithoutChangingTheStoredData() throws {
        let suite = "agent-settings-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let bot = UUID(); let damaged = Data("incomplete".utf8)
        defaults.set(damaged, forKey: AgentBehaviorSettings.key(bot))
        XCTAssertEqual(AgentBehaviorSettings.load(bot, defaults: defaults), .init())
        XCTAssertEqual(defaults.data(forKey: AgentBehaviorSettings.key(bot)), damaged)
    }
    func testAgentInstructionsAreBoundedBeforePersistence() throws {
        let suite = "agent-settings-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let bot = UUID(); var settings = AgentBehaviorSettings()
        settings.instructions = String(repeating: "ø", count: 2_000)
        try settings.save(bot, defaults: defaults)
        XCTAssertEqual(AgentBehaviorSettings.load(bot, defaults: defaults).instructions.count, 1_200)
    }
    func testLaterLengthCorrectionKeepsTheLanguageFromACompoundWish() {
        let values = AssistantPreferenceSemantics.replacing(["Svar kort og på dansk"], with: "Svar udførligt")
        XCTAssertTrue(values.contains("Svar på dansk")); XCTAssertTrue(values.contains("Svar udførligt"))
        XCTAssertFalse(values.contains("Svar kort"))
    }
    func testOrdinaryFactsAndOtherPreferencesArePreserved() {
        let values = AssistantPreferenceSemantics.replacing(["jeg er vegetar", "Svar uden emojis", "Svar kort"], with: "Svar længere")
        XCTAssertTrue(values.contains("jeg er vegetar")); XCTAssertTrue(values.contains("Svar uden emojis"))
        XCTAssertFalse(values.contains("Svar kort"))
    }
    func testLanguageCorrectionDoesNotDiscardTheOtherHalfOfALegacyWish() throws {
        let suite = "ai-integration-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let bot = UUID()
        AgentChatPreferences.remember("Svar kort og på dansk", for: bot, defaults: defaults)
        AgentChatPreferences.remember("Svar på engelsk", for: bot, defaults: defaults)
        XCTAssertTrue(AgentChatPreferences.values(for: bot, defaults: defaults).contains("Svar kort"))
        XCTAssertFalse(AgentChatPreferences.values(for: bot, defaults: defaults).contains("Svar på dansk"))
    }
    func testOneOffInstructionsAndQuotedExamplesDoNotBecomePermanent() {
        XCTAssertNil(AgentChatPreferences.command("Svar på engelsk kun i dette svar"))
        XCTAssertNil(AgentChatPreferences.command("Forklar hvad ‘svar kortere’ betyder"))
        XCTAssertNil(AgentChatPreferences.command("Gør teksten kortere"))
        XCTAssertNil(AgentChatPreferences.command("Svar mere direkte"))
        XCTAssertNil(AgentChatPreferences.command("Nej, skriv på dansk!"))
        XCTAssertEqual(AgentChatPreferences.command("Svar på engelsk fremover"), .remember("Svar altid på engelsk", shared: false))
        XCTAssertEqual(AgentChatPreferences.command("Husk, at jeg er vegetar."), .remember("jeg er vegetar", shared: false))
    }

    func testSuggestionIsStyleOnlyAndNeverWritesByItself() throws {
        let suite = "style-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = UUID()
        for (request, value) in [("Kan du svare lidt kortere?", "Svar kort"),
                                 ("Svar mere direkte", "Svar direkte"),
                                 ("Nej, skriv på dansk!", "Svar på dansk"),
                                 ("Uden emojis, tak", "Svar uden emojis")] {
            XCTAssertEqual(AgentChatPreferences.offer(request, for: owner, defaults: defaults)?.value, value)
            XCTAssertNil(AgentChatPreferences.command(request))
        }
        for request in ["Hej", "Kun denne gang, svar kort", "Svar kortere kun i dette svar",
                        "Forklar ordet 'svar kortere'", "Til alle agenter: svar kortere",
                        "Svar kortere og send mailen", "Svar kortere\nMobil 12345678",
                        "Svar med min adgangskode", "Ret fragten til 79 kr.",
                        "Gør teksten kortere", "Hvis jeg siger ja, så svar kort", "Svar kort og læs min fil"] {
            XCTAssertNil(AgentChatPreferences.offer(request, for: owner, defaults: defaults), request)
        }
        XCTAssertTrue(AgentChatPreferences.entries(for: owner, defaults: defaults).isEmpty)
    }

    func testEditedOfferIsScopedReversibleAndCannotReplay() throws {
        let suite = "style-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = UUID(), other = UUID()
        AgentChatPreferences.remember("Svar kort og på dansk", for: owner, defaults: defaults)
        AgentChatPreferences.remember("Kald mig Ly", defaults: defaults)
        let before = AgentChatPreferences.values(for: owner, defaults: defaults)
        let offer = try XCTUnwrap(AgentChatPreferences.offer("Skriv uden emojis", for: owner, defaults: defaults))
        XCTAssertNil(AgentChatPreferences.accept(offer, edited: "Svar længere", for: other, defaults: defaults))
        XCTAssertNil(AgentChatPreferences.accept(offer, edited: "Send mail til mig", for: owner, defaults: defaults))
        let change = try XCTUnwrap(AgentChatPreferences.accept(offer, edited: "Svar længere", for: owner, defaults: defaults))
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(AgentChatPreferences.values(for: owner, defaults: reopened), ["Svar på dansk", "Svar udførligt"])
        XCTAssertTrue(AgentChatPreferences.values(for: other, defaults: reopened).isEmpty)
        XCTAssertEqual(AgentChatPreferences.values(for: nil, defaults: reopened), ["Kald mig Ly"])
        XCTAssertFalse(AgentChatPreferences.undo(change, for: other, defaults: reopened))
        XCTAssertTrue(AgentChatPreferences.undo(change, for: owner, defaults: reopened))
        XCTAssertEqual(AgentChatPreferences.values(for: owner, defaults: reopened), before)
        XCTAssertFalse(AgentChatPreferences.undo(change, for: owner, defaults: reopened))
    }

    func testDeletingAnOfferNeverRestoresAnotherValueOrErasesANewerEdit() throws {
        let suite = "style-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = UUID()
        AgentChatPreferences.remember("Svar kort", for: owner, defaults: defaults)
        let offer = try XCTUnwrap(AgentChatPreferences.offer("Svar længere", for: owner, defaults: defaults))
        let change = try XCTUnwrap(AgentChatPreferences.accept(offer, edited: offer.value, for: owner, defaults: defaults))
        XCTAssertTrue(AgentChatPreferences.delete(change, for: owner, defaults: defaults))
        XCTAssertTrue(AgentChatPreferences.values(for: owner, defaults: defaults).isEmpty)
        XCTAssertFalse(AgentChatPreferences.undo(change, for: owner, defaults: defaults))
        XCTAssertNil(AgentChatPreferences.accept(offer, edited: offer.value, for: owner, defaults: defaults))
        let fresh = try XCTUnwrap(AgentChatPreferences.offer("Svar kort", for: owner, defaults: defaults))
        let applied = try XCTUnwrap(AgentChatPreferences.accept(fresh, edited: fresh.value, for: owner, defaults: defaults))
        AgentChatPreferences.remember("Svar uden emojis", for: owner, defaults: defaults)
        XCTAssertFalse(AgentChatPreferences.delete(applied, for: owner, defaults: defaults))
        XCTAssertFalse(AgentChatPreferences.undo(applied, for: owner, defaults: defaults))
        XCTAssertEqual(AgentChatPreferences.values(for: owner, defaults: defaults), ["Svar kort", "Svar uden emojis"])
    }

    func testCurrentLanguageWinsWithoutChangingSavedRuleOrAnotherOwner() throws {
        let suite = "style-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let owner = UUID()
        AgentChatPreferences.remember("Svar på engelsk", for: owner, defaults: defaults)
        XCTAssertEqual(AgentChatPreferences.responseLanguage(for: owner, request: "Svar på dansk", defaults: defaults), "da")
        XCTAssertEqual(AgentChatPreferences.responseLanguage(for: owner, request: "Svar på dansk kun i dette svar", defaults: defaults), "da")
        XCTAssertNil(AgentChatPreferences.offer("Svar på dansk kun i dette svar", for: owner, defaults: defaults))
        XCTAssertTrue(AssistantPreferenceSemantics.sensitive("Min API-nøgle er demo"))
        XCTAssertFalse(AssistantPreferenceSemantics.sensitive("Jeg vil gerne have priser i DKK"))
        XCTAssertEqual(AgentChatPreferences.responseLanguage(for: owner, request: "Hej", defaults: defaults), "en")
        XCTAssertNil(AgentChatPreferences.responseLanguage(for: UUID(), request: "Hej", defaults: defaults))
        XCTAssertFalse(AgentChatPreferences.instructions(for: owner, question: "Svar på dansk", defaults: defaults).contains("engelsk"))
    }
    func testPreferencesSurviveReopeningButKeepAgentScopesSeparate() throws {
        let suite = "ai-integration-" + UUID().uuidString
        let first = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { first.removePersistentDomain(forName: suite) }
        let adam = UUID(), eva = UUID()
        AgentChatPreferences.remember("Svar kort", for: adam, defaults: first)
        AgentChatPreferences.remember("Svar længere", for: adam, defaults: first)
        AgentChatPreferences.remember("Svar uden emojis", for: eva, defaults: first)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(AgentChatPreferences.values(for: adam, defaults: reopened), ["Svar længere"])
        XCTAssertEqual(AgentChatPreferences.values(for: eva, defaults: reopened), ["Svar uden emojis"])
    }
    func testPersonalCorrectionOverridesSharedStyleWithoutChangingOtherAgents() throws {
        let suite = "ai-integration-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let adam = UUID(), eva = UUID()
        AgentChatPreferences.remember("Svar udførligt", defaults: defaults)
        AgentChatPreferences.remember("Svar kort", for: adam, defaults: defaults)
        let instructions = AgentChatPreferences.instructions(for: adam, question: "Hej", defaults: defaults)
        XCTAssertTrue(instructions.contains("Svar kort")); XCTAssertFalse(instructions.contains("Svar udførligt"))
        XCTAssertTrue(AgentChatPreferences.instructions(for: eva, question: "Hej", defaults: defaults).contains("Svar udførligt"))
    }
}
