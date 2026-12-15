import XCTest
import PhoneAgentCore
@testable import SweatCaster

@MainActor final class VillageChronicleTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let a = UUID(uuidString: "C730F636-9168-4B44-86C8-25921EC9DF16")!
    private let b = UUID(uuidString: "C730F636-9168-4B44-86C8-25921EC9DF17")!
    private var profiles: [VillageBot] { [VillageBot(id: a, name: "Alex"), VillageBot(id: b, name: "Alex")] }

    private func savedLife() -> VillageLifeSimulator {
        let life = VillageLifeSimulator(isDemoClock: false, now: now)
        life.mergeLocalProfiles(profiles, keepDemoFounders: false)
        life.useChronicle(VillageChronicle(), births: [a: now], at: now)
        return life
    }

    func testCalendarAgesWhileInactiveButDoesNotPlaySessionsOrInventBirths() throws {
        let life = savedLife()
        let id = a.uuidString, founder = b.uuidString
        XCTAssertEqual(life.chronicle.residents[id]?.stage, .young)
        XCTAssertEqual(life.chronicle.residents[founder]?.stage, .adult)
        XCTAssertTrue(try XCTUnwrap(life.chronicle.residents[founder]).founder)
        life.setActive(false, at: now)
        let future = Calendar.current.date(byAdding: .day, value: 91, to: now)!
        life.tick(now: future, hour: 10, reduceMotion: false)
        XCTAssertEqual(life.chronicle.elapsed, 0)
        XCTAssertTrue(life.chronicle.moments.isEmpty)
        life.setActive(true, at: future)
        XCTAssertEqual(life.chronicle.residents[id]?.stage, .elder, "Age updates on resume even before the first motion tick")
        XCTAssertEqual(life.chronicle.elapsed, 0)
        life.tick(now: future.addingTimeInterval(2), hour: 10, reduceMotion: true)
        XCTAssertEqual(life.chronicle.residents[founder]?.stage, .elder)
        XCTAssertEqual(life.chronicle.moments.count, 2)
        XCTAssertEqual(life.chronicle.elapsed, 2, accuracy: 0.01)
        XCTAssertTrue(life.chronicle.bonds.isEmpty)
        XCTAssertTrue(life.chronicle.progress.isEmpty)
    }

    func testGiftScopeWishBonusPauseAndTransientRoster() throws {
        let life = savedLife()
        let initial = life.bots
        let wish = try XCTUnwrap(life.chronicle.residents[a.uuidString]).wish(initial[0].needs)
        XCTAssertEqual(wish, .picnic)
        XCTAssertFalse(life.grant(.sunlight, to: "adam", at: now))
        XCTAssertTrue(life.grant(wish, to: a.uuidString, at: now))
        XCTAssertEqual(life.bots[0].needs.social, initial[0].needs.social + 0.30, accuracy: 0.001)
        XCTAssertEqual(life.bots[1], initial[1])
        XCTAssertEqual(life.chronicle.steps(.cafe), 2)
        XCTAssertTrue(life.chronicle.feastActive)
        XCTAssertFalse(life.grant(.inspiration, to: a.uuidString, at: now))
        life.setPaused(true, at: now)
        life.tick(now: now.addingTimeInterval(600), hour: 12, reduceMotion: false)
        XCTAssertEqual(life.chronicle.waitForGift(a.uuidString), 45)
        XCTAssertFalse(life.grant(.sunlight, to: b.uuidString, at: now))
        var book = life.chronicle
        book.advance(45)
        XCTAssertFalse(book.feastActive)
        XCTAssertEqual(book.waitForGift(a.uuidString), 0)
        XCTAssertNil(book.residents[a.uuidString]?.activeGift)
        book.met(a.uuidString, b.uuidString, now: now)
        book.reconcile([b.uuidString], births: [:], now: now, demo: false, calendar: .current)
        XCTAssertEqual(book.residents[a.uuidString]?.giftCount, 1)
        XCTAssertEqual(book.closest(to: b.uuidString)?.times, 1)
        book.reconcile([a.uuidString, b.uuidString], births: [a: now], now: now, demo: false, calendar: .current)
        XCTAssertEqual(book.residents[a.uuidString]?.giftCount, 1)
        XCTAssertEqual(book.bonds.count, 1)
    }

    func testFirstCafeCountsOnceThenFriendsMeetAndEldersTeach() throws {
        let life = savedLife()
        let old = Calendar.current.date(byAdding: .day, value: -100, to: now)!
        life.useChronicle(life.chronicle, births: [a: old, b: now], at: now)
        for var bot in life.bots {
            bot.zoneID = .cafe; bot.arrivedAt = now.addingTimeInterval(-90)
            bot.needs.social = 0.39
            life.replaceBotForTesting(bot)
        }
        for i in 0...18 { life.tick(now: now.addingTimeInterval(Double(i)), hour: 10, reduceMotion: false) }
        XCTAssertEqual(life.chronicle.bonds.map(\.times), [1])
        XCTAssertEqual(life.chronicle.steps(.cafe), 1)
        XCTAssertEqual(life.chronicle.residents[b.uuidString]?.craft, 1)
        XCTAssertEqual(life.chronicle.residents[a.uuidString]?.craft, 0)
        var book = life.chronicle
        book.met(b.uuidString, a.uuidString, now: now)
        XCTAssertEqual(book.closest(to: a.uuidString)?.name, "Venner")
        XCTAssertEqual(book.preferredCompanion(for: b.uuidString), a.uuidString)
        for _ in 0..<45 { book.met(a.uuidString, b.uuidString, now: now) }
        XCTAssertEqual(book.bonds.count, 1)
        XCTAssertEqual(book.bonds.first?.name, "Nære venner")
        XCTAssertEqual(book.steps(.cafe), 6)
        XCTAssertEqual(book.moments.count, 40)
    }

    func testVoluntaryJourneysWithoutWorkAndWithReducedMotion() throws {
        for reduced in [true, false] {
            let life = savedLife()
            life.minStaySeconds = 0
            var seen = Set<VillageZoneID>()
            for i in 0...360 {
                life.tick(now: now.addingTimeInterval(Double(i)), hour: 10, reduceMotion: reduced)
                seen.formUnion(life.bots.map(\.zoneID))
                XCTAssertTrue(life.bots.allSatisfy { $0.phoneTaskID == nil && !$0.pcJobRunning && !$0.pcJobQueued })
                if reduced { XCTAssertTrue(life.bots.allSatisfy { $0.destinationZoneID == nil }) }
            }
            XCTAssertGreaterThanOrEqual(seen.count, 3)
            XCTAssertFalse(life.chronicle.moments.isEmpty)
            XCTAssertFalse(life.chronicle.bonds.isEmpty)
        }
    }

    func testRealTaskInterruptsTripAndPreventsSimulatedCredit() throws {
        let life = savedLife()
        for var bot in life.bots {
            bot.needs.social = 0.30
            bot.arrivedAt = now.addingTimeInterval(-50)
            life.replaceBotForTesting(bot)
        }
        life.tick(now: now, hour: 9, reduceMotion: false)
        XCTAssertEqual(life.bots.first?.destinationZoneID, .cafe)
        var task = AgentRecord(owner: a, goal: "Et privat eksempel", model: "test")
        task.state = .running
        life.applyPhoneTasks([task])
        XCTAssertTrue(life.grant(.picnic, to: a.uuidString, at: now))
        for i in 1...60 { life.tick(now: now.addingTimeInterval(Double(i)), hour: 10, reduceMotion: false) }
        XCTAssertEqual(life.bots[0].activity, .work)
        XCTAssertNil(life.bots[0].destinationZoneID)
        XCTAssertEqual(life.bots[0].phoneTaskID, task.id)
        XCTAssertNil(life.bots[1].phoneTaskID)
        XCTAssertEqual(life.chronicle.residents[a.uuidString]?.craft, 0)
        XCTAssertTrue(life.chronicle.bonds.isEmpty)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(life.chronicle), as: UTF8.self).contains("privat eksempel"))
    }

    func testInterruptedVisitWithThirdResidentKeepsTheOriginalPlan() throws {
        let life = savedLife()
        let third = UUID(uuidString: "C730F636-9168-4B44-86C8-25921EC9DF18")!
        life.mergeLocalProfiles(profiles + [VillageBot(id: third, name: "Alex")], keepDemoFounders: false)
        life.minStaySeconds = 0
        for var bot in life.bots {
            bot.needs.social = 0.30
            bot.needs.energy = bot.id == third.uuidString ? 0.30 : 0.85
            life.replaceBotForTesting(bot)
        }
        life.tick(now: now, hour: 9, reduceMotion: false)
        XCTAssertEqual(life.bots.first { $0.id == b.uuidString }?.cafePartnerID, a.uuidString)

        var job = AgentRecord(owner: a, goal: "Opgave", model: "test")
        job.state = .running
        life.applyPhoneTasks([job])
        var available = try XCTUnwrap(life.bots.first { $0.id == third.uuidString })
        available.needs.energy = 0.85
        available.activity = .idle
        available.pose = .idle
        available.destinationZoneID = nil
        life.replaceBotForTesting(available)

        life.tick(now: now.addingTimeInterval(2), hour: 9, reduceMotion: false)
        let waiting = try XCTUnwrap(life.bots.first { $0.id == b.uuidString })
        XCTAssertNil(waiting.cafePartnerID)
        XCTAssertEqual(waiting.destinationZoneID, .sleep)
        XCTAssertTrue(life.planDescription(for: waiting).contains("må cafébesøget vente"))
        XCTAssertTrue(life.chronicle.bonds.isEmpty)
    }

    func testOpeningAwaitsARealMeetingThroughInterruptionAndReopen() throws {
        let life = savedLife()
        var book = life.chronicle
        for _ in 0..<8 { book.finished(a.uuidString, at: .research, now: now) }
        XCTAssertEqual(book.nextOpening, .research)
        life.useChronicle(book, births: [a: now], at: now)
        life.minStaySeconds = 0
        life.tick(now: now, hour: 10, reduceMotion: true)
        XCTAssertTrue(life.bots.allSatisfy { $0.activity == .talk })
        var job = AgentRecord(owner: b, goal: "Opgave", model: "test")
        job.state = .running
        life.applyPhoneTasks([job])
        for i in 1...35 { life.tick(now: now.addingTimeInterval(Double(i)), hour: 10, reduceMotion: true) }
        XCTAssertEqual(life.chronicle.nextOpening, .research)
        XCTAssertTrue(life.chronicle.bonds.isEmpty)
        let reopened = savedLife()
        let saved = try JSONDecoder().decode(VillageChronicle.self, from: JSONEncoder().encode(life.chronicle))
        reopened.useChronicle(saved, births: [a: now], at: now)
        reopened.minStaySeconds = 0
        for i in 0...45 { reopened.tick(now: now.addingTimeInterval(Double(i)), hour: 10, reduceMotion: false) }
        XCTAssertNil(reopened.chronicle.nextOpening)
        XCTAssertTrue(reopened.chronicle.feastActive)
        XCTAssertEqual(reopened.chronicle.moments.filter { $0.event.contains("fejrede åbningen") }.count, 1)
        XCTAssertEqual(reopened.chronicle.bonds.first?.times, 1)
    }

    func testLoneResidentCanLeaveTheCafeWithoutInventingFriends() throws {
        let life = savedLife()
        life.mergeLocalProfiles([profiles[0]], keepDemoFounders: false)
        var bot = try XCTUnwrap(life.bots.first)
        bot.zoneID = .cafe
        bot.needs.social = 0.22
        life.replaceBotForTesting(bot)
        life.minStaySeconds = 0
        var left = false
        for i in 0...95 {
            life.tick(now: now.addingTimeInterval(Double(i)), hour: 10, reduceMotion: false)
            if life.bots.first?.zoneID != .cafe { left = true }
        }
        XCTAssertTrue(left)
        XCTAssertTrue(life.chronicle.bonds.isEmpty)
    }

    func testDemoRunsFastAndIsDiscardedOnReturn() throws {
        let life = savedLife()
        let saved = life.chronicle
        life.resetDemo()
        XCTAssertTrue(life.grant(.inspiration, to: "adam", at: now))
        XCTAssertFalse(life.grant(.sunlight, to: a.uuidString, at: now))
        let start = Date()
        for i in 1...50 { life.tick(now: start.addingTimeInterval(Double(i)), hour: 10, reduceMotion: true) }
        XCTAssertEqual(life.chronicle.residents["eva"]?.stage, .adult)
        XCTAssertEqual(life.chronicle.residents["adam"]?.stage, .experienced)
        life.setDemoClock(false, at: now)
        life.mergeLocalProfiles(profiles, keepDemoFounders: false)
        life.useChronicle(saved, births: [a: now], at: now)
        XCTAssertEqual(life.chronicle, saved)
        XCTAssertTrue(life.activeEvents.isEmpty)
    }

    func testSharedGiftWaitsThroughJobPauseAndReopenWithMatchingNames() throws {
        let life = savedLife()
        let names = life.bots.map { VillageChronicle.name($0, among: life.bots) }
        XCTAssertEqual(Set(names).count, 2)
        life.minStaySeconds = 0
        for var bot in life.bots {
            bot.needs.social = 0.30
            life.replaceBotForTesting(bot)
        }
        XCTAssertTrue(life.community(.invite, at: .cafe, now: now))
        XCTAssertFalse(life.community(.invite, at: .sleep, now: now))
        life.tick(now: now, hour: 9, reduceMotion: false)
        XCTAssertEqual(life.bots[0].cafePartnerID, b.uuidString)
        var job = AgentRecord(owner: a, goal: "Kun en prøve", model: "test")
        job.state = .running
        life.applyPhoneTasks([job])
        for i in 1...23 { life.tick(now: now.addingTimeInterval(Double(i)), hour: 9, reduceMotion: false) }
        XCTAssertNil(life.bots[1].cafePartnerID)
        XCTAssertTrue(life.planDescription(for: life.bots[1]).contains(names[0]))
        XCTAssertEqual(life.bots[1].activity, .rest)
        XCTAssertEqual(life.chronicle.gathering?.helped, [])
        XCTAssertTrue(life.chronicle.bonds.isEmpty)
        let beforePause = life.chronicle
        life.setPaused(true, at: now.addingTimeInterval(23))
        life.tick(now: now.addingTimeInterval(999), hour: 9, reduceMotion: false)
        XCTAssertEqual(life.chronicle, beforePause)
        let saved = try JSONDecoder().decode(VillageChronicle.self, from: JSONEncoder().encode(beforePause))
        let reopened = savedLife()
        reopened.minStaySeconds = 0
        reopened.useChronicle(saved, births: [a: now], at: now)
        for i in 0...46 { reopened.tick(now: now.addingTimeInterval(Double(i)), hour: 9, reduceMotion: true) }
        XCTAssertEqual(reopened.chronicle.bonds.map(\.times), [1])
        XCTAssertEqual(Set(reopened.chronicle.gathering?.helped ?? []), Set([a.uuidString, b.uuidString]))
        XCTAssertEqual(reopened.chronicle.moments.filter { $0.people.count == 2 }.count, 1)
    }

    func testMentorshipFriendshipAndJournalUseStableIDs() throws {
        let life = savedLife()
        let ids = [a.uuidString, b.uuidString]
        var book = VillageChronicle()
        book.reconcile(ids, births: [a: now, b: now.addingTimeInterval(-100 * 86400)], now: now, demo: false, calendar: .current)
        XCTAssertEqual(book.companion(life.bots[0], among: life.bots), b.uuidString)
        XCTAssertNil(book.residents[a.uuidString]?.mentorID)
        for _ in 1...3 { book.met(a.uuidString, b.uuidString, now: now) }
        let restored = try JSONDecoder().decode(VillageChronicle.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(restored.residents[a.uuidString]?.mentorID, b.uuidString)
        XCTAssertEqual(restored.residents[a.uuidString]?.favorite, .cafe)
        XCTAssertTrue(try XCTUnwrap(restored.residents[a.uuidString]).canTeach)
        XCTAssertTrue(restored.journal(milestones: true).contains { $0.event.event.contains("lære fra sig") })
        for _ in 1...4 { book.finished(a.uuidString, at: .video, now: now) }
        XCTAssertEqual(book.journal(milestones: false).first?.count, 4)
        XCTAssertEqual(book.journal(milestones: false).first?.event.place, .video)
        XCTAssertEqual(book.moments.filter { $0.place == .video }.count, 4)
        XCTAssertEqual(book.residents[a.uuidString]?.favorite, .video)
    }

    func testVotePersistsAndEachImprovementAppliesOnce() throws {
        var book = savedLife().chronicle
        let roster = [a.uuidString, a.uuidString, b.uuidString]
        XCTAssertFalse(book.approve(.community, at: .research, now: now))
        for _ in 1...6 { book.finished(a.uuidString, at: .research, now: now) }
        book.council(roster, now: now)
        let vote = try XCTUnwrap(book.ballot(.research))
        XCTAssertEqual(vote.classroom + vote.community, 2)
        book = try JSONDecoder().decode(VillageChronicle.self, from: JSONEncoder().encode(book))
        book.advance(89)
        book.council([a.uuidString], now: now)
        XCTAssertEqual(book.ballot(.research), vote)
        book.advance(1)
        book.council(roster, now: now)
        book.council(roster, now: now)
        XCTAssertNil(book.ballot(.research))
        XCTAssertEqual(book.improvements(.research), [vote.winner])
        XCTAssertFalse(book.approve(vote.winner, at: .research, now: now))
        let other: VillageChronicle.Proposal = vote.winner == .community ? .classroom : .community
        XCTAssertTrue(book.approve(other, at: .research, now: now))
        let previous = try XCTUnwrap(book.residents[b.uuidString]).craft
        book.finished(b.uuidString, at: .research, now: now)
        XCTAssertEqual(book.residents[b.uuidString]?.craft, previous + 2)
        XCTAssertEqual(book.improvements(.research).count, 2)
    }

    func testSeasonGiftAndCapacityAffectChoiceWithoutExtraClock() throws {
        let life = savedLife()
        let ids = [a.uuidString, b.uuidString]
        let calendar = Calendar(identifier: .gregorian)
        var book = life.chronicle
        let october = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 10, day: 2)))
        book.reconcile(ids, births: [:], now: october, demo: false, calendar: calendar)
        XCTAssertEqual(book.season, .autumn)
        let july = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 7, day: 2)))
        book.reconcile(ids, births: [:], now: july, demo: false, calendar: calendar)
        XCTAssertEqual(book.season, .summer)
        XCTAssertEqual(book.season?.destination(hour: 19), .video)
        XCTAssertNil(book.season?.destination(hour: 10))
        var bot = life.bots[0]
        bot.zoneID = .research
        book.advance(35)
        XCTAssertTrue(book.invite(to: .sleep, now: now))
        XCTAssertEqual(book.outing(bot, others: life.bots), .sleep)
        var first = life.bots[1]
        first.zoneID = .sleep
        var second = first
        second.id = "visitor"
        XCTAssertFalse(book.outing(bot, others: [bot, first, second]) == .sleep)
        book.advance(90)
        XCTAssertNil(book.gathering)
        XCTAssertEqual(book.residents[bot.id]?.rests, 0)
    }

    func testTraditionsCountCompletedVisitsOnlyAndCarryIntoOtherProjects() throws {
        var book = savedLife().chronicle
        let ids = [a.uuidString, b.uuidString]
        for _ in 1...6 { book.finished(a.uuidString, at: .research, now: now) }
        book.council(ids, now: now)
        XCTAssertTrue(book.approve(.classroom, at: .research, now: now))
        XCTAssertEqual(book.invitation(at: .research)?.activity, .classroom)
        let before = book.moments
        book.advance(500, now: now)
        XCTAssertEqual(book.moments, before)
        XCTAssertEqual(book.tradition(at: .research)?.celebrations, 0)
        book.finished(b.uuidString, at: .research, now: now)
        XCTAssertEqual(book.residents[b.uuidString]?.workshops, 1)
        XCTAssertEqual(book.moments.first?.cause, "Læsekreds · undervisning")
        XCTAssertNil(book.invitation(at: .research))
        book.finished(b.uuidString, at: .research, now: now)
        XCTAssertEqual(book.residents[b.uuidString]?.workshops, 1)

        let life = savedLife()
        life.useChronicle(book, births: [a: now], at: now)
        life.setActive(false, at: now)
        life.tick(now: now.addingTimeInterval(4000), hour: 10, reduceMotion: false)
        XCTAssertEqual(life.chronicle.elapsed, book.elapsed)
        XCTAssertNil(life.chronicle.invitation(at: .research))
        book = try JSONDecoder().decode(VillageChronicle.self, from: JSONEncoder().encode(life.chronicle))
        for _ in 1...2 {
            book.advance(120, now: now)
            book.finished(b.uuidString, at: .research, now: now)
        }
        XCTAssertEqual(book.residents[b.uuidString]?.isBuilder, true)
        XCTAssertEqual(book.residents[a.uuidString]?.isBuilder, false)
        XCTAssertEqual(book.tradition(at: .research)?.celebrations, 3)
        XCTAssertTrue(book.journal(milestones: true).contains { $0.event.outcome?.contains("bygmester") == true })
        book.finished(b.uuidString, at: .video, now: now)
        XCTAssertEqual(book.steps(.video), 2)
        book.finished(a.uuidString, at: .video, now: now)
        XCTAssertEqual(book.steps(.video), 3)
    }

    func testAlternatingTraditionsAndExpiredInvitationsRecordOnlyRealVisitors() throws {
        var book = savedLife().chronicle
        let ids = [a.uuidString, b.uuidString]
        for _ in 1...6 { book.met(a.uuidString, b.uuidString, now: now) }
        book.council(ids, now: now)
        XCTAssertTrue(book.approve(.community, at: .cafe, now: now))
        XCTAssertTrue(book.approve(.classroom, at: .cafe, now: now))
        for i in 0...4 {
            book.advance(120, now: now)
            XCTAssertEqual(book.invitation(at: .cafe)?.activity, i.isMultiple(of: 2) ? .community : .classroom)
            book.met(a.uuidString, b.uuidString, now: now)
        }
        XCTAssertEqual(book.residents[a.uuidString]?.isHost, true)
        XCTAssertEqual(book.residents[b.uuidString]?.workshops, 2)
        XCTAssertEqual(book.bonds.first?.times, 11)
        XCTAssertTrue(book.invite(to: .video, now: now))
        book.advance(90, now: now)
        XCTAssertEqual(book.moments.first?.people, [])
        XCTAssertTrue(book.moments.first?.event.contains("uden gennemførte besøg") == true)
        XCTAssertTrue(book.invite(to: .video, now: now))
        book.finished(b.uuidString, at: .video, now: now)
        book.advance(91, now: now)
        XCTAssertEqual(book.moments.first?.people, [b.uuidString])
        let count = book.moments.count
        book.advance(300, now: now)
        XCTAssertEqual(book.moments.count, count)
    }

    func testReloadLegacyMigrationAndStartOverPreservesNeedsAndProfile() throws {
        let suite = "Chronicle.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let repo = ChronicleBots(bots: profiles)
        let store = UserDefaultsVillageSimulationStore(defaults: defaults)
        let original = BotSimulationState(energy: 63, social: 22)
        store.save(try JSONEncoder().encode(VillageSimulationSnapshot(states: [a: original])))
        func start() -> SimulationEngine {
            let engine = SimulationEngine(repository: repo, defaults: defaults, store: store, runsLoop: false)
            engine.handle(.active); engine.setVillageVisible(true)
            return engine
        }
        let engine = start()
        let life = savedLife()
        life.updateRoundSix(states: engine.states, activeJobs: [:], chatting: [], reduceMotion: true)
        XCTAssertEqual(life.bots[0].needs.energy, 0.63, accuracy: 0.001)
        XCTAssertTrue(life.grant(.sunlight, to: a.uuidString, at: now))
        engine.captureSceneNeeds(life.bots, chronicle: life.chronicle, immediately: true)
        let reopened = start()
        XCTAssertEqual(reopened.chronicle, life.chronicle)
        XCTAssertEqual(reopened.states[a]?.energyDisplay, 81)
        reopened.resetChronicle()
        XCTAssertEqual(start().chronicle, VillageChronicle())
        XCTAssertEqual(start().states[a]?.energyDisplay, 81)
        XCTAssertEqual(repo.bots.map(\.id), [a,b])
    }
}
@MainActor private final class ChronicleBots: VillageBotRepository {
    var bots: [VillageBot]
    init(bots: [VillageBot]) { self.bots = bots }
    func loadBots() -> Result<[VillageBot], Error> { .success(bots) }
    func saveBots(_ bots: [VillageBot]) throws { self.bots = bots }
}
