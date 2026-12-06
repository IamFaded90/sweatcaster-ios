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
        XCTAssertNotNil(GrokBotTemplateView.officialURL("https://x.ai/bot/example"))
        XCTAssertNotNil(GrokBotTemplateView.officialURL("https://grok.com/example"))
        XCTAssertNil(GrokBotTemplateView.officialURL("http://grok.com/example"))
        XCTAssertNil(GrokBotTemplateView.officialURL("https://x.ai.other.example/bot"))
        XCTAssertNil(GrokBotTemplateView.officialURL("https://name:password@x.ai/bot"))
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
        XCTAssertEqual(restored.offset(zoom: 1, frame: frame), .zero)
        for invalid in ["", "nan,0.5", "-1,2", "0.5,0.5,0.5", "0.5,"] {
            XCTAssertNil(VillageCamera.Focus(rawValue: invalid))
        }
    }

    func testVillageMapPanStopsAtPaintedEdgesAndMovesImmediatelyAfterResizing() {
        let frame = CGSize(width: 320, height: 420)
        let artwork = VillageMapLayout.imageRect(in: frame)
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
        XCTAssertEqual(landscape.width, 0)
        XCTAssertEqual(VillageCamera.Focus(offset: edge, zoom: 1, frame: frame), .center)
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
