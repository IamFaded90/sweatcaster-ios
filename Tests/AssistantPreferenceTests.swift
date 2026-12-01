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
        XCTAssertEqual(AgentChatPreferences.command("Svar mere direkte"), .remember("Svar mere direkte", shared: false))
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
