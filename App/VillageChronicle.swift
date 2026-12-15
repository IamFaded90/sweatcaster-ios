import Foundation

/// Local play only. No chat, permissions, model calls, files or job receipts enter this ledger.
struct VillageChronicle: Equatable, Codable, Sendable {
    enum Stage: String, Codable, Sendable, CaseIterable {
        case young = "Ung", adult = "Voksen", experienced = "Erfaren", elder = "Ældste"
        init(days: Int) {
            switch days {
            case ..<7: self = .young
            case ..<30: self = .adult
            case ..<90: self = .experienced
            default: self = .elder
            }
        }
        var nextDay: Int? {
            switch self { case .young: 7; case .adult: 30; case .experienced: 90; case .elder: nil }
        }
        var talent: String {
            switch self {
            case .young: "Lærer hurtigere i værkstederne"
            case .adult: "Får mere ud af en snak på caféen"
            case .experienced: "Bygger hurtigere på fælles projekter"
            case .elder: "Lærer fra sig ved cafébordet"
            }
        }
        static func days(from date: Date, to now: Date, calendar: Calendar) -> Int {
            max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0)
        }
    }

    enum Gift: String, Codable, CaseIterable, Identifiable, Sendable {
        case sunlight, picnic, inspiration
        var id: String { rawValue }
        var title: String {
            switch self { case .sunlight: "Morgensol"; case .picnic: "Festbord"; case .inspiration: "Idéglimt" }
        }
        var symbol: String {
            switch self { case .sunlight: "sun.max.fill"; case .picnic: "birthday.cake.fill"; case .inspiration: "lightbulb.fill" }
        }
        var benefit: String {
            switch self {
            case .sunlight: "Giver energi og hjælper haven med at gro"
            case .picnic: "Inviterer til caféen og styrker fællesskabet"
            case .inspiration: "Giver arbejdsglæde og hjælper værkstedet"
            }
        }
        func place(for bot: VillageLifeBot) -> VillageZoneID {
            switch self { case .sunlight: .sleep; case .picnic: .cafe; case .inspiration: bot.archetype.workZone }
        }
    }

    struct Resident: Equatable, Codable, Sendable {
        var joined: Date
        var founder: Bool
        var days: Int
        var stage: Stage { Stage(days: days) }
        var age: String { stage.rawValue + " · " + (founder ? "grundlægger" : "\(days) " + (days == 1 ? "dag" : "dage")) }
        var turns = 0
        var craft = 0
        var visits = 0
        var rests = 0
        var activeGift: Gift?
        var giftUntil: TimeInterval = 0
        var lastJourney: TimeInterval = 0
        var lastVisit: TimeInterval = -60
        var lastGift: TimeInterval = -300
        var giftCount = 0
        // Optional additions keep existing books decodable.
        var mentorID: String?
        var lessons: Int?
        var hosted: Int?
        var workshops: Int?
        var isHost: Bool { (hosted ?? 0) >= 3 }
        var isBuilder: Bool { (workshops ?? 0) >= 3 }
        var outings: [String: Int]?
        var favorite: VillageZoneID? {
            VillageZoneID.allCases.filter { visits(to: $0) > 0 }.max { visits(to: $0) < visits(to: $1) }
        }
        func visits(to place: VillageZoneID) -> Int { outings?[place.rawValue] ?? 0 }
        var canTeach: Bool { stage == .elder || (lessons ?? 0) >= 3 }
        var suggested: Gift {
            let minimum = min(rests, visits, craft)
            if visits == minimum { return .picnic }
            if craft == minimum { return .inspiration }
            return .sunlight
        }
        func wish(_ needs: VillageNeeds) -> Gift {
            if needs.energy < 0.45 { return .sunlight }
            if needs.social < 0.45 { return .picnic }
            if needs.fulfillment < 0.45 { return .inspiration }
            return suggested
        }
    }
    struct Memory: Identifiable, Equatable, Codable, Sendable {
        let id: Int
        let people: [String]
        let event: String
        let date: Date
        let symbol: String
        var place: VillageZoneID?
        var milestone: Bool?
        var cause: String?
        var outcome: String?
        var important: Bool {
            milestone ?? ["flag.fill", "birthday.cake.fill", "party.popper.fill"].contains(symbol)
        }
        func description(in bots: [VillageLifeBot]) -> String {
            let names = people.map { id -> String in
                guard let person = bots.first(where: { $0.id == id }) else { return "en tidligere beboer" }
                return VillageChronicle.name(person, among: bots)
            }
            return (names.isEmpty ? "" : names.joined(separator: " og ") + " ") + event
        }
    }
    struct Bond: Codable, Equatable, Sendable {
        let first: String
        let second: String
        var times: Int
        func other(_ id: String) -> String? { first == id ? second : second == id ? first : nil }
        var name: String { times >= 5 ? "Nære venner" : times >= 2 ? "Venner" : "Bekendte" }
    }
    static func name(_ bot: VillageLifeBot, among bots: [VillageLifeBot]) -> String {
        let peers = bots.filter { $0.displayName == bot.displayName && $0.id != bot.id }
        guard !peers.isEmpty else { return bot.displayName }
        // Some migrated profiles have the same UUID prefix.
        var length = 4
        while length < bot.id.count && peers.contains(where: { $0.id.suffix(length) == bot.id.suffix(length) }) {
            length += 1
        }
        return bot.displayName + " · " + String(bot.id.suffix(length))
    }

    struct Entry: Identifiable {
        let event: Memory
        var count = 1
        var id: Int { event.id }
    }
    func journal(milestones: Bool) -> [Entry] {
        var entries: [Entry] = []
        for event in moments where !milestones || event.important {
            if let last = entries.last?.event, !event.important, !last.important, event.place != nil,
               event.event == last.event, event.people == last.people, event.place == last.place,
               event.cause == last.cause, event.outcome == last.outcome {
                let index = entries.count - 1
                entries[index].count += 1
            } else { entries.append(Entry(event: event)) }
        }
        return entries
    }

    enum Season: String, Codable, Sendable, CaseIterable {
        case spring = "Forår", summer = "Sommer", autumn = "Efterår", winter = "Vinter"
        var symbol: String {
            switch self {
            case .spring: "leaf.fill"
            case .summer: "sun.max.fill"
            case .autumn: "cloud.rain.fill"
            case .winter: "snowflake"
            }
        }
        var effect: String {
            switch self {
            case .spring: "Haven lokker til en pause i det grønne."
            case .summer: "Lyse aftener trækker folk til film i studiet."
            case .autumn: "Efterårsregnen samler folk på caféen."
            case .winter: "I kulden søger flere ind i værkstedet."
            }
        }
        func destination(hour: Int) -> VillageZoneID? {
            switch self {
            case .spring: .sleep
            case .summer: (18...21).contains(hour) ? .video : nil
            case .autumn: .cafe
            case .winter: .research
            }
        }
    }

    enum Proposal: String, Codable, Sendable, CaseIterable {
        case community = "Fælles udstilling", classroom = "Undervisning"
        var effect: String {
            self == .community ? "Et afsluttet besøg styrker fællesskabet." : "Et afsluttet besøg giver ekstra erfaring."
        }
    }
    struct Ballot: Codable, Equatable, Sendable {
        let community: Int
        let classroom: Int
        let closes: TimeInterval
        let tieBreak: Proposal
        var winner: Proposal { community == classroom ? tieBreak : (community > classroom ? .community : .classroom) }
        func count(_ idea: Proposal) -> Int { idea == .community ? community : classroom }
    }
    /// One recurring local custom per opened project. A turn is consumed only by
    /// a completed activity. Missed time never earns credit or queues catch-up runs.
    struct Tradition: Codable, Equatable, Sendable {
        let place: VillageZoneID
        let activity: Proposal
        let starts: TimeInterval
        let celebrations: Int
        var title: String {
            switch (place, activity) {
            case (.cafe, .community): "Langbordets kaffeklub"
            case (.cafe, .classroom): "Historier fra de ældste"
            case (.sleep, .community): "Stjernekig i haven"
            case (.sleep, .classroom): "Havens stille time"
            case (.research, .community): "Udstilling i Læselunden"
            case (.research, .classroom): "Læsekreds"
            case (.video, .community): "Premiere i det fri"
            case (.video, .classroom): "Filmværksted"
            }
        }
        var description: String {
            activity == .community ? "Tre besøg gør beboeren til vært, som oftere inviterer til kaffe."
                : "Tre besøg gør beboeren til bygmester, som bygger hurtigere på fælles projekter."
        }
        func countdown(at seconds: TimeInterval) -> String {
            let wait = max(0, Int(ceil(starts - seconds)))
            if wait == 0 { return place == .cafe ? "Afventer et fælles besøg" : "Afventer et besøg" }
            return "Åbner igen om \(wait) sek."
        }
    }
    private var traditions: [String: Tradition]?
    func tradition(at place: VillageZoneID) -> Tradition? { traditions?[place.rawValue] }
    func invitation(at place: VillageZoneID) -> Tradition? {
        guard let next = tradition(at: place), elapsed >= next.starts else { return nil }
        return next
    }

    private mutating func celebrate(_ guests: [String], at place: VillageZoneID) -> (String, String, Bool)? {
        guard let current = invitation(at: place), !guests.isEmpty else { return nil }
        var learned = false
        for id in guests {
            guard var person = residents[id] else { continue }
            if current.activity == .community {
                person.hosted = (person.hosted ?? 0) + 1
                if person.hosted == 3 { learned = true }
            } else {
                person.workshops = (person.workshops ?? 0) + 1
                if person.workshops == 3 { learned = true }
            }
            residents[id] = person
        }
        let choices = improvements(place)
        let count = current.celebrations + 1
        let next = choices.isEmpty ? current.activity : choices[count % choices.count]
        traditions?[place.rawValue] = Tradition(place: place, activity: next, starts: elapsed + 120, celebrations: count)
        let badge = current.activity == .community ? "En ny vært kan nu invitere oftere." : "En ny bygmester hjælper med byggeriet."
        return (current.title + " · " + current.activity.rawValue.lowercased(),
                learned ? badge : "Gennemført \(count) " + (count == 1 ? "gang." : "gange."), learned || count == 1)
    }

    struct Gathering: Codable, Equatable, Sendable {
        let place: VillageZoneID
        let until: TimeInterval
        var helped: [String] = []
        static func title(_ zone: VillageZoneID) -> String {
            switch zone {
            case .cafe: "Fællesbord på torvet"
            case .sleep: "Hængekøjer i haven"
            case .research: "Åbent værksted"
            case .video: "Filmaften"
            }
        }
    }
    private(set) var season: Season?
    private(set) var gathering: Gathering?
    private var ballots: [String: Ballot]?
    private var additions: [String: [Proposal]]?
    var needsCouncil: Bool {
        VillageZoneID.allCases.contains { place in
            guard complete(place), improvements(place).isEmpty else { return false }
            return ballot(place).map { $0.closes <= elapsed } ?? true
        }
    }
    func ballot(_ zone: VillageZoneID) -> Ballot? { ballots?[zone.rawValue] }
    func improvements(_ zone: VillageZoneID) -> [Proposal] { additions?[zone.rawValue] ?? [] }
    func gatheringActive(_ zone: VillageZoneID) -> Bool {
        guard let gathering else { return false }
        return gathering.place == zone && gathering.until > elapsed
    }
    @discardableResult
    mutating func invite(to zone: VillageZoneID, now: Date) -> Bool {
        guard gathering == nil, !residents.isEmpty else { return false }
        gathering = Gathering(place: zone, until: elapsed + 90)
        record([], Gathering.title(zone) + " · åben invitation i 90 sekunder.", "gift.fill", now, place: zone)
        return true
    }

    // Only the active roster votes. Freeze the tally across pauses and restores.
    mutating func council(_ ids: [String], now: Date) {
        for zone in VillageZoneID.allCases where complete(zone) && improvements(zone).isEmpty {
            if let pending = ballot(zone) {
                if elapsed >= pending.closes { _ = approve(nil, at: zone, now: now) }
                continue
            }
            let voters = Set(ids).compactMap { residents[$0] }
            guard !voters.isEmpty else { continue }
            let social = voters.filter { $0.visits + $0.visits(to: zone) > $0.craft || $0.stage == .adult }.count
            let vote = Ballot(community: social, classroom: voters.count - social, closes: elapsed + 90,
                              tieBreak: zone == .cafe || zone == .sleep ? .community : .classroom)
            if ballots == nil { ballots = [:] }
            ballots?[zone.rawValue] = vote
        }
    }
    @discardableResult
    mutating func approve(_ proposal: Proposal?, at zone: VillageZoneID, now: Date) -> Bool {
        guard complete(zone) else { return false }
        let prior = improvements(zone)
        let vote = ballot(zone)
        guard (!prior.isEmpty || vote != nil), let winner = proposal ?? vote?.winner, !prior.contains(winner) else { return false }
        if additions == nil { additions = [:] }
        additions?[zone.rawValue] = prior + [winner]
        ballots?[zone.rawValue] = nil
        if traditions == nil { traditions = [:] }
        if tradition(at: zone) == nil {
            traditions?[zone.rawValue] = Tradition(place: zone, activity: winner, starts: elapsed, celebrations: 0)
        }
        let action = proposal == nil ? "Beboerne valgte " : "Du valgte "
        record([], action + winner.rawValue.lowercased() + " ved " + Self.project(zone) + ".", "checkmark.seal.fill", now,
               place: zone, milestone: true,
               cause: vote.map { "Udstilling · \($0.community) stemmer. Undervisning · \($0.classroom) stemmer." },
               outcome: winner.effect)
        return true
    }

    private(set) var residents: [String: Resident] = [:]
    private(set) var moments: [Memory] = []
    private(set) var bonds: [Bond] = []
    private(set) var progress: [String: Int] = [:]
    private(set) var elapsed: TimeInterval = 0
    private var sequence = 0
    private(set) var feastUntil: TimeInterval = 0
    var feastActive: Bool { feastUntil > elapsed }
    // Each place can be inaugurated once. A pending opening stays pending across
    // interruptions and restarts until two residents actually finish the visit.
    private var openings: [String]?
    var nextOpening: VillageZoneID? { openings?.first.flatMap { VillageZoneID(rawValue: $0) } }
    static let projectSteps = 6

    static func project(_ zone: VillageZoneID) -> String {
        switch zone {
        case .cafe: "Langbord på torvet"
        case .sleep: "Stjernehaven"
        case .research: "Læselunden"
        case .video: "Friluftsbiografen"
        }
    }
    func steps(_ zone: VillageZoneID) -> Int { progress[zone.rawValue, default: 0] }
    func complete(_ zone: VillageZoneID) -> Bool { steps(zone) >= Self.projectSteps }
    func closest(to id: String) -> Bond? {
        bonds.filter { $0.other(id) != nil }.max { $0.times < $1.times }
    }
    func preferredCompanion(for id: String) -> String? { closest(to: id)?.other(id) }

    /// The founders already had adult status in legacy saves. Do not invent a birth date.
    mutating func reconcile(_ ids: [String], births: [UUID: Date], now: Date, demo: Bool, calendar: Calendar) {
        let month = calendar.component(.month, from: now)
        season = demo ? Season.allCases[Int(elapsed / 90) % 4] : Season.allCases[((month + 9) % 12) / 3]
        // A missing profile can be temporary. Its age, friendships and gifts belong to
        // the saved book until the user explicitly clears it. Only update visible IDs.
        for id in ids {
            let birth = UUID(uuidString: id).flatMap { births[$0] }
            var person = residents[id] ?? Resident(joined: birth ?? now, founder: !demo && birth == nil, days: 0)
            if let birth { person.joined = birth; person.founder = false }
            let days = demo ? Int(elapsed / 15) + (id == "adam" ? 27 : 5)
                : Stage.days(from: person.joined, to: now, calendar: calendar) + (person.founder ? 7 : 0)
            let before = person.stage
            person.days = max(days, person.days)
            if residents[id] != nil && before != person.stage {
                record([id], "har nået livsfasen \(person.stage.rawValue.lowercased()).", "birthday.cake.fill", now)
            }
            residents[id] = person
        }
    }

    mutating func advance(_ seconds: TimeInterval, now: Date? = nil) {
        guard seconds.isFinite, seconds > 0 else { return }
        elapsed += seconds
        if let gift = gathering, elapsed >= gift.until {
            gathering = nil
            if let now {
                let story = gift.helped.isEmpty ? "Invitationen sluttede uden gennemførte besøg." :
                    "fik glæde af gaven ved et gennemført besøg."
                record(gift.helped, story, "gift.fill", now, place: gift.place,
                       cause: Gathering.title(gift.place), outcome: "Gavetiden på 90 sekunder er slut.")
            }
        }
        for id in residents.keys where residents[id]?.activeGift != nil {
            if let until = residents[id]?.giftUntil, elapsed >= until { residents[id]?.activeGift = nil }
        }
    }

    func waitForGift(_ id: String) -> Int {
        guard let person = residents[id] else { return 0 }
        return max(0, Int(ceil(person.lastGift + 45 - elapsed)))
    }

    @discardableResult
    mutating func bless(_ gift: Gift, bot: inout VillageLifeBot, now: Date) -> Bool {
        guard var person = residents[bot.id], waitForGift(bot.id) == 0 else { return false }
        let matches = gift == person.wish(bot.needs)
        person.giftCount += 1
        person.activeGift = gift
        person.lastGift = elapsed
        person.giftUntil = elapsed + 45
        residents[bot.id] = person
        let bonus = matches ? 0.30 : 0.18
        switch gift {
        case .sunlight: bot.needs.energy += bonus
        case .picnic:
            bot.needs.social += bonus
            feastUntil = elapsed + 45
        case .inspiration: bot.needs.fulfillment += bonus
        }
        bot.needs.clamp()
        record([bot.id], "fik \(gift.title.lowercased())" + (matches ? " og sit ønske opfyldt." : "."), gift.symbol, now)
        contribute(gift.place(for: bot), units: matches ? 2 : 1, now: now)
        return true
    }

    /// A regular invitation breaks long stretches of standing still. Crisis and jobs take priority.
    func wantsCompany(_ bot: VillageLifeBot) -> Bool {
        guard let person = residents[bot.id] else { return false }
        let visitInterval: TimeInterval = person.isHost ? 60 : (season == .autumn ? 70 : 100)
        return feastActive || nextOpening != nil || gatheringActive(.cafe) || invitation(at: .cafe) != nil
            || elapsed - person.lastVisit >= visitInterval && elapsed - person.lastJourney >= 24
    }
    func companion(_ bot: VillageLifeBot, among others: [VillageLifeBot]) -> String? {
        guard let person = residents[bot.id] else { return nil }
        if let mentor = person.mentorID, others.contains(where: { $0.id == mentor }) { return mentor }
        if person.stage == .young {
            let teachers = others.filter { $0.id != bot.id && residents[$0.id]?.canTeach == true }
            if let teacher = teachers.sorted(by: { $0.id < $1.id }).first { return teacher.id }
        }
        if person.canTeach {
            let pupils = others.filter { residents[$0.id]?.stage == .young && $0.id != bot.id }
            if let pupil = pupils.first(where: { residents[$0.id]?.mentorID == bot.id }) ?? pupils.first { return pupil.id }
        }
        return preferredCompanion(for: bot.id)
    }

    /// The simulator checks real work, sleep, reservations and cooldowns first.
    /// Count a traveller against the capacity of their destination.
    func outing(_ bot: VillageLifeBot, others: [VillageLifeBot] = [], hour: Int = 10) -> VillageZoneID? {
        guard let person = residents[bot.id], elapsed - person.lastJourney >= 32 else { return nil }
        let wish = (person.activeGift ?? person.wish(bot.needs)).place(for: bot)
        let friend = companion(bot, among: others)
        let peer = others.first { $0.id == friend }
        let waiting = peer.map { $0.pcJobRunning || $0.phoneTaskState == "running" } ?? false
        let capacity = max(2, (others.count + 3) / 4 + 1)
        var best: VillageZoneID?
        var bestScore = -Double.infinity
        for place in VillageZoneID.allCases where place != bot.zoneID {
            let occupied = others.filter { $0.id != bot.id && ($0.destinationZoneID ?? $0.zoneID) == place }.count
            guard occupied < capacity else { continue }
            let need: Double = switch place {
            case .cafe: 1 - bot.needs.social
            case .sleep: 1 - bot.needs.energy
            default: 1 - bot.needs.fulfillment
            }
            var score = need * 4 + 3 / (1 + Double(person.visits(to: place))) - Double(occupied) * 0.6
            if place == wish { score += person.activeGift == nil ? 1 : 4 }
            if place == person.favorite { score += 0.3 }
            if place == bot.archetype.workZone { score += 0.4 }
            if gatheringActive(place) { score += 5 }
            if invitation(at: place) != nil { score += 2.5 }
            if season?.destination(hour: hour) == place { score += 1 }
            if !complete(place) && person.stage == .experienced { score += 0.5 }
            if waiting && place == .sleep { score += 4 }
            if let peer, !waiting, (peer.destinationZoneID ?? peer.zoneID) == place { score += 1 }
            if place == .cafe && (others.count <= 1 || waiting) && !gatheringActive(.cafe) { score -= 4 }
            if score > bestScore { best = place; bestScore = score }
        }
        return best
    }

    private mutating func register(_ id: String, at place: VillageZoneID) -> Bool {
        guard var person = residents[id] else { return false }
        var counts = person.outings ?? [:]
        counts[place.rawValue, default: 0] += 1
        person.outings = counts
        if improvements(place).contains(.classroom) { person.craft += 1 }
        residents[id] = person
        guard gatheringActive(place), gathering?.helped.contains(id) == false else { return false }
        gathering?.helped.append(id)
        return true
    }
    mutating func departed(_ id: String) {
        residents[id]?.lastJourney = elapsed
        residents[id]?.turns += 1
    }
    mutating func met(_ a: String, _ b: String, now: Date) {
        guard a != b, let first = residents[a], let second = residents[b] else { return }
        let pair = [a, b].sorted()
        let count: Int
        if let index = bonds.firstIndex(where: { $0.first == pair[0] && $0.second == pair[1] }) {
            bonds[index].times += 1
            count = bonds[index].times
        } else {
            bonds.append(Bond(first: pair[0], second: pair[1], times: 1))
            count = 1
        }
        for id in pair {
            residents[id]?.visits += 1
            residents[id]?.lastVisit = elapsed
        }
        let mentoring = first.canTeach || second.canTeach
        var learned = false
        for (student, teacher) in [(a, b), (b, a)] {
            guard var pupil = residents[student], !pupil.canTeach, residents[teacher]?.canTeach == true else { continue }
            pupil.craft += 1
            if pupil.stage == .young || pupil.mentorID == teacher {
                if pupil.mentorID == nil { pupil.mentorID = teacher }
                if pupil.mentorID == teacher {
                    pupil.lessons = (pupil.lessons ?? 0) + 1
                    learned = pupil.canTeach
                }
            }
            residents[student] = pupil
        }
        let guests = pair.filter { register($0, at: .cafe) }
        let custom = celebrate(pair, at: .cafe)
        let story: String
        switch count {
        case 2: story = "er blevet venner over en kop kaffe."
        case 5: story = "er blevet nære venner."
        default: story = mentoring ? "udvekslede erfaringer på caféen." : "delte et måltid på caféen."
        }
        let atFeast = feastActive
        let reason = guests.isEmpty ? "" : " Fællesbordet styrkede fællesskabet."
        let result = learned ? " Nu kan begge lære fra sig." : ""
        record(pair, story + reason + result, "cup.and.saucer.fill", now, place: .cafe,
               milestone: count == 2 || count == 5 || learned || custom?.2 == true,
               cause: custom?.0, outcome: custom?.1)
        if let place = nextOpening, !atFeast {
            openings?.removeFirst()
            feastUntil = elapsed + 45
            record(pair, "fejrede åbningen af " + Self.project(place) + ".", "party.popper.fill", now, place: place)
        }
        contribute(.cafe, units: atFeast ? 2 : 1, now: now)
    }

    mutating func finished(_ id: String, at place: VillageZoneID, now: Date) {
        guard let person = residents[id] else { return }
        let resting = place == .sleep
        if resting { residents[id]?.rests += 1 }
        else { residents[id]?.craft += person.stage == .young ? 2 : 1 }
        let activity: String = switch place {
        case .research: "har øvet sig i værkstedet."
        case .video: "har øvet sig i studiet."
        default: "tog et hvil."
        }
        let visited = register(id, at: place)
        let cause = visited ? " Gaven gav ekstra " + (resting ? "energi." : "arbejdsglæde.") : ""
        let custom = celebrate([id], at: place)
        let builder = person.isBuilder && person.stage != .experienced && !complete(place)
        record([id], activity + cause, resting ? "leaf.fill" : "paintbrush.fill", now, place: place,
               milestone: custom?.2, cause: custom?.0, outcome: custom?.1 ?? (builder ? "Bygmesteren bidrog med to trin." : nil))
        contribute(place, units: person.stage == .experienced || builder ? 2 : 1, now: now)
    }

    private mutating func contribute(_ place: VillageZoneID, units: Int, now: Date) {
        guard !complete(place) else { return }
        progress[place.rawValue] = min(Self.projectSteps, steps(place) + units)
        if complete(place) {
            openings = (openings ?? []) + [place.rawValue]
            record([], Self.project(place) + " er klar.", "flag.fill", now, place: place)
        }
    }
    private mutating func record(_ ids: [String], _ text: String, _ icon: String, _ now: Date,
                                 place: VillageZoneID? = nil, milestone: Bool? = nil,
                                 cause: String? = nil, outcome: String? = nil) {
        sequence += 1
        moments.insert(Memory(id: sequence, people: ids, event: text, date: now, symbol: icon, place: place,
                              milestone: milestone, cause: cause, outcome: outcome), at: 0)
        if moments.count > 40 { moments.removeLast() }
    }
}

/// A local simulation. There is no bridge from an imagined resident to an agent or a job.
struct LivingVillage: Codable, Equatable, Sendable {
    enum Trait: String, CaseIterable, Codable, Equatable, Sendable {
        case curious, caring, creative, prankster, bully, quiet

        var title: String {
            switch self {
            case .curious: "Nysgerrig"
            case .caring: "Omsorgsfuld"
            case .creative: "Kreativ"
            case .prankster: "Spøgefugl"
            case .bully: "Bølle"
            case .quiet: "Stille"
            }
        }

        var symbol: String {
            switch self {
            case .curious: "magnifyingglass"
            case .caring: "heart.fill"
            case .creative: "paintpalette.fill"
            case .prankster: "theatermasks.fill"
            case .bully: "cloud.bolt.fill"
            case .quiet: "leaf.fill"
            }
        }

        fileprivate var interest: VillageZoneID {
            switch self {
            case .curious, .bully: .research
            case .caring, .prankster: .cafe
            case .creative: .video
            case .quiet: .sleep
            }
        }
    }

    enum Power: String, CaseIterable, Codable, Equatable, Sendable {
        case encourage, mediate, inspire

        var title: String {
            switch self {
            case .encourage: "Giv mod"
            case .mediate: "Skab fred"
            case .inspire: "Giv inspiration"
            }
        }

        var symbol: String {
            switch self {
            case .encourage: "sun.max.fill"
            case .mediate: "hands.clap.fill"
            case .inspire: "lightbulb.fill"
            }
        }
    }

    struct Person: Identifiable, Codable, Equatable, Sendable {
        let id: String
        var name: String
        var trait: Trait
        var sprite: String
        var spriteID: String { sprite }
        let isLocal: Bool
        var isChild: Bool { age < 18 }
        var age: Int
        let generation: Int
        var parents: [String]
        var partnerID: String?
        var growth = 0
        var summary: String

        // Founder numbers are village-local, never profile identifiers. Relatives
        // still share a lineage after a parent and all links to that person are gone.
        fileprivate let roots: [Int]
        fileprivate var agedThrough: Int
        fileprivate var reconciliations = 0
        fileprivate var lastMeeting: Date?
        fileprivate var inspiration: Date?
    }

    struct Story: Identifiable, Codable, Equatable, Sendable {
        let id: String
        let date: Date
        let text: String
        let symbol: String
        let ids: [String]
    }

    private struct Tie: Codable, Equatable, Sendable {
        let a: String
        let b: String
        var trust = 0
        var visits = 0
        var firstDay: Int
        var clash = false
        var togetherSince: Int?
        var children = 0
        var lastBirth: Int?

        func other(_ id: String) -> String? { a == id ? b : b == id ? a : nil }
        mutating func gain(_ amount: Int) { trust = max(-100, min(100, trust + amount)) }
    }

    private(set) var people: [String: Person] = [:]
    private(set) var stories: [Story] = []
    private var ties: [Tie] = []
    private var nextNumber = 0
    private var nextStory = 0
    private var lastUpdate: Date?
    var autoFamilies = true
    var canAdd: Bool { people.count < 24 }

    init() {}

    private static func day(_ date: Date) -> Int {
        Calendar(identifier: .gregorian).ordinality(of: .day, in: .era, for: date) ?? 0
    }

    private mutating func remember(_ ids: [String], _ text: String, _ symbol: String, _ now: Date) {
        nextStory += 1
        stories.insert(Story(id: "moment-\(nextStory)", date: now, text: text, symbol: symbol, ids: ids), at: 0)
        if stories.count > 48 { stories.removeLast(stories.count - 48) }
    }

    private mutating func founder(id: String?, name: String, trait: Trait, sprite: String, now: Date) -> Person {
        nextNumber += 1
        return Person(id: id ?? "local-life-\(nextNumber)", name: name, trait: trait, sprite: sprite,
                      isLocal: id == nil, age: 20 + nextNumber % 12, generation: 1, parents: [],
                      summary: "Er ved at finde sin plads i landsbyen.",
                      roots: [nextNumber], agedThrough: Self.day(now))
    }

    /// The caller supplies the complete saved profile roster, independent of network presence.
    mutating func sync(_ bots: [VillageLifeBot], now: Date) {
        let ids = Set(bots.map(\.id))
        for person in Array(people.values) where !person.isLocal && !ids.contains(person.id) {
            remove(person.id)
        }
        for bot in bots.sorted(by: { $0.id < $1.id }) where !bot.id.hasPrefix("local-life-") {
            if people[bot.id] != nil {
                if people[bot.id]?.name != bot.displayName {
                    stories.removeAll { $0.ids.contains(bot.id) }
                    people[bot.id]?.name = bot.displayName
                }
                people[bot.id]?.sprite = bot.spriteID
                continue
            }
            let trait: Trait = switch bot.archetype {
            case .logic: .curious
            case .creative: .creative
            case .care: .caring
            case .playful: .prankster
            }
            let resident = founder(id: bot.id, name: bot.displayName, trait: trait, sprite: bot.spriteID, now: now)
            people[bot.id] = resident
        }
    }

    @discardableResult
    mutating func add(name: String, trait: Trait, sprite: String, now: Date) -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canAdd, !clean.isEmpty else { return nil }
        let resident = founder(id: nil, name: String(clean.prefix(40)), trait: trait, sprite: sprite, now: now)
        people[resident.id] = resident
        remember([resident.id], "\(resident.name) er flyttet ind.", "house.fill", now)
        return resident.id
    }

    mutating func remove(_ id: String) {
        people[id] = nil
        stories.removeAll { $0.ids.contains(id) }
        ties.removeAll { $0.other(id) != nil }
        for key in Array(people.keys) {
            if people[key]?.partnerID == id {
                people[key]?.partnerID = nil
                people[key]?.summary = "Har fået en ny hverdag i landsbyen."
            }
            people[key]?.parents.removeAll { $0 == id }
        }
    }

    func bond(_ a: String, _ b: String) -> Int {
        ties.first { $0.other(a) == b }?.trust ?? 0
    }

    func reaction(for id: String, now: Date) -> String? {
        stories.first { $0.ids.contains(id) && (0..<18).contains(now.timeIntervalSince($0.date)) }?.symbol
    }

    private func closest(_ id: String) -> String? {
        let friends = ties.filter { $0.other(id) != nil && $0.trust >= 30 && !$0.clash }
        return friends.max { $0.trust < $1.trust }?.other(id)
    }

    /// Rotate among personal interests, a shared visit and a change of scene.
    func preferredZone(for id: String, now: Date) -> VillageZoneID? {
        guard let person = people[id] else { return nil }
        if let inspiration = person.inspiration, (0..<120).contains(now.timeIntervalSince(inspiration)) {
            return person.trait == .creative ? .research : .video
        }
        let interval = Int(now.timeIntervalSinceReferenceDate / 75)
        let offset = person.roots.first ?? 0
        let phase = (interval.magnitude + UInt(offset)) % 6
        if let friend = person.partnerID ?? closest(id) ?? person.parents.first,
           let peer = people[friend], interval.isMultiple(of: 3), bond(id, friend) >= 0 {
            return interval.isMultiple(of: 2) ? .cafe : (id < friend ? peer : person).trait.interest
        }
        if phase < 3 { return person.trait.interest }
        if phase == 3 && ties.contains(where: { $0.other(id) != nil && $0.clash }) {
            return person.trait == .bully ? .research : .sleep
        }
        if phase == 4 { return .cafe }
        return VillageZoneID.allCases[(Int(phase) + offset + person.growth / 10) % VillageZoneID.allCases.count]
    }

    // One arithmetic update per person. Missed time creates no imaginary visits,
    // new partners or births, and returning twice on the same day is a no-op.
    private mutating func ageResidents(_ day: Int, now: Date) {
        for id in people.keys.sorted() {
            guard var person = people[id], day > person.agedThrough else { continue }
            let days = min(30, day - person.agedThrough)
            person.agedThrough = day
            let young = person.isChild
            let growing = min(days, max(0, (18 - person.age + 2) / 3))
            person.age = min(100, person.age + growing * 3 + days - growing)
            if growing > 0 {
                person.growth = min(100, person.growth + growing * 8)
                if !person.isChild {
                    person.summary = "Er blevet voksen og kan starte sin egen familie."
                    remember([id], "\(person.name) er blevet voksen.", "birthday.cake.fill", now)
                } else if young {
                    person.summary = person.age < 9 ? "Udforsker nabolaget." : "Er ved at finde sine egne interesser."
                }
            }
            people[id] = person
        }
    }

    private static func available(_ bot: VillageLifeBot) -> Bool {
        bot.destinationZoneID == nil && bot.activity != .walk && bot.activity != .sleep &&
        !bot.pcJobRunning && !bot.pcJobQueued && bot.phoneTaskState != "running"
    }

    /// Only a shared, occupied room counts. A walk, a reservation and a missed
    /// tick never produce a meeting. Each resident can have one visitor at a time.
    mutating func advance(now: Date, bots: [VillageLifeBot]) {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return }
        if let lastUpdate, now.timeIntervalSince(lastUpdate) < 8 { return }
        lastUpdate = now
        let day = Self.day(now)
        ageResidents(day, now: now)
        let ready = bots.filter { bot in
            guard let person = people[bot.id], Self.available(bot) else { return false }
            return person.lastMeeting.map { now.timeIntervalSince($0) >= 32 } ?? true
        }.sorted { $0.id < $1.id }
        var met = Set<String>()
        for first in ready where !met.contains(first.id) {
            let peers = ready.filter { other in
                other.id != first.id && !met.contains(other.id) && other.zoneID == first.zoneID &&
                (first.cafePartnerID == nil || first.cafePartnerID == other.id) &&
                (other.cafePartnerID == nil || other.cafePartnerID == first.id)
            }
            guard !peers.isEmpty else { continue }
            let partner = people[first.id]?.partnerID
            let reunion = Int(now.timeIntervalSinceReferenceDate / 32).isMultiple(of: 3)
            let friend = reunion ? (partner ?? closest(first.id)) : nil
            let second = peers.first { $0.id == friend } ?? peers.min {
                meetings(first.id, $0.id) < meetings(first.id, $1.id)
            }
            guard let second else { continue }
            met.insert(first.id)
            met.insert(second.id)
            meet(first.id, second.id, zone: first.zoneID, day: day, now: now)
        }
    }

    private func meetings(_ a: String, _ b: String) -> Int {
        ties.first { $0.other(a) == b }?.visits ?? 0
    }

    private mutating func meet(_ left: String, _ right: String, zone: VillageZoneID, day: Int, now: Date) {
        guard var a = people[left], var b = people[right] else { return }
        let index = ties.firstIndex { $0.other(left) == right } ?? ties.count
        var tie = index == ties.count ? Tie(a: left, b: right, firstDay: day) : ties[index]
        tie.visits += 1
        a.lastMeeting = now
        b.lastMeeting = now
        let pair = [left, right]
        let oldA = a.trait, oldB = b.trait
        let names = a.name + " og " + b.name
        let bully = a.trait == .bully || b.trait == .bully
        let teasing = (a.trait == .prankster && b.trait == .quiet) ||
            (b.trait == .prankster && a.trait == .quiet)
        let makingPeace = tie.clash
        if tie.clash {
            settle(&a, &b, tie: &tie, now: now)
        } else if (bully && tie.visits % 3 == 1) || (teasing && tie.visits % 5 == 2) {
            tie.clash = true
            tie.gain(-18)
            a.summary = "Har en uenighed med en nabo."
            b.summary = a.summary
            let reason = bully ? "blev uenige om, hvis tur det var." : "blev uvenner efter en spøg."
            remember(pair, "\(names) \(reason)", "cloud.bolt.fill", now)
        } else {
            let old = tie.trust
            tie.gain(a.trait == .caring || b.trait == .caring ? 15 : 12)
            let firstTrait = a.trait
            learn(&a, from: b.trait, points: 4)
            learn(&b, from: firstTrait, points: 4)
            let related = !Set(a.roots).isDisjoint(with: b.roots)
            let together = a.partnerID == right && b.partnerID == left
            let adults = !a.isChild && !b.isChild
            if autoFamilies && adults && !related && a.partnerID == nil && b.partnerID == nil &&
                day > tie.firstDay && tie.trust >= 65 && tie.visits >= 5 {
                a.partnerID = right
                b.partnerID = left
                tie.togetherSince = day
                a.summary = "Har fundet en partner efter flere gode besøg."
                b.summary = a.summary
                remember(pair, "\(names) er blevet et par.", "heart.circle.fill", now)
            } else if autoFamilies && adults && !related && together && canAdd &&
                        tie.trust >= 75 && tie.children < 2,
                      let since = tie.lastBirth ?? tie.togetherSince, day - since >= 2 {
                welcomeChild(a, b, day: day, now: now)
                tie.children += 1
                tie.lastBirth = day
                a.summary = "Har fået et barn."
                b.summary = a.summary
            } else if old < 30 && tie.trust >= 30 {
                remember(pair, "\(names) er blevet venner.", "person.2.fill", now)
            } else if old < 70 && tie.trust >= 70 {
                remember(pair, "\(names) er blevet nære venner.", "heart.fill", now)
            } else if tie.visits == 1 || tie.visits.isMultiple(of: 5) {
                let moment = sharedActivity(a, b, zone: zone, visits: tie.visits, day: day)
                remember(pair, "\(names) \(moment)", "sparkles", now)
            }
        }
        if !makingPeace && (oldA != a.trait || oldB != b.trait) {
            let changed = [(a, oldA), (b, oldB)].compactMap { person, old in
                old == person.trait ? nil : person.name + " er blevet " + person.trait.title.lowercased() + "."
            }
            remember(pair, changed.joined(separator: " "), "leaf.fill", now)
        }
        people[left] = a
        people[right] = b
        if index == ties.count { ties.append(tie) } else { ties[index] = tie }
    }

    private func sharedActivity(_ first: Person, _ second: Person, zone: VillageZoneID, visits: Int, day: Int) -> String {
        let options: [String]
        if first.isChild || second.isChild {
            switch zone {
            case .research: options = ["tegnede et kort over landsbyen.", "byggede en bro af ispinde.", "fandt et blad med syv spidser."]
            case .video: options = ["lavede skyggeteater på væggen.", "optog en lille film om en bortløben sok.", "prøvede at få en tegning til at bevæge sig."]
            case .cafe: options = ["delte en bolle ved vinduet.", "byggede et tårn af sukkerknalder.", "fandt på en hemmelig hilsen."]
            case .sleep: options = ["læste en bog om månen.", "byggede en hule af tæpper.", "fandt på en ny slutning til en godnathistorie."]
            }
        } else {
            switch zone {
            case .research: options = ["prøvede at få en citronkerne til at spire.", "skitserede et fuglehus til haven.", "sammenlignede stjernekort ved vinduet.", "tegnede et vandhjul til åen."]
            case .video: options = ["optog lyden af springvandet til en kortfilm.", "klippede en film om landsbyens første bus.", "lavede en lille vejrudsigt.", "tog portrætter af hinanden."]
            case .cafe: options = ["delte det sidste stykke æblekage.", "prøvede at lære hinanden et kortspil.", "planlagde en picnic ved åen.", "fandt på et navn til caféens nye kage."]
            case .sleep: options = ["holdt en stille pause sammen.", "lyttede til fuglene udenfor.", "byttede yndlingsbøger.", "talte om deres mærkeligste drømme."]
            }
        }
        let offset = (first.roots.first ?? 0) + (second.roots.first ?? 0)
        return options[(day + visits / 5 + offset) % options.count]
    }

    private func learn(_ person: inout Person, from influence: Trait, points: Int) {
        let before = person.growth
        person.growth = min(100, before + points)
        if before < 50 && person.growth >= 50 && influence != .bully && influence != person.trait {
            person.trait = influence
            person.summary = "Har lært af sine naboer og er nu \(influence.title.lowercased())."
        } else if before < 100 && person.growth == 100 {
            person.summary = "Har fået erfaring nok til at lære fra sig."
        }
    }

    private mutating func settle(_ a: inout Person, _ b: inout Person, tie: inout Tie, now: Date) {
        tie.clash = false
        tie.gain(25)
        func repair(_ person: inout Person) {
            person.reconciliations += 1
            person.growth = min(100, person.growth + 6)
            person.summary = "Har lært at blive gode venner igen."
            if person.trait == .bully && person.reconciliations >= 2 {
                person.trait = .prankster
                person.summary = "Er gået fra bølle til spøgefugl efter to forsoninger."
            }
        }
        let beforeA = a.trait, beforeB = b.trait
        repair(&a)
        repair(&b)
        var result = "\(a.name) og \(b.name) har sagt undskyld og sluttet fred."
        if a.trait != beforeA { result += " \(a.name) er nu spøgefugl." }
        if b.trait != beforeB { result += " \(b.name) er nu spøgefugl." }
        remember([a.id, b.id], result, Power.mediate.symbol, now)
    }

    private mutating func welcomeChild(_ a: Person, _ b: Person, day: Int, now: Date) {
        nextNumber += 1
        let names = ["Liv", "Otto", "Ida", "Malte", "Alma", "Ebbe", "Lærke", "Aske", "Sif", "Nohr",
                     "Vilma", "Aksel", "Silje", "Viggo", "Astrid", "Bo", "Maja", "Emil", "Frida", "Elias"]
        let used = Set(people.values.map(\.name))
        let name = (0..<names.count).map { names[($0 + nextNumber) % names.count] }
            .first { !used.contains($0) } ?? "Sol \(nextNumber)"
        let trait = nextNumber.isMultiple(of: 2) ? a.trait : b.trait
        let sprite = nextNumber.isMultiple(of: 2) ? b.sprite : a.sprite
        let roots = Set(a.roots + b.roots).sorted()
        let child = Person(id: "local-life-\(nextNumber)", name: name, trait: trait, sprite: sprite,
                           isLocal: true, age: 0, generation: max(a.generation, b.generation) + 1,
                           parents: [a.id, b.id], summary: "Har arvet personlighedstrækket \(trait.title.lowercased()).",
                           roots: roots, agedThrough: day)
        people[child.id] = child
        remember([a.id, b.id, child.id], "\(a.name) og \(b.name) har fået \(name).",
                 "figure.2.and.child.holdinghands", now)
    }

    @discardableResult
    mutating func use(_ power: Power, on id: String, now: Date) -> Bool {
        guard var person = people[id] else { return false }
        switch power {
        case .encourage:
            person.growth = min(100, person.growth + 10)
            person.summary = "Har fået mod på at prøve noget nyt."
            remember([id], "\(person.name) fik et opmuntrende ord.", power.symbol, now)
        case .inspire:
            person.growth = min(100, person.growth + 5)
            person.inspiration = now
            person.summary = "Har fået en ny idé."
            remember([id], "\(person.name) fik lyst til at udforske et nyt sted.", power.symbol, now)
        case .mediate:
            let candidates = ties.indices.filter { ties[$0].clash && ties[$0].other(id) != nil }
            guard let index = candidates.min(by: { ties[$0].trust < ties[$1].trust }),
                  let otherID = ties[index].other(id), var other = people[otherID] else { return false }
            var tie = ties[index]
            settle(&person, &other, tie: &tie, now: now)
            people[otherID] = other
            ties[index] = tie
        }
        people[id] = person
        return true
    }
}


/// A checkpoint contains no remote work, chat texts, or generated game tasks.
struct VillageHouseholds: Codable, Equatable, Sendable {
    struct Place: Codable, Equatable, Sendable {
        let room: VillageZoneID
        let needs: VillageNeeds
    }
    var residents = LivingVillage()
    var places: [String: Place] = [:]
}
