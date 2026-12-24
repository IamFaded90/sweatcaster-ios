import Foundation

enum DayPlan {
    struct Task: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        var title: String
        var minutes = 25
        var priority = 1
        var skip = false
        var notBefore: Date?
        var reminderID: String?
        var receipt: String?
    }
    struct Draft: Codable, Identifiable, Sendable {
        var id = UUID()
        var day: Date
        var start: Date
        var end: Date
        var pause = 10
        var tasks: [Task] = []
        // Plan 5 (01C): id på den opgave, brugeren sidst rørte ved i
        // kladden, så DayPlanView kan rulle tilbage til den ved
        // genåbning. Valgfrit med standardværdi: gamle kladder uden
        // feltet afkodes stadig.
        var lastTaskID: UUID? = nil
    }
    struct Busy: Sendable { let start: Date; let end: Date; let source: String }
    struct Slot: Identifiable, Equatable, Sendable { var id: UUID { task }; let task: UUID; let start: Date; let end: Date }
    struct Result { let slots: [Slot]; let unplaced: [UUID] }
    enum Failure: LocalizedError {
        case invalid, full
        var errorDescription: String? { self == .full ? "Gem højst 14 dagsplaner med 24 opgaver hver." : "Kontrollér start/slut, opgavelængder og pauser i planen." }
    }
    struct Request: Identifiable {
        let id = UUID()
        let text: String
        let day: Date
        let tasks: [Task]
    }

    static func command(_ text: String) -> Bool { request(text) != nil }

    // Local preview, never a booking. Only lift explicit durations and their
    // source titles into the editable list. Preserve the entire original brief.
    static func request(_ text: String, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Request? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (5...1200).contains(input.count) else { return nil }
        let lower = input.lowercased()
        let start = #"^(?:(?:kan|vil|kunne) du (?:lige )?|hjælp mig (?:lige )?med at |jeg vil gerne (?:have |have dig til at )?)?(?:(?:planlæg(?:ge)?|organis[eé]r|tilrettelæg) (?:min dag|dagen|i morgen|i dag|min (?:eftermiddag|formiddag|aften))|(?:lav|lave|læg|lægge|vis|åbn|åbne|tilpas) (?:(?:mig|lige) )?(?:(?:en|min|mit) )?(?:realistisk )?(?:dagsplan|plan for (?:i morgen|i dag|min dag|dagen))|(?:find|få) plads (?:i min dag|i min dagsplan))\b"#
        guard lower.range(of: start, options: .regularExpression) != nil,
              lower.range(of: #"\b(?:ikke|send|aflys|slet|book|overmorgen|mandag|tirsdag|onsdag|torsdag|fredag|lørdag|søndag|næste uge)\b"#, options: .regularExpression) == nil else { return nil }
        let ahead = lower.range(of: #"\bi ?morgen\b"#, options: .regularExpression) == nil ? 0 : 1
        guard let day = calendar.date(byAdding: .day, value: ahead, to: calendar.startOfDay(for: now)) else { return nil }
        let parts = input.replacingOccurrences(of: #"(?i)\s+og\s+(?=\d+ *min)"#, with: ",", options: .regularExpression)
            .components(separatedBy: CharacterSet(charactersIn: ",;\n"))
        var tasks: [Task] = []
        for part in parts.prefix(24) {
            guard let match = part.range(of: #"(?i)\b\d{1,3}\s*min(?:ut(?:ter)?)?\.?\s+"#, options: .regularExpression),
                  let count = Int(part[match].filter(\.isNumber)), (5...240).contains(count) else { continue }
            let title = String(part[match.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " .?!"))
            guard (1...140).contains(title.count), !title.lowercased().hasPrefix("pause"),
                  !title.contains(where: \.isNumber) else { continue }
            tasks.append(.init(title: title, minutes: count))
        }
        return Request(text: input, day: day, tasks: tasks)
    }

    static func adding(_ request: Request, to draft: Draft, calendar: Calendar) -> Draft {
        guard calendar.isDate(request.day, inSameDayAs: draft.day) else { return draft }
        var result = draft
        for task in request.tasks where result.tasks.count < 24 {
            if !result.tasks.contains(where: { $0.title.caseInsensitiveCompare(task.title) == .orderedSame }) {
                result.tasks.append(task)
            }
        }
        return result
    }

    /// Keep a stored draft and its receipts bound to the original day.
    static func moved(_ draft: Draft, to day: Date, calendar: Calendar) -> Draft {
        let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: draft.day), to: calendar.startOfDay(for: day)).day ?? 0
        guard offset != 0 else { return draft }
        func shift(_ date: Date) -> Date { calendar.date(byAdding: .day, value: offset, to: date) ?? date }
        var result = Draft(day: day, start: shift(draft.start), end: shift(draft.end), pause: draft.pause)
        result.tasks = draft.tasks.filter { $0.receipt == nil }.map { item in
            var copy = item
            copy.id = UUID()
            copy.notBefore = item.notBefore.map(shift)
            return copy
        }
        return result
    }

    // Keep unsaved edits within this presentation only. Looking at another
    // day must never save a plan, copy its tasks or retarget a receipt.
    struct Browsing {
        private var byDay: [Date: Draft] = [:]
        mutating func select(_ day: Date, current: Draft, saved: [Draft], calendar: Calendar) -> Draft {
            let key = calendar.startOfDay(for: day)
            if calendar.isDate(day, inSameDayAs: current.day) { return current }
            if !current.tasks.isEmpty || saved.contains(where: { $0.id == current.id }) {
                byDay[calendar.startOfDay(for: current.day)] = current
            } else {
                byDay.removeValue(forKey: calendar.startOfDay(for: current.day))
            }
            if let prior = byDay[key] ?? saved.first(where: { calendar.isDate($0.day, inSameDayAs: day) }) { return prior }
            var clean = current
            clean.tasks.removeAll()
            return DayPlan.moved(clean, to: key, calendar: calendar)
        }
        mutating func forget(_ id: UUID) { byDay = byDay.filter { $0.value.id != id } }
    }

    enum EditIssue: LocalizedError {
        case target, syntax
        var errorDescription: String? {
            switch self {
            case .target: "Vælg én entydig opgave, som endnu ikke er booket."
            case .syntax: "Skriv opgavens navn og fx »først«, »sidst« eller »10 minutter kortere«. Du kan også angive pausen."
            }
        }
    }
    static func edit(_ text: String, draft: Draft, calendar: Calendar = .autoupdatingCurrent) throws -> Draft {
        let normalized = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " ?.!"))
        guard (1...250).contains(normalized.count), !normalized.split(separator: " ").contains("ikke") else { throw EditIssue.syntax }
        func fields(_ pattern: String) -> [String]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let hit = re.firstMatch(in: normalized, range: NSRange(normalized.startIndex..., in: normalized)) else { return nil }
            return (1..<hit.numberOfRanges).map { index in
                Range(hit.range(at: index), in: normalized).map { String(normalized[$0]) } ?? ""
            }
        }
        func target(_ name: String) throws -> Int {
            let matches = draft.tasks.indices.filter { draft.tasks[$0].title.lowercased() == name }
            guard matches.count == 1, let i = matches.first, draft.tasks[i].receipt == nil else { throw EditIssue.target }
            return i
        }
        var result = draft
        if let order = fields(#"^(.+?) (først|sidst)(?:(?:,? og |, )(.+?) (først|sidst))?$"#) {
            // Resolve every reference before applying either change. A missing,
            // repeated or booked task must leave the entire draft intact.
            func entry(_ phrase: String) throws -> Task {
                let exact = draft.tasks.contains { $0.title.lowercased() == phrase }
                let name = exact ? phrase : phrase.replacingOccurrences(
                    of: #"^(?:læg|sæt|flyt|placer) "#, with: "", options: .regularExpression)
                let task = draft.tasks[try target(name)]
                guard !task.skip else { throw EditIssue.target }
                return task
            }
            let a = try entry(order[0])
            var moves = [(a, order[1])]
            if !order[2].isEmpty {
                let b = try entry(order[2])
                guard a.id != b.id, order[1] != order[3] else { throw EditIssue.target }
                moves.append((b, order[3]))
            }
            for (var item, position) in moves {
                result.tasks.removeAll { $0.id == item.id }
                item.priority = position == "først" ? 3 : 0
                if position == "først" { result.tasks.insert(item, at: 0) }
                else { result.tasks.append(item) }
            }
        } else if let m = fields(#"^(?:giv mig |sæt )?(\d{1,2})\s*min(?:utters|utter)?\.? pause(?: mellem opgaverne)?$"#), let n = Int(m[0]), n <= 60 {
            result.pause = n
        } else if let m = fields(#"^gør (.+?) (\d{1,3})\s*min(?:utter)?\.? (kortere|længere)$"#), let n = Int(m[1]), n > 0 {
            let i = try target(m[0])
            result.tasks[i].minutes += m[2] == "kortere" ? -n : n
        } else if let m = fields(#"^flyt (.+?) (?:til )?(?:efter )?(?:kl\.? *)?(\d{1,2})(?:[:.](\d{2}))?$"#),
                  let h = Int(m[1]), let minute = Int(m[2].isEmpty ? "0" : m[2]), h < 24, minute < 60,
                  let time = calendar.date(bySettingHour: h, minute: minute, second: 0, of: draft.day),
                  calendar.isDate(time, inSameDayAs: draft.day), calendar.component(.hour, from: time) == h {
            result.tasks[try target(m[0])].notBefore = time
        } else if let m = fields(#"^spring (.+?) over$"#) {
            result.tasks[try target(m[0])].skip = true
        } else { throw EditIssue.syntax }
        _ = try arrange(result, busy: [])
        return result
    }
    static func arrange(_ draft: Draft, busy: [Busy]) throws -> Result {
        guard draft.start.timeIntervalSince1970.isFinite, draft.end.timeIntervalSince1970.isFinite,
              draft.end > draft.start, draft.end.timeIntervalSince(draft.start) <= 86_400,
              (0...60).contains(draft.pause), draft.tasks.count <= 24,
              Set(draft.tasks.map(\.id)).count == draft.tasks.count,
              draft.tasks.allSatisfy({ (5...240).contains($0.minutes) && (0...3).contains($0.priority) && (1...240).contains($0.title.count) && ($0.notBefore?.timeIntervalSince1970.isFinite ?? true) }) else { throw Failure.invalid }
        let pause = Double(draft.pause * 60)
        var occupied = busy.filter { $0.start.timeIntervalSince1970.isFinite && $0.end.timeIntervalSince1970.isFinite && $0.end > $0.start && $0.end > draft.start && $0.start < draft.end }
            .map { (max(draft.start, $0.start.addingTimeInterval(-pause)), min(draft.end, $0.end.addingTimeInterval(pause))) }
        let tasks = draft.tasks.enumerated().filter { !$0.element.skip && $0.element.receipt == nil }.sorted { a, b in
            a.element.priority == b.element.priority ? a.offset < b.offset : a.element.priority > b.element.priority
        }.map(\.element)
        var slots: [Slot] = [], unplaced: [UUID] = []
        for task in tasks {
            var candidate = max(draft.start, task.notBefore ?? draft.start)
            let length = Double(task.minutes * 60)
            for interval in occupied.sorted(by: { $0.0 < $1.0 }) {
                if candidate.addingTimeInterval(length) <= interval.0 { break }
                if candidate < interval.1 { candidate = interval.1 }
            }
            guard candidate.addingTimeInterval(length) <= draft.end else { unplaced.append(task.id); continue }
            let slot = Slot(task: task.id, start: candidate, end: candidate.addingTimeInterval(length)); slots.append(slot)
            occupied.append((candidate.addingTimeInterval(-pause), slot.end.addingTimeInterval(pause)))
        }
        return Result(slots: slots.sorted { $0.start < $1.start }, unplaced: unplaced)
    }
    struct Store {
        let botID: UUID
        var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FadedAI/DayPlans", isDirectory: true)
        private var file: URL { root.appendingPathComponent(botID.uuidString.lowercased() + ".json") }
        func load() throws -> [Draft] {
            guard FileManager.default.fileExists(atPath: file.path) else { return [] }
            guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 500_000 else { throw Failure.full }
            let list = try JSONDecoder().decode([Draft].self, from: Data(contentsOf: file)); guard list.count <= 14 else { throw Failure.full }; return list
        }
        func save(_ draft: Draft) throws {
            _ = try arrange(draft, busy: [])
            var list = try load(); list.removeAll { $0.id == draft.id }; guard list.count < 14 else { throw Failure.full }; list.insert(draft, at: 0)
            try write(list)
        }
        func remove(_ id: UUID) throws { try write(load().filter { $0.id != id }) }
        private func write(_ list: [Draft]) throws {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let bytes = try JSONEncoder().encode(list); guard bytes.count <= 500_000 else { throw Failure.full }
            try bytes.write(to: file, options: [.atomic, .completeFileProtection])
        }
    }
}
