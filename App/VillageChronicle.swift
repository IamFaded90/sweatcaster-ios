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
