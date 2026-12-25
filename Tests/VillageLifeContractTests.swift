import XCTest
import PhoneAgentCore
@testable import SweatCaster

final class VillageLifeContractTests: XCTestCase {
    @MainActor
    func testMemorialSurvivesReloadAndUndoPreservesAge() throws {
        let suite = "village.history.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let born = Date(timeIntervalSince1970: 1_000_000)
        let bot = VillageBot(name: "Milo", specialty: "Research")
        let history = VillageHistory(defaults: defaults)
        history.created(bot, at: born)
        XCTAssertTrue(history.isYoung(bot.id, now: born.addingTimeInterval(6 * 86_400)))
        XCTAssertEqual(history.ageLabel(for: bot.id, now: born.addingTimeInterval(7 * 86_400)), "Voksen · 7 dage")
        history.retired(bot, at: born.addingTimeInterval(8 * 86_400))
        let reopened = VillageHistory(defaults: defaults)
        XCTAssertEqual(reopened.memorials.first?.name, "Milo")
        XCTAssertEqual(reopened.memorials.first?.role, "Research")
        reopened.restored(bot.id)
        XCTAssertTrue(VillageHistory(defaults: defaults).memorials.isEmpty)
        XCTAssertEqual(reopened.ageLabel(for: bot.id, now: born.addingTimeInterval(8 * 86_400)), "Voksen · 8 dage")
    }

    @MainActor
    func testGrokTemplatesOnlyOpenOfficialHTTPSLinks() {
        let legacy = "https://x.ai/bot/0123456789abcdef"
        let market = "https://grok.com/marketplace/bots/example"
        XCTAssertEqual(GrokBotTemplateView.officialURL(legacy)?.absoluteString, legacy)
        XCTAssertEqual(GrokBotTemplateView.officialURL(market)?.absoluteString, market)
        XCTAssertNil(GrokBotTemplateView.officialURL("https://x.ai/bot/example"))
        XCTAssertNil(GrokBotTemplateView.officialURL("https://grok.com/example"))
        XCTAssertNil(GrokBotTemplateView.officialURL("http://grok.com/marketplace/bots/example"))
        XCTAssertNil(GrokBotTemplateView.officialURL("https://x.ai.other.example/bot/0123456789abcdef"))
        XCTAssertNil(GrokBotTemplateView.officialURL("https://name:password@x.ai/bot/0123456789abcdef"))
    }

    @MainActor
    func testChristelReadsUserTextAsText() {
        let ssml = ChristelSpeech.markup("5 < 6 & 7 > 3")
        XCTAssertTrue(ssml.contains("5 &lt; 6 &amp; 7 &gt; 3"))
        XCTAssertTrue(ssml.contains("da-DK-ChristelNeural"))
        XCTAssertFalse(ChristelConfiguration(region: "westeurope.example", key: "test").valid)
    }

    func testVillageZoneMappingAndNeedClamp() {
        XCTAssertEqual(VillageZoneID.fromHubRoom("video-studio"), .video)
        XCTAssertEqual(VillageZoneID.fromHubRoom("research"), .research)
        var needs = VillageNeeds(energy: 1.4, social: -0.2, fulfillment: 0.5, mood: 2)
        needs.clamp()
        XCTAssertEqual(needs.energy, 1)
        XCTAssertEqual(needs.social, 0)
        // Del B: mood = clamp(0.4e + 0.3s + 0.3f) = 0.4 + 0 + 0.15
        XCTAssertEqual(needs.mood, 0.55, accuracy: 0.0001)
    }

    @MainActor
    func testVillageLifePrefersSleepWhenEnergyIsLow() {
        let life = VillageLifeSimulator()
        var bot = life.bots[0]
        bot.needs.energy = 0.1
        XCTAssertEqual(life.chooseZone(for: bot, night: false, others: life.bots), .sleep)
        bot.needs.energy = 0.9
        bot.needs.social = 0.1
        XCTAssertEqual(life.chooseZone(for: bot, night: false, others: life.bots), .cafe)
    }

    @MainActor
    func testChangingPortraitKeepsVillageFigure() throws {
        let life = VillageLifeSimulator()
        var profile = VillageBot(name: "Nova")
        life.mergeLocalProfiles([profile], keepDemoFounders: false)
        let before = try XCTUnwrap(life.bots.first)
        profile.sprite = Data([1, 2, 3])
        life.mergeLocalProfiles([profile], keepDemoFounders: false)
        let after = try XCTUnwrap(life.bots.first)
        XCTAssertEqual(after.id, before.id)
        XCTAssertEqual(after.spriteID, before.spriteID)
        XCTAssertNil(after.customSprite)
    }

    @MainActor
    func testMergeLocalProfilesKeepsAdamAndEva() {
        let life = VillageLifeSimulator()
        var profile = VillageBot()
        profile.name = "Nova"
        profile.color = "Lilla"
        profile.personality = "Nysgerrig"
        life.mergeLocalProfiles([profile])
        XCTAssertTrue(life.bots.contains { $0.id == "adam" && $0.displayName == "Adam" })
        XCTAssertTrue(life.bots.contains { $0.id == "eva" && $0.displayName == "Eva" })
        XCTAssertTrue(life.bots.contains { $0.displayName == "Nova" })
    }

    @MainActor
    func testStoredRosterKeepsAllTenUUIDsAndAllowsDuplicateNames() {
        let life = VillageLifeSimulator()
        let profiles = (0..<10).map { _ in VillageBot(name: "Adam") }
        life.mergeLocalProfiles(profiles, keepDemoFounders: false)
        XCTAssertEqual(life.bots.map(\.id), profiles.map { $0.id.uuidString })

        var renamed = Array(profiles.dropFirst())
        renamed[0].name = "Eva"
        life.mergeLocalProfiles(renamed, keepDemoFounders: false)
        XCTAssertEqual(life.bots.map(\.id), renamed.map { $0.id.uuidString })
        XCTAssertEqual(life.bots.first?.displayName, "Eva")

        life.mergeLocalProfiles([], keepDemoFounders: false)
        XCTAssertTrue(life.bots.isEmpty)
    }

    @MainActor
    func testDelBSeedAdamEvaZonesAndNeeds() throws {
        let life = VillageLifeSimulator()
        let adam = try XCTUnwrap(life.bots.first { $0.id == "adam" })
        let eva = try XCTUnwrap(life.bots.first { $0.id == "eva" })
        XCTAssertEqual(adam.zoneID, .research)
        XCTAssertEqual(eva.zoneID, .video)
        XCTAssertEqual(adam.needs.energy, 0.80, accuracy: 0.001)
        XCTAssertEqual(adam.needs.social, 0.52, accuracy: 0.001)
        XCTAssertEqual(adam.needs.fulfillment, 0.48, accuracy: 0.001)
        XCTAssertEqual(eva.needs.energy, 0.76, accuracy: 0.001)
        XCTAssertEqual(eva.needs.social, 0.38, accuracy: 0.001)
        XCTAssertEqual(eva.needs.fulfillment, 0.55, accuracy: 0.001)
    }

    @MainActor
    func testDelBPCJobBeatsSleepCrisis() throws {
        let life = VillageLifeSimulator()
        var bot = try XCTUnwrap(life.bots.first { $0.id == "eva" })
        bot.needs.energy = 0.20
        bot.pcJobRunning = true
        bot.archetype = .creative
        XCTAssertEqual(life.chooseZone(for: bot, night: false, others: life.bots), .video)
    }

    @MainActor
    func testRestedBotStaysAwakeInSleepNookAtNight() throws {
        let start = Date()
        let life = VillageLifeSimulator(now: start)
        var bot = try XCTUnwrap(life.bots.first)
        bot.zoneID = .sleep
        bot.needs.energy = 0.90
        bot.needs.social = 0.10
        life.replaceBotForTesting(bot)

        life.tick(now: start, hour: 23, reduceMotion: false)

        let rested = try XCTUnwrap(life.bots.first)
        XCTAssertEqual(rested.zoneID, .sleep)
        XCTAssertEqual(rested.activity, .rest)
        XCTAssertNil(rested.sleepSessionStarted)
    }

    @MainActor
    func testDelBQueuedJobKeepsSleepPriority() throws {
        let life = VillageLifeSimulator()
        var bot = try XCTUnwrap(life.bots.first { $0.id == "adam" })
        bot.needs.energy = 0.20
        bot.needs.social = 0.15
        bot.pcJobQueued = true
        XCTAssertEqual(life.chooseZone(for: bot, night: false, others: life.bots), .sleep)
    }

    @MainActor
    func testDelBPauseStopsTickProgress() {
        let life = VillageLifeSimulator()
        life.setPaused(true)
        let before = life.bots.map(\.zoneID)
        life.tick(now: Date().addingTimeInterval(10), reduceMotion: false)
        XCTAssertEqual(life.bots.map(\.zoneID), before)
    }

    @MainActor
    func testDelBPauseShiftsWalkTimers() throws {
        let life = VillageLifeSimulator()
        let t0 = Date()
        var bot = life.bots[0]
        bot.arrivedAt = t0.addingTimeInterval(-60)
        bot.needs.social = 0.1
        life.replaceBotForTesting(bot)
        life.tick(now: t0, reduceMotion: false)
        let walker = try XCTUnwrap(life.bots.first { $0.activity == .walk && $0.destinationZoneID == .cafe })
        life.setPaused(true, at: t0.addingTimeInterval(1))
        life.setPaused(false, at: t0.addingTimeInterval(30))
        life.tick(now: t0.addingTimeInterval(31), reduceMotion: false)
        // After a 29s pause shift, the walk should not have finished from wall-clock alone.
        let again = try XCTUnwrap(life.bots.first(where: { $0.id == walker.id }))
        XCTAssertEqual(again.activity, .walk)
        XCTAssertLessThan(again.pathProgress, 1)
    }

    @MainActor
    func testBackgroundAndManualPauseKeepCafeDeadlineOnActiveTime() throws {
        let start = Date()
        let life = VillageLifeSimulator(now: start)
        for var bot in life.bots {
            bot.zoneID = .cafe
            bot.arrivedAt = start.addingTimeInterval(-30)
            life.replaceBotForTesting(bot)
        }
        life.tick(now: start, hour: 9, reduceMotion: false)
        XCTAssertEqual(life.bots.map(\.activity), [.talk, .talk])
        let initialSocial = try XCTUnwrap(life.bots.first?.needs.social)

        life.setActive(false, at: start.addingTimeInterval(1))
        life.setPaused(true, at: start.addingTimeInterval(10))
        life.setActive(true, at: start.addingTimeInterval(30))
        life.tick(now: start.addingTimeInterval(35), hour: 9, reduceMotion: false)
        XCTAssertEqual(life.bots.map(\.activity), [.talk, .talk])
        life.setPaused(false, at: start.addingTimeInterval(40))
        life.tick(now: start.addingTimeInterval(41), hour: 9, reduceMotion: false)
        XCTAssertEqual(life.bots.map(\.activity), [.talk, .talk])

        life.tick(now: start.addingTimeInterval(55), hour: 9, reduceMotion: false)
        XCTAssertFalse(life.bots.contains { $0.activity == .talk })
        let resultingSocial = try XCTUnwrap(life.bots.first?.needs.social)
        XCTAssertEqual(resultingSocial, initialSocial + 0.03, accuracy: 0.001)
    }

    @MainActor
    func testDelBQuestCompletionFiresAfterRunning() throws {
        let life = VillageLifeSimulator()
        let running = V2Hub.Quest(id: "q1", title: "Video edit", state: .running, updated_at: Date())
        let agent = V2Hub.Agent(
            id: "adam", room_id: "video", name: "Adam", icon: "person",
            status: .working, xp: 1, level: 1, xp_in_level: 1, xp_for_next_level: 10,
            recent_quests: [running]
        )
        life.applyHubAgents([agent], offline: false)
        XCTAssertFalse(life.bots.contains { $0.speechHint == "work_finished" })
        let done = V2Hub.Quest(id: "q1", title: "Video edit", state: .completed, updated_at: Date())
        let ready = V2Hub.Agent(
            id: "adam", room_id: "video", name: "Adam", icon: "person",
            status: .ready, xp: 1, level: 1, xp_in_level: 1, xp_for_next_level: 10,
            recent_quests: [done]
        )
        let before = try XCTUnwrap(life.bots.first { $0.id == "adam" }).needs.fulfillment
        life.applyHubAgents([ready], offline: false)
        let adam = try XCTUnwrap(life.bots.first { $0.id == "adam" })
        XCTAssertEqual(adam.needs.fulfillment, min(1, before + 0.10), accuracy: 0.001)
        XCTAssertEqual(adam.speechHint, "work_finished")
    }

    @MainActor
    func testDelBPCJobUsesQuestZoneNotOnlyArchetype() throws {
        let life = VillageLifeSimulator()
        var bot = try XCTUnwrap(life.bots.first { $0.id == "adam" })
        bot.pcJobRunning = true
        bot.pcJobZone = .video
        bot.archetype = .logic
        XCTAssertEqual(life.chooseZone(for: bot, night: false, others: life.bots), .video)
    }

    @MainActor
    func testDelBThinkingWithoutQueueIsNotQueued() {
        let life = VillageLifeSimulator()
        let agent = V2Hub.Agent(
            id: "eva", room_id: "video", name: "Eva", icon: "person",
            status: .thinking, xp: 1, level: 1, xp_in_level: 1, xp_for_next_level: 10,
            recent_quests: []
        )
        life.applyHubAgents([agent], offline: false)
        let eva = life.bots.first { $0.id == "eva" }
        XCTAssertEqual(eva?.pcLiveLabel, "Tænker")
        XCTAssertEqual(eva?.pcJobQueued, false)
    }

    @MainActor
    func testDelBThinkingWithRunningQuestWalksToJobZone() throws {
        let life = VillageLifeSimulator()
        let running = V2Hub.Quest(id: "q2", title: "Video edit", state: .running, updated_at: Date())
        let agent = V2Hub.Agent(
            id: "adam", room_id: "video", name: "Adam", icon: "person",
            status: .thinking, xp: 1, level: 1, xp_in_level: 1, xp_for_next_level: 10,
            recent_quests: [running]
        )
        life.applyHubAgents([agent], offline: false)
        let adam = try XCTUnwrap(life.bots.first { $0.id == "adam" })
        XCTAssertTrue(adam.pcJobRunning)
        XCTAssertEqual(adam.pcLiveLabel, "Tænker")
        XCTAssertEqual(adam.pcJobZone, .video)
        XCTAssertTrue(adam.destinationZoneID == .video || adam.zoneID == .video || adam.activity == .walk || adam.activity == .work)
    }

    @MainActor
    func testDelBThinkingJobDoesNotAnnounceWorkStartedOnArrival() throws {
        let life = VillageLifeSimulator()
        var adam = try XCTUnwrap(life.bots.first { $0.id == "adam" })
        adam.zoneID = .research
        adam.arrivedAt = Date().addingTimeInterval(-60)
        life.replaceBotForTesting(adam)
        let running = V2Hub.Quest(id: "q-think", title: "Video edit", state: .running, updated_at: Date())
        let agent = V2Hub.Agent(
            id: "adam", room_id: "video", name: "Adam", icon: "person",
            status: .thinking, xp: 1, level: 1, xp_in_level: 1, xp_for_next_level: 10,
            recent_quests: [running]
        )
        life.applyHubAgents([agent], offline: false)
        let walking = try XCTUnwrap(life.bots.first { $0.id == "adam" })
        XCTAssertEqual(walking.pcLiveLabel, "Tænker")
        XCTAssertNotEqual(walking.speechHint, "work_started")
        // Force arrival (reduce-motion path completes the walk immediately).
        let now = Date().addingTimeInterval(5)
        life.tick(now: now, reduceMotion: true)
        let arrived = try XCTUnwrap(life.bots.first { $0.id == "adam" })
        XCTAssertEqual(arrived.activity, .work)
        XCTAssertEqual(arrived.pcLiveLabel, "Tænker")
        XCTAssertNotEqual(arrived.speechHint, "work_started")
        XCTAssertTrue(arrived.workStartedAnnounced)
    }

    @MainActor
    func testDelBPauseDoesNotFutureShiftMidPauseWalk() {
        let life = VillageLifeSimulator()
        let t0 = Date()
        life.setPaused(true, at: t0)
        let running = V2Hub.Quest(id: "q3", title: "Video edit", state: .running, updated_at: t0)
        let agent = V2Hub.Agent(
            id: "adam", room_id: "video", name: "Adam", icon: "person",
            status: .working, xp: 1, level: 1, xp_in_level: 1, xp_for_next_level: 10,
            recent_quests: [running]
        )
        life.applyHubAgents([agent], offline: false)
        life.setPaused(false, at: t0.addingTimeInterval(20))
        life.tick(now: t0.addingTimeInterval(20.5), reduceMotion: false)
        if let adam = life.bots.first(where: { $0.id == "adam" }), adam.activity == .walk {
            XCTAssertGreaterThanOrEqual(adam.pathProgress, 0)
            XCTAssertLessThan(adam.pathProgress, 1)
        }
    }

    @MainActor
    func testDelBOfflineClearsLivePCMarkers() {
        let life = VillageLifeSimulator()
        var bot = life.bots[0]
        bot.pcJobRunning = true
        bot.pcLiveLabel = "Klip"
        life.replaceBotForTesting(bot)
        life.applyHubAgents([], offline: true)
        XCTAssertFalse(life.bots[0].pcJobRunning)
        XCTAssertNil(life.bots[0].pcLiveLabel)
        XCTAssertEqual(life.banner, VillageCopy.speech("offline_rest"))
    }

    @MainActor
    func testDelBPCSwitchWhileOnlineSkipsReconnectSpeech() {
        let life = VillageLifeSimulator()
        var bot = life.bots[0]
        bot.pcJobRunning = true
        bot.pcLiveLabel = "Render"
        bot.pcJobQueued = true
        life.replaceBotForTesting(bot)
        // Online → switch target: quiet marker clear (resetOfflineState).
        life.clearPCJobMarkers(resetOfflineState: true)
        XCTAssertFalse(life.bots[0].pcJobRunning)
        XCTAssertFalse(life.bots[0].pcJobQueued)
        XCTAssertNil(life.bots[0].pcLiveLabel)
        life.applyHubAgents([], offline: false)
        XCTAssertNotEqual(life.banner, VillageCopy.speech("pc_reconnected"))
    }

    @MainActor
    func testDelBReconnectAfterDisconnectEmitsPcReconnected() {
        let life = VillageLifeSimulator()
        life.applyHubAgents([], offline: true)
        XCTAssertEqual(life.banner, VillageCopy.speech("offline_rest"))
        // Coming back online keeps lastWasOffline; clear markers only.
        life.clearPCJobMarkers()
        life.applyHubAgents([], offline: false)
        XCTAssertEqual(life.banner, VillageCopy.speech("pc_reconnected"))
    }

    func testVillageCameraClampAt1xIsCentered() {
        let frame = CGSize(width: 320, height: 420)
        XCTAssertEqual(VillageCamera.clampOffset(CGSize(width: 80, height: -40), zoom: 1, frame: frame), .zero)
    }

    func testVillageCameraClampAt2xCapsEdges() {
        let frame = CGSize(width: 320, height: 420)
        let maxX = (320.0 * 2 - 320) / 2 // 160
        let maxY = (420.0 * 2 - 420) / 2 // 210
        let clamped = VillageCamera.clampOffset(CGSize(width: 999, height: -999), zoom: 2, frame: frame)
        XCTAssertEqual(clamped.width, maxX, accuracy: 0.001)
        XCTAssertEqual(clamped.height, -maxY, accuracy: 0.001)
    }

    func testVillageMapRestoresTheSamePlaceAfterReturningAtAnotherSize() throws {
        let suite = "village.camera.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let frame = CGSize(width: 320, height: 520)
        let pan = CGSize(width: 72, height: -85)
        let focus = VillageCamera.Focus(offset: pan, zoom: 2, frame: frame)
        defaults.set(focus.rawValue, forKey: VillageCamera.Focus.storageKey)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite)?.string(forKey: VillageCamera.Focus.storageKey))
        let restored = try XCTUnwrap(VillageCamera.Focus(rawValue: reopened))
        XCTAssertEqual(restored, focus)
        let offset = restored.offset(zoom: 2, frame: CGSize(width: 240, height: 390))
        XCTAssertEqual(offset.width, pan.width * 0.75, accuracy: 0.001)
        XCTAssertEqual(offset.height, pan.height * 0.75, accuracy: 0.001)
        XCTAssertEqual(restored.offset(zoom: 1, frame: frame).width, 0, accuracy: 0.001)
        for invalid in ["", "nan,0.5", "-1,2", "0.5,0.5,0.5", "0.5,"] {
            XCTAssertNil(VillageCamera.Focus(rawValue: invalid))
        }
    }

    func testVillageMapPanStopsAtPaintedEdgesAndMovesImmediatelyAfterResizing() {
        let frame = CGSize(width: 320, height: 420)
        let artwork = VillageCamera.worldSize(for: frame)
        let corner = VillageCamera.Focus(offset: CGSize(width: 900, height: 900), zoom: 2, frame: frame)
        let edge = corner.offset(zoom: 2, frame: frame)
        XCTAssertEqual(edge.width, artwork.width - frame.width / 2, accuracy: 0.001)
        XCTAssertEqual(edge.height, artwork.height - frame.height / 2, accuracy: 0.001)
        let tall = CGSize(width: 320, height: 660)
        let visible = corner.offset(zoom: 2, frame: tall)
        let nudged = corner.offset(zoom: 2, frame: tall, adding: CGSize(width: 0, height: -5))
        XCTAssertEqual(nudged.height, visible.height - 5, accuracy: 0.001)
        let wide = CGSize(width: 844, height: 390)
        let landscape = corner.offset(zoom: 2, frame: wide, adding: CGSize(width: 200, height: 0))
        XCTAssertEqual(landscape.width, wide.width / 2, accuracy: 0.001)
        let native = VillageCamera.Focus(offset: edge, zoom: 1, frame: frame)
        XCTAssertEqual(native.offset(zoom: 1, frame: frame).height, (artwork.height - frame.height) / 2, accuracy: 0.001)
        XCTAssertEqual(native.offset(zoom: 1, frame: frame).width, 0, accuracy: 0.001)
        XCTAssertEqual(VillageCamera.Focus(offset: edge, zoom: 2, frame: .zero), .center)
        XCTAssertEqual(VillageCamera.clampZoom(.infinity), 1)
    }

    @MainActor
    func testDelBReduceMotionArrivesInstantly() {
        let life = VillageLifeSimulator()
        var bot = life.bots[0]
        bot.arrivedAt = Date().addingTimeInterval(-60)
        bot.needs.social = 0.1
        life.replaceBotForTesting(bot)
        // Force decision by clearing lastDecision via many ticks with reduce motion
        let now = Date()
        for step in 0..<12 {
            life.tick(now: now.addingTimeInterval(Double(step) * 2), reduceMotion: true)
        }
        if let eva = life.bots.first(where: { $0.id == "eva" }), eva.destinationZoneID == nil {
            // Eva starts social 0.38 — may walk or already be at cafe/idle
            XCTAssertTrue([VillageZoneID.cafe, .video, .research, .sleep].contains(eva.zoneID))
        }
        XCTAssertTrue(life.bots.allSatisfy { $0.destinationZoneID == nil || $0.pathProgress == 0 })
    }

    @MainActor
    func testDelBFirstDecisionSendsEvaTowardCafe() {
        let life = VillageLifeSimulator()
        let now = Date()
        // First tick runs a decision immediately (lastDecision starts distantPast).
        life.tick(now: now, reduceMotion: false)
        let eva = life.bots.first { $0.id == "eva" }
        let adam = life.bots.first { $0.id == "adam" }
        XCTAssertNotNil(eva)
        XCTAssertNotNil(adam)
        // Eva social 0.38 → café reservation / walk; Adam may practice in Research Lab.
        let evaMovingToCafe = eva?.destinationZoneID == .cafe
            || eva?.zoneID == .cafe
            || eva?.cafePartnerID != nil
            || eva?.activity == .walk
        XCTAssertTrue(evaMovingToCafe, "Eva should head toward café on first decision")
        XCTAssertEqual(adam?.zoneID, .research)
        XCTAssertNotEqual(adam?.destinationZoneID, .cafe, "Adam should not leave for café before min stay")
    }

    func testDelBSleepKeepsQueuedLabel() {
        let label = VillageCopy.activityLabel(.sleep, zone: .sleep, pcJob: false, queued: true, localWork: false)
        XCTAssertTrue(label.contains("Venter"))
    }


}


extension VillageLifeContractTests {
    @MainActor func testAllStoredProfilesSurviveSameNamesAndMoreThanTenResidents() {
        let profiles = (0..<14).map { _ in VillageBot(id: UUID(), name: "Samme navn") }
        let life = VillageLifeSimulator(isDemoClock: false)
        life.mergeLocalProfiles(profiles, keepDemoFounders: false)
        XCTAssertEqual(Set(life.bots.map(\.id)), Set(profiles.map { $0.id.uuidString }))
        life.mergeLocalProfiles(profiles, keepDemoFounders: false)
        XCTAssertEqual(life.bots.count, 14)
    }
    @MainActor func testPhoneWorkUsesStableOwnerAndDoesNotInventWorkForSecondBot() {
        let a = VillageBot(id: UUID(), name: "Samme navn"), b = VillageBot(id: UUID(), name: "Samme navn")
        let life = VillageLifeSimulator(isDemoClock: false)
        life.mergeLocalProfiles([a,b], keepDemoFounders: false)
        var task = AgentRecord(owner: a.id, goal: "Gem et dokument", model: "local")
        task.state = .queued; life.applyPhoneTasks([task])
        XCTAssertNotEqual(life.bots.first { $0.id == a.id.uuidString }?.activity, .work)
        task.state = .running; life.applyPhoneTasks([task])
        XCTAssertEqual(life.bots.first { $0.id == a.id.uuidString }?.phoneTaskID, task.id)
        XCTAssertEqual(life.bots.first { $0.id == a.id.uuidString }?.activity, .work)
        XCTAssertNil(life.bots.first { $0.id == b.id.uuidString }?.phoneTaskID)
        task.state = .needsHelp; life.applyPhoneTasks([task])
        XCTAssertNotEqual(life.bots.first { $0.id == a.id.uuidString }?.activity, .work)
    }
    @MainActor func testDemoDoesNotInsertItsFoundersIntoSavedProfiles() {
        let profiles = [VillageBot(id: UUID(), name: "Min egen")]
        let life = VillageLifeSimulator(isDemoClock: false)
        life.mergeLocalProfiles(profiles, keepDemoFounders: false)
        life.resetDemo()
        XCTAssertEqual(Set(life.bots.map(\.id)), ["adam", "eva"])
        life.mergeLocalProfiles(profiles, keepDemoFounders: false)
        XCTAssertEqual(life.bots.map(\.id), profiles.map { $0.id.uuidString })
    }
}


final class LivingVillageEngineTests: XCTestCase {
    // All interactions use an explicit clock, independent of the simulator and of wall time.
    private func time(_ day: Int = 0, _ seconds: Int = 0) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 12))!
        return calendar.date(byAdding: .day, value: day, to: start)!.addingTimeInterval(TimeInterval(seconds))
    }

    private func bot(_ id: String, zone: VillageZoneID = .cafe) -> VillageLifeBot {
        VillageLifeBot(id: id, displayName: "Resident \(id)", archetype: .logic, spriteID: "milo",
                       zoneID: zone, activity: .idle, pose: .idle, needs: .balanced,
                       destinationZoneID: nil, pathProgress: 0, speechHint: nil, carrying: nil,
                       lastEventID: nil, customSprite: nil, linkedAgentID: nil, updatedAt: time())
    }

    private func neighbors(_ village: inout LivingVillage, first: LivingVillage.Trait = .caring,
                           second: LivingVillage.Trait = .curious) throws -> (String, String) {
        let a = try XCTUnwrap(village.add(name: "Tilde", trait: first, sprite: "iris", now: time()))
        let b = try XCTUnwrap(village.add(name: "Johan", trait: second, sprite: "milo", now: time()))
        return (a, b)
    }

    private func visits(_ village: inout LivingVillage, _ a: String, _ b: String,
                        day: Int, count: Int) {
        for index in 0..<count {
            village.advance(now: time(day, index * 40), bots: [bot(a), bot(b)])
        }
    }

    private func family(_ village: inout LivingVillage) throws -> (String, String, String) {
        let (a, b) = try neighbors(&village)
        visits(&village, a, b, day: 0, count: 4)
        visits(&village, a, b, day: 1, count: 1)
        visits(&village, a, b, day: 3, count: 1)
        let child = try XCTUnwrap(village.people.values.first(where: { $0.isChild }))
        return (a, b, child.id)
    }

    private func restored(_ village: LivingVillage) throws -> LivingVillage {
        try JSONDecoder().decode(LivingVillage.self, from: JSONEncoder().encode(village))
    }

    func testOnlyAvailableResidentsInTheSameZoneMeet() throws {
        var village = LivingVillage()
        let (a, b) = try neighbors(&village)
        let inactive: [(inout VillageLifeBot) -> Void] = [
            { $0.zoneID = .video },
            { $0.activity = .walk },
            { $0.destinationZoneID = .research },
            { $0.activity = .sleep },
            { $0.pcJobQueued = true },
            { $0.pcJobRunning = true },
            { $0.phoneTaskState = "running" },
            { $0.cafePartnerID = "elsewhere" }
        ]
        for (index, change) in inactive.enumerated() {
            var unavailable = bot(b)
            change(&unavailable)
            village.advance(now: time(0, index * 40), bots: [bot(a), unavailable])
            XCTAssertEqual(village.bond(a, b), 0, "Ineligible fixture \(index)")
        }
        let before = village.stories
        village.advance(now: time(0, 360), bots: [bot(a), bot(a), bot("absent")])
        XCTAssertEqual(village.stories, before)
        village.advance(now: time(0, 400), bots: [bot(b), bot(a)])
        XCTAssertEqual(village.bond(a, b), 15)
        XCTAssertEqual(village.bond(a, b), village.bond(b, a))
        XCTAssertEqual(village.people[a]?.growth, 4)
        XCTAssertEqual(village.people[b]?.growth, 4)
        XCTAssertEqual(village.stories.first?.symbol, village.reaction(for: b, now: time(0, 417)))
        XCTAssertNil(village.reaction(for: a, now: time(0, 418)))
    }

    func testMeetingCooldownSurvivesRestorationAndLimitsOnePeerPerResident() throws {
        var village = LivingVillage()
        let (a, b) = try neighbors(&village)
        let c = try XCTUnwrap(village.add(name: "Rune", trait: .creative, sprite: "atlas", now: time()))
        village.advance(now: time(), bots: [bot(b), bot(c), bot(a)])
        XCTAssertEqual(village.people.values.filter { $0.growth > 0 }.count, 2)
        XCTAssertEqual(village.bond(a, b), 15)
        let snapshot = village
        village = try restored(village)
        village.advance(now: time(), bots: [bot(a), bot(b)])
        village.advance(now: time(0, -40), bots: [bot(a), bot(b)])
        XCTAssertEqual(village, snapshot)
        village.advance(now: time(0, 24), bots: [bot(a), bot(b)])
        XCTAssertEqual(village.bond(a, b), 15)
        village.advance(now: time(0, 32), bots: [bot(a), bot(b)])
        XCTAssertEqual(village.bond(a, b), 30)
        XCTAssertEqual(village.stories.first?.symbol, "person.2.fill")
    }

    func testBullyConflictMediationAndLearnedBehaviour() throws {
        var village = LivingVillage()
        let (a, b) = try neighbors(&village, first: .bully, second: .quiet)
        XCTAssertFalse(village.use(.mediate, on: a, now: time()))
        village.advance(now: time(), bots: [bot(a), bot(b)])
        XCTAssertEqual(village.bond(a, b), -18)
        XCTAssertEqual(village.reaction(for: a, now: time()), "cloud.bolt.fill")
        XCTAssertTrue(village.use(.mediate, on: b, now: time(0, 1)))
        XCTAssertEqual(village.bond(a, b), 7)
        XCTAssertEqual(village.people[a]?.growth, 6)
        XCTAssertFalse(village.use(.mediate, on: b, now: time(0, 2)))
        for index in 1...3 { village.advance(now: time(0, index * 40), bots: [bot(a), bot(b)]) }
        XCTAssertEqual(village.reaction(for: b, now: time(0, 120)), "cloud.bolt.fill")
        let hurt = village.bond(a, b)
        village.advance(now: time(0, 160), bots: [bot(a), bot(b)])
        XCTAssertEqual(village.bond(a, b), hurt + 25)
        XCTAssertEqual(village.people[a]?.trait, .prankster)
        XCTAssertEqual(village.reaction(for: b, now: time(0, 160)), LivingVillage.Power.mediate.symbol)
    }

    func testPowersAndPersonalInterestsAffectChoices() throws {
        var village = LivingVillage()
        let (a, b) = try neighbors(&village, first: .creative, second: .quiet)
        let choices = (0..<6).map { village.preferredZone(for: b, now: time(0, $0 * 75)) }
        XCTAssertGreaterThanOrEqual(choices.filter { $0 == .sleep }.count, 3)
        XCTAssertTrue(choices.contains(.cafe))
        XCTAssertTrue(village.use(.encourage, on: a, now: time()))
        XCTAssertTrue(village.use(.inspire, on: a, now: time()))
        XCTAssertTrue(village.use(.inspire, on: b, now: time()))
        XCTAssertEqual(village.people[a]?.growth, 15)
        XCTAssertEqual(village.preferredZone(for: a, now: time(0, 119)), .research)
        XCTAssertEqual(village.preferredZone(for: b, now: time(0, 119)), .video)
        let normal = (0..<6).map { village.preferredZone(for: b, now: time(0, 450 + $0 * 75)) }
        XCTAssertEqual(normal, choices)
        XCTAssertFalse(village.use(.encourage, on: "missing", now: time()))
        XCTAssertNil(village.preferredZone(for: "missing", now: time()))
    }

    func testNoSameDayPairingAndNoBirthWhileFamiliesDisabled() throws {
        var village = LivingVillage()
        let (a, b) = try neighbors(&village)
        visits(&village, a, b, day: 0, count: 10)
        XCTAssertEqual(village.bond(a, b), 100)
        XCTAssertNil(village.people[a]?.partnerID)
        village.autoFamilies = false
        visits(&village, a, b, day: 1, count: 2)
        XCTAssertNil(village.people[b]?.partnerID)
        village.autoFamilies = true
        visits(&village, a, b, day: 2, count: 1)
        XCTAssertEqual(village.people[a]?.partnerID, b)
        XCTAssertEqual(village.people[b]?.partnerID, a)
        visits(&village, a, b, day: 3, count: 1)
        XCTAssertEqual(village.people.count, 2)
        village.autoFamilies = false
        village = try restored(village)
        visits(&village, a, b, day: 7, count: 3)
        XCTAssertEqual(village.people.count, 2)
        XCTAssertEqual(village.people[b]?.partnerID, a)
    }

    func testInheritanceMaturityAndFamilySize() throws {
        var village = LivingVillage()
        let (a, b, c) = try family(&village)
        let newborn = try XCTUnwrap(village.people[c])
        XCTAssertEqual(newborn.age, 0)
        XCTAssertEqual(newborn.generation, 2)
        XCTAssertEqual(Set(newborn.parents), Set([a, b]))
        XCTAssertTrue(newborn.isLocal)
        XCTAssertTrue([LivingVillage.Trait.caring, .curious].contains(newborn.trait))
        XCTAssertTrue(["milo", "iris"].contains(newborn.sprite))
        visits(&village, a, b, day: 4, count: 2)
        XCTAssertEqual(village.people.count, 3)
        visits(&village, a, b, day: 5, count: 1)
        XCTAssertEqual(village.people.count, 4)
        visits(&village, a, b, day: 8, count: 1)
        XCTAssertEqual(village.people.count, 4)
        XCTAssertEqual(village.people[c]?.age, 15)
        XCTAssertEqual(village.people[c]?.isChild, true)
        village.advance(now: time(9), bots: [])
        XCTAssertEqual(village.people[c]?.age, 18)
        XCTAssertEqual(village.people[c]?.isChild, false)
        XCTAssertGreaterThan(try XCTUnwrap(village.people[c]?.growth), newborn.growth)
        XCTAssertEqual(village.stories.first?.symbol, "birthday.cake.fill")
    }

    func testSiblingsStayRelatedAcrossDeletionAndReload() throws {
        var village = LivingVillage()
        let (a, b, c) = try family(&village)
        visits(&village, a, b, day: 5, count: 1)
        let d = try XCTUnwrap(village.people.values.first { $0.isChild && $0.id != c }?.id)
        village.remove(a)
        village.remove(b)
        village = try restored(village)
        XCTAssertEqual(village.people[c]?.parents, [])
        XCTAssertEqual(village.people[d]?.parents, [])
        XCTAssertFalse(village.stories.contains { $0.ids.contains(a) || $0.ids.contains(b) })
        visits(&village, c, d, day: 11, count: 8)
        visits(&village, c, d, day: 12, count: 6)
        XCTAssertGreaterThanOrEqual(village.bond(c, d), 70)
        XCTAssertNil(village.people[c]?.partnerID)
        XCTAssertNil(village.people[d]?.partnerID)
        XCTAssertEqual(village.people.count, 2)
    }

    func testAdultChildCannotPartnerWithSurvivingParent() throws {
        var village = LivingVillage()
        let (a, b, c) = try family(&village)
        village.remove(b)
        XCTAssertNil(village.people[a]?.partnerID)
        XCTAssertEqual(village.people[c]?.parents, [a])
        visits(&village, a, c, day: 10, count: 8)
        visits(&village, a, c, day: 11, count: 5)
        XCTAssertNil(village.people[a]?.partnerID)
        XCTAssertNil(village.people[c]?.partnerID)
    }

    func testNextGenerationStartsFamilyOnlyWhenGrownWithUnrelatedAdult() throws {
        var village = LivingVillage()
        let (_, _, child) = try family(&village)
        let neighbor = try XCTUnwrap(village.add(name: "Mikkel", trait: .caring, sprite: "atlas", now: time(4)))
        visits(&village, neighbor, child, day: 4, count: 6)
        visits(&village, neighbor, child, day: 8, count: 3)
        XCTAssertNil(village.people[child]?.partnerID)
        XCTAssertNil(village.people[neighbor]?.partnerID)
        visits(&village, neighbor, child, day: 9, count: 1)
        XCTAssertEqual(village.people[child]?.partnerID, neighbor)
        visits(&village, neighbor, child, day: 11, count: 1)
        let grandchild = try XCTUnwrap(village.people.values.first { $0.generation == 3 })
        XCTAssertEqual(Set(grandchild.parents), Set([child, neighbor]))
        XCTAssertTrue(grandchild.isChild)
    }

    func testCatchUpBoundedAndNeverInventsMeetingsOrBirths() throws {
        var village = LivingVillage()
        let (a, b) = try neighbors(&village)
        visits(&village, a, b, day: 0, count: 6)
        visits(&village, a, b, day: 1, count: 1)
        let before = village
        village.advance(now: time(3650), bots: [])
        XCTAssertEqual(village.stories, before.stories)
        XCTAssertEqual(village.people.count, 2)
        XCTAssertEqual(village.bond(a, b), before.bond(a, b))
        let ageBefore = try XCTUnwrap(before.people[a]?.age)
        XCTAssertEqual(village.people[a]?.age, ageBefore + 30)
        village.advance(now: time(3650, 40), bots: [])
        XCTAssertEqual(village.people[a]?.age, ageBefore + 30)
        village.advance(now: time(3650, 80), bots: [bot(a), bot(b)])
        XCTAssertEqual(village.people.count, 3)
        village.advance(now: time(3650, 120), bots: [bot(a), bot(b)])
        XCTAssertEqual(village.people.count, 3)
    }

    func testDeterministicAcrossRosterOrderAndSaving() throws {
        var first = LivingVillage()
        var second = LivingVillage()
        let bots = ["ab", "c", "a", "bc"].map { bot($0) }
        first.sync(bots, now: time())
        second.sync(Array(bots.reversed()), now: time())
        XCTAssertEqual(first, second)
        for day in 0..<12 {
            for step in 0..<8 {
                let date = time(day, step * 40)
                first.advance(now: date, bots: bots)
                second.advance(now: date, bots: Array(bots.reversed()))
            }
            second = try restored(second)
            XCTAssertEqual(first, second)
        }
        XCTAssertEqual(Set(first.stories.map(\.id)).count, first.stories.count)
        XCTAssertFalse(first.stories.isEmpty)
    }

    func testProfileSyncPurgesReferencesWithoutErasingLocalResidents() throws {
        var village = LivingVillage()
        let profileID = "legacy-profile-to-purge"
        var saved = bot(profileID)
        saved.displayName = "DeletedProfileName"
        village.sync([saved, saved], now: time())
        XCTAssertEqual(village.people.count, 1)
        XCTAssertEqual(village.people[profileID]?.isLocal, false)
        XCTAssertEqual(village.people[profileID]?.sprite, saved.spriteID)
        let local = try XCTUnwrap(village.add(name: "Mikkel", trait: .caring, sprite: "atlas", now: time()))
        visits(&village, profileID, local, day: 0, count: 5)
        visits(&village, profileID, local, day: 1, count: 1)
        visits(&village, profileID, local, day: 3, count: 1)
        let child = try XCTUnwrap(village.people.values.first(where: { $0.isChild }))
        village.sync([], now: time(4))
        village = try restored(village)
        XCTAssertEqual(village.people.count, 2)
        XCTAssertNil(village.people[profileID])
        XCTAssertNil(village.people[local]?.partnerID)
        XCTAssertEqual(village.people[child.id]?.parents, [local])
        XCTAssertEqual(village.bond(local, profileID), 0)
        let data = String(decoding: try JSONEncoder().encode(village), as: UTF8.self)
        XCTAssertFalse(data.contains(profileID))
        XCTAssertFalse(data.contains(saved.displayName))
        village.remove(local)
        village.remove(local)
        XCTAssertEqual(village.people[child.id]?.parents, [])
        XCTAssertEqual(village.people.count, 1)
    }

    func testCapacityGrowthStoryLimitAndFreshIdentityAfterRemoval() throws {
        var village = LivingVillage()
        XCTAssertNil(village.add(name: "  \n", trait: .caring, sprite: "adam", now: time()))
        let id = try XCTUnwrap(village.add(name: String(repeating: "ø", count: 55),
                                           trait: .caring, sprite: "adam", now: time()))
        XCTAssertEqual(village.people[id]?.name.count, 40)
        XCTAssertTrue(id.hasPrefix("local-life-"))
        for index in 1..<24 {
            XCTAssertNotNil(village.add(name: "Local \(index)", trait: .quiet, sprite: "iris", now: time()))
        }
        XCTAssertFalse(village.canAdd)
        XCTAssertNil(village.add(name: "Extra", trait: .quiet, sprite: "iris", now: time()))
        for index in 1...65 { village.use(.encourage, on: id, now: time(0, index)) }
        XCTAssertEqual(village.people[id]?.growth, 100)
        XCTAssertEqual(village.stories.count, 48)
        XCTAssertEqual(village.stories.first?.date, time(0, 65))
        XCTAssertEqual(village.stories.last?.date, time(0, 18))
        village.remove(id)
        XCTAssertTrue(village.canAdd)
        XCTAssertNil(village.reaction(for: id, now: time(0, 66)))
        XCTAssertTrue(village.stories.isEmpty)
        let replacement = try XCTUnwrap(village.add(name: "Extra", trait: .quiet, sprite: "iris", now: time(0, 67)))
        XCTAssertNotEqual(id, replacement)
        XCTAssertFalse(village.canAdd)
    }
}


final class LivingVillageIntegrationTests: XCTestCase {
    @MainActor
    func testLifeRoundTripAndDeletion() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let life = VillageLifeSimulator(isDemoClock: false, now: start)
        let bot = VillageBot(name: "Vera", specialty: "Research")
        life.mergeLocalProfiles([bot], keepDemoFounders: false)
        var saved = VillageHouseholds()
        life.loadHouseholds(saved, now: start) { saved = $0; _ = $1 }
        life.useChronicle(VillageChronicle(), births: [:], at: start)
        let id = try XCTUnwrap(life.addResident(name: "Lille Knud", trait: .bully, sprite: "milo", now: start))
        XCTAssertTrue(life.bots.contains { $0.id == id && $0.residentTrait == "bully" && $0.linkedAgentID == nil })
        XCTAssertNotNil(saved.places[id])
        XCTAssertNil(UUID(uuidString: id))
        XCTAssertTrue(life.usePower(.inspire, on: id, now: start))
        XCTAssertEqual(life.living.preferredZone(for: id, now: start), .video)
        life.setFamilies(false)
        life.mergeLocalProfiles([bot], keepDemoFounders: false)
        XCTAssertEqual(life.bots.count, 2)
        XCTAssertTrue(life.community(.invite, at: .cafe, now: start))
        let snapshot = VillageSimulationSnapshot(states: [:], chronicle: life.chronicle, households: saved)
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(VillageSimulationSnapshot.self, from: data)
        let restored = VillageLifeSimulator(isDemoClock: false, now: start)
        restored.mergeLocalProfiles([bot], keepDemoFounders: false)
        restored.loadHouseholds(try XCTUnwrap(decoded.households), now: start) { saved = $0; _ = $1 }
        restored.useChronicle(try XCTUnwrap(decoded.chronicle), births: [:], at: start)
        XCTAssertEqual(restored.living.people[id]?.growth, 5)
        XCTAssertFalse(restored.living.autoFamilies)
        restored.removeResident(bot.id.uuidString)
        XCTAssertEqual(restored.bots.count, 2)
        restored.setPaused(true, at: start)
        restored.removeResident(id)
        XCTAssertNil(saved.places[id])
        XCTAssertNil(saved.residents.people[id])
        XCTAssertFalse(restored.bots.contains { $0.id == id })
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(saved), as: UTF8.self).contains("Lille Knud"))
        XCTAssertNil(restored.chronicle.residents[id])
        XCTAssertNotNil(restored.addResident(name: "Lille Knud", trait: .quiet, sprite: "noah", now: start))
        restored.resetResidents()
        XCTAssertEqual(restored.bots.map(\.id), [bot.id.uuidString])
        XCTAssertTrue(saved.residents.stories.isEmpty)
        XCTAssertTrue(saved.places.isEmpty)
        XCTAssertNotNil(restored.chronicle.residents[bot.id.uuidString])
    }

    @MainActor
    func testMeetingsUseClockPauseAndDemoIsolation() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let life = VillageLifeSimulator(isDemoClock: false, now: start)
        life.mergeLocalProfiles([], keepDemoFounders: false)
        var saved = VillageHouseholds()
        life.loadHouseholds(saved, now: start) { saved = $0; _ = $1 }
        let one = try XCTUnwrap(life.addResident(name: "Bølle", trait: .bully, sprite: "milo", now: start))
        let two = try XCTUnwrap(life.addResident(name: "Nabo", trait: .quiet, sprite: "eva", now: start))
        life.tick(now: start, hour: 10, reduceMotion: false)
        XCTAssertLessThan(life.living.bond(one, two), 0)
        XCTAssertEqual(life.bots.first { $0.id == two }?.residentReaction, "cloud.bolt.fill")
        life.setPaused(true, at: start)
        let frozen = life.living
        life.tick(now: start.addingTimeInterval(80), hour: 10, reduceMotion: false)
        XCTAssertEqual(life.living, frozen)
        XCTAssertFalse(life.usePower(.mediate, on: one))
        life.setPaused(false, at: start.addingTimeInterval(81))
        XCTAssertTrue(life.usePower(.mediate, on: one, now: start.addingTimeInterval(82)))
        XCTAssertGreaterThan(life.living.bond(one, two), 0)
        let result = saved
        life.resetDemo()
        XCTAssertNil(life.addResident(name: "Demo", trait: .quiet, sprite: "adam"))
        XCTAssertTrue(life.living.people.isEmpty)
        XCTAssertEqual(result, saved)
    }

    func testOldSaveWithoutHouseholdsStillLoads() throws {
        let oldData = Data(#"{"states":{},"paused":true}"#.utf8)
        let result = try JSONDecoder().decode(VillageSimulationSnapshot.self, from: oldData)
        XCTAssertEqual(result.paused, true)
        XCTAssertNil(result.households)
    }

    @MainActor
    func testCrowdedMapRespectsRealWorkAndReload() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let life = VillageLifeSimulator(isDemoClock: false, now: start)
        let worker = VillageBot(name: "Vera", specialty: "Research")
        life.mergeLocalProfiles([worker], keepDemoFounders: false)
        var saved = VillageHouseholds()
        life.loadHouseholds(saved, now: start) { saved = $0; _ = $1 }
        life.useChronicle(VillageChronicle(), births: [:], at: start)
        var busy = try XCTUnwrap(life.bots.first)
        busy.pcJobRunning = true
        busy.pcJobZone = .research
        life.replaceBotForTesting(busy)
        let traits = LivingVillage.Trait.allCases
        for n in 1...23 {
            let id = life.addResident(name: "Nabo \(n)", trait: traits[n % traits.count], sprite: "milo", now: start)
            XCTAssertNotNil(id)
        }
        XCTAssertFalse(life.living.canAdd)
        var visited = Set<VillageZoneID>()
        var walks = 0
        for second in 0...360 {
            let now = start.addingTimeInterval(Double(second))
            life.tick(now: now, hour: 10, reduceMotion: false)
            let current = try XCTUnwrap(life.bots.first { $0.id == worker.id.uuidString })
            XCTAssertTrue(current.pcJobRunning)
            XCTAssertEqual(current.zoneID, .research)
            XCTAssertNil(current.cafePartnerID)
            XCTAssertEqual(Set(life.bots.map(\.id)).count, 24)
            for bot in life.bots where bot.isVillageOnly {
                visited.insert(bot.zoneID)
                if bot.destinationZoneID != nil { walks += 1 }
            }
        }
        XCTAssertEqual(visited.count, 4)
        XCTAssertGreaterThan(walks, 0)
        XCTAssertTrue(saved.residents.stories.contains { $0.ids.count > 1 })
        XCTAssertFalse(saved.residents.stories.contains { $0.ids.contains(worker.id.uuidString) })
        XCTAssertEqual(saved.places.count, 23)
        let id = try XCTUnwrap(life.bots.first(where: { $0.isVillageOnly })?.id)
        life.removeResident(id)
        XCTAssertFalse(life.bots.contains { $0.cafePartnerID == id })
        XCTAssertEqual(saved.places.count, 22)
        let data = try JSONEncoder().encode(saved)
        XCTAssertEqual(try JSONDecoder().decode(VillageHouseholds.self, from: data), saved)
    }
}
