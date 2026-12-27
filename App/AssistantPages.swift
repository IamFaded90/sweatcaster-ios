import Foundation

struct AssistantPage: Identifiable, Codable, Equatable, Sendable {
    static let mineBilfundID = "mine-bilfund"
    static let mineBilfundDemoID = "mine-bilfund-demo"
    static let mineBilfundPrompt = """
    Søg efter aktuelle brugte biler i Nordjylland til 60.000–70.000 kr. Poloen er brugerens nuværende bil, som ønskes brugt til indbytning. Kontrollér pris og generelle indbytningsvilkår på hver forhandlers egen side, og angiv de præcise kildelinks. Markér, hvis indbytning af den konkrete Polo eller en pris endnu er ubekræftet. Kontakt ingen og foretag intet køb.
    """

    enum Trend: String, Codable, Sendable { case up, down, neutral }
    enum ChartType: String, Codable, Sendable { case line, bar, pie, progress }
    enum RunState: String, Codable, Sendable { case running, completed, failed, interrupted }

    struct KPI: Codable, Equatable, Sendable {
        var label: String
        var value: String
        var target: String? = nil
        var delta: String? = nil
        var trend: Trend = .neutral

        private enum CodingKeys: String, CodingKey { case label, value, target, delta, trend }

        init(label: String, value: String, target: String? = nil, delta: String? = nil, trend: Trend = .neutral) {
            self.label = label; self.value = value; self.target = target; self.delta = delta; self.trend = trend
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            label = try fields.decode(String.self, forKey: .label)
            value = try fields.decode(String.self, forKey: .value)
            target = try fields.decodeIfPresent(String.self, forKey: .target)
            delta = try fields.decodeIfPresent(String.self, forKey: .delta)
            trend = try fields.decodeIfPresent(Trend.self, forKey: .trend) ?? .neutral
        }
    }

    struct Dataset: Codable, Equatable, Sendable {
        var label: String
        var values: [Double?]
    }
    struct Chart: Identifiable, Codable, Equatable, Sendable {
        var id: String
        var title: String
        var type: ChartType
        var labels: [String]
        var datasets: [Dataset]
    }
    struct Table: Codable, Equatable, Sendable {
        var title: String
        var columns: [String]
        var rows: [[String]]

        struct Sort: Equatable {
            let column: Int
            let heading: String
            var descending = false
        }

        /// Preserve original indices for favorites. Unknown prices always come last.
        func ordered(_ indices: [Int], by order: Sort?) -> [Int] {
            guard let order, columns.indices.contains(order.column), columns[order.column] == order.heading else { return indices }
            let isPrice = order.heading.localizedStandardContains("pris")
            let keys = indices.map { index -> (index: Int, text: String, amount: Double?) in
                let row = rows[index]
                let cell = row.indices.contains(order.column) ? row[order.column] : ""
                return (index, cell, isPrice ? AssistantPage.danishPrice(cell) : nil)
            }
            return keys.sorted { a, b in
                if isPrice {
                    if let lhs = a.amount, let rhs = b.amount {
                        if lhs == rhs { return a.index < b.index }
                        return order.descending ? lhs > rhs : lhs < rhs
                    }
                    if a.amount != nil || b.amount != nil { return a.amount != nil }
                    return a.index < b.index
                }
                if a.text.isEmpty != b.text.isEmpty { return b.text.isEmpty }
                let result = a.text.localizedStandardCompare(b.text)
                if result == .orderedSame { return a.index < b.index }
                return result == (order.descending ? .orderedDescending : .orderedAscending)
            }.map(\.index)
        }
    }
    struct CollectionLayout: Codable, Equatable, Sendable {
        enum Style: String, Codable, Sendable { case pixel, simple }
        enum Scope: String, Codable, Sendable { case pokemon, all }
        let style: Style
        let scope: Scope
    }
    struct Content: Codable, Equatable, Sendable {
        var collection: CollectionLayout? = nil
        var summary: String
        var kpis: [KPI] = []
        var charts: [Chart] = []
        var tables: [Table] = []

        private enum CodingKeys: String, CodingKey { case summary, kpis, charts, tables, collection }

        init(summary: String, kpis: [KPI] = [], charts: [Chart] = [], tables: [Table] = []) {
            self.summary = summary; self.kpis = kpis; self.charts = charts; self.tables = tables
        }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            collection = try fields.decodeIfPresent(CollectionLayout.self, forKey: .collection)
            summary = try fields.decode(String.self, forKey: .summary)
            kpis = try fields.decodeIfPresent([KPI].self, forKey: .kpis) ?? []
            charts = try fields.decodeIfPresent([Chart].self, forKey: .charts) ?? []
            tables = try fields.decodeIfPresent([Table].self, forKey: .tables) ?? []
        }
    }
    struct Snapshot: Codable, Equatable, Sendable {
        let timestamp: Date
        let version: Int
        let summary: String
        let kpis: [KPI]
        // 09C (Plan 5): det fulde indhold gemmes med snapshotet, så en
        // version kan gendannes. Feltet er bevidst valgfrit: journals fra
        // før Plan 5 har det ikke, og de skal stadig kunne afkodes — de
        // gamle snapshots kan bare ikke gendannes (kun resuméet er bevaret).
        var content: Content? = nil
    }

    /// One local comparison for the last accepted content change. The agent
    /// receives the current content only. Schedule edits do not move this pair.
    struct Comparison: Codable, Equatable, Sendable {
        struct Value: Codable, Equatable, Sendable {
            let label: String
            let before: String?
            let after: String?
        }
        struct Row: Codable, Equatable, Sendable {
            enum Kind: String, Codable, Sendable { case added, changed, absent }
            let source: String
            let title: String
            let kind: Kind
            let changes: [Value]
        }
        let beforeVersion: Int
        let afterVersion: Int
        let metrics: [Value]
        let rows: [Row]
        let partial: Bool

        private struct Entry {
            let title: String
            let fields: [String: String]
        }

        static func compare(_ before: Content, _ after: Content, version: Int) -> Self {
            var partial = false
            func fields(_ values: [(String, String)]) -> [String: String] {
                var result: [String: String] = [:]
                var seen = Set<String>()
                for (label, value) in values {
                    let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty, seen.insert(name).inserted else {
                        partial = true
                        result[name] = nil
                        continue
                    }
                    result[name] = value
                }
                return result
            }
            func differences(_ left: [String: String], _ right: [String: String]) -> [Value] {
                Set(left.keys).union(right.keys).sorted().compactMap { key in
                    guard left[key] != right[key] else { return nil }
                    if key.localizedStandardContains("pris"),
                       let a = left[key].flatMap(AssistantPage.danishPrice),
                       let b = right[key].flatMap(AssistantPage.danishPrice), a == b { return nil }
                    return Value(label: key, before: left[key], after: right[key])
                }
            }
            // Ambiguous labels/links must not create spurious additions or removals.
            let oldMetrics = fields(before.kpis.map { ($0.label, $0.value) })
            let newMetrics = fields(after.kpis.map { ($0.label, $0.value) })
            let metrics = partial ? [] : differences(oldMetrics, newMetrics)
            var ambiguous = Set<String>()
            func entries(_ content: Content) -> [String: Entry] {
                var result: [String: Entry] = [:]
                for table in content.tables {
                    for row in table.rows {
                        let links = row.compactMap { AssistantWatchRequest.url($0)?.absoluteString }
                        guard links.count == 1, let key = links.first, result[key] == nil else {
                            ambiguous.formUnion(links)
                            partial = true
                            continue
                        }
                        let cells = zip(table.columns, row).filter { AssistantWatchRequest.url($0.1) == nil }
                        let values = fields(cells)
                        guard values.count == cells.count else {
                            ambiguous.insert(key)
                            continue
                        }
                        result[key] = Entry(title: String((cells.first?.1 ?? "Kilde").prefix(120)), fields: values)
                    }
                }
                return result
            }
            let old = entries(before), new = entries(after)
            var rows: [Row] = []
            var remainingBytes = 24_000
            for key in Set(old.keys).union(new.keys).subtracting(ambiguous).sorted() {
                let a = old[key], b = new[key]
                guard let entry = b ?? a else { continue }
                let kind: Row.Kind = a == nil ? .added : b == nil ? .absent : .changed
                let changes = kind == .changed ? differences(a?.fields ?? [:], b?.fields ?? [:]) : []
                guard kind != .changed || !changes.isEmpty else { continue }
                let row = Row(source: key, title: entry.title, kind: kind, changes: changes)
                guard rows.count < 40, let bytes = try? JSONEncoder().encode(row).count, bytes <= remainingBytes else {
                    partial = true
                    break
                }
                rows.append(row)
                remainingBytes -= bytes
            }
            return Self(beforeVersion: version, afterVersion: version + 1, metrics: metrics, rows: rows, partial: partial)
        }
    }

    static func danishPrice(_ text: String) -> Double? {
        let raw = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.range(of: #"^(?:dkk\s*)?(?:[0-9]+|[0-9]{1,3}(?:[.\s][0-9]{3})+)(?:,[0-9]{2})?\s*(?:kr\.?|dkk)?$"#,
                        options: .regularExpression) != nil else { return nil }
        let number = raw.filter { $0.isASCII && ($0.isNumber || $0 == ",") }.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(number), value.isFinite else { return nil }
        return value
    }
    struct Schedule: Codable, Equatable, Sendable {
        static let allowedMinutes = 15...43_200
        var enabled = true
        var intervalMinutes: Int
        var updatePrompt: String
        var lastRunAt: Date? = nil
        var clock: Clock? = nil

        struct Clock: Codable, Equatable, Sendable {
            var hour: Int
            var minute: Int
            var weekdaysOnly: Bool
            var timeZoneID: String

            var valid: Bool {
                (0...23).contains(hour) && (0...59).contains(minute) && TimeZone(identifier: timeZoneID) != nil
            }

            // Adapted from Kilde/SelectedResources.swift AgentSchedule.next:
            // test actual UTC offsets against each intended local wall time.
            // Unlike cron, run a repeated local time only once per day.
            func next(after anchor: Date) -> Date? {
                guard valid, let timeZone = TimeZone(identifier: timeZoneID) else { return nil }
                var utc = Calendar(identifier: .gregorian)
                utc.timeZone = .gmt
                let wallTime = anchor.addingTimeInterval(Double(timeZone.secondsFromGMT(for: anchor)))
                let start = utc.startOfDay(for: wallTime)
                for dayOffset in 0...7 {
                    let day = start.addingTimeInterval(Double(dayOffset * 86_400))
                    let weekday = utc.component(.weekday, from: day)
                    if weekdaysOnly && !(2...6).contains(weekday) { continue }
                    let local = day.addingTimeInterval(Double(hour * 3_600 + minute * 60))
                    let offsets = Set([-18, 0, 18].map {
                        timeZone.secondsFromGMT(for: local.addingTimeInterval(Double($0 * 3_600)))
                    })
                    let first = offsets.compactMap { offset -> Date? in
                        let candidate = local.addingTimeInterval(-Double(offset))
                        return timeZone.secondsFromGMT(for: candidate) == offset ? candidate : nil
                    }.min()
                    if let first, first > anchor { return first }
                }
                return nil
            }

            var label: String {
                (weekdaysOnly ? "Hverdage" : "Dagligt") + String(format: " kl. %02d.%02d", hour, minute)
            }
        }

        /// The editor previews the same cadence as the worker. An attempted refresh
        /// advances the interval even if it fails, so a failed source cannot spin.
        func nextRunAt(since savedAt: Date) -> Date? {
            guard enabled, Self.allowedMinutes.contains(intervalMinutes) else { return nil }
            let anchor = lastRunAt ?? savedAt
            if let clock { return clock.next(after: anchor) }
            return anchor.addingTimeInterval(TimeInterval(intervalMinutes) * 60)
        }
    }
    struct Run: Identifiable, Codable, Equatable, Sendable {
        let id: UUID
        let startedAt: Date
        var finishedAt: Date? = nil
        var state: RunState
        var message: String? = nil
    }
    struct Favorite: Identifiable, Codable, Equatable, Sendable {
        var url: URL
        var title: String
        var id: String { url.absoluteString }
    }

    /// Local annotations stay outside Content, which is the payload shared with
    /// the agent and scheduled refresh. A dealer policy is never a Polo quote.
    struct CarListing: Equatable, Codable, Sendable {
        let source: String
        let title: String
        let priceOere: Int

        static func amount(_ value: String) -> Int? {
            guard let price = AssistantPage.danishPrice(value), (0...99_999_999).contains(price) else { return nil }
            return Int((price * 100).rounded())
        }

        static func entries(in content: Content) -> [Self] {
            var listings: [Self] = []
            var seen = Set<String>(), ambiguous = Set<String>()
            for table in content.tables {
                let columns = table.columns.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                guard columns == ["bil", "pris", "sted", "indbytning", "kilde"] else { continue }
                for row in table.rows where row.count == columns.count {
                    guard let source = AssistantWatchRequest.url(row[4])?.absoluteString else { continue }
                    guard seen.insert(source).inserted else { ambiguous.insert(source); continue }
                    let name = row[0].trimmingCharacters(in: .whitespacesAndNewlines)
                    guard (1...160).contains(name.count), let price = amount(row[1]), price > 0 else { continue }
                    listings.append(Self(source: source, title: name, priceOere: price))
                }
            }
            return listings.filter { !ambiguous.contains($0.source) }
        }
    }

    struct CarCheck: Codable, Equatable, Sendable {
        let date: Date
        let repeated: Set<String>

        enum State { case new, checkedAgain, old }
        func state(for listing: CarListing, now: Date = .now) -> State {
            guard now.timeIntervalSince(date) < 7 * 86_400 else { return .old }
            return repeated.contains(listing.source) ? .checkedAgain : .new
        }
    }

    struct PoloOffer: Identifiable, Codable, Equatable, Sendable {
        let listing: CarListing
        let reference: String
        let offeredAt: Date
        let amountOere: Int
        let extraFeeOere: Int?
        var id: String { listing.source }
        var requiresReconfirmation = false

        /// A blank fee is unknown. Only an explicit zero means no extra fee.
        var differenceOere: Int { listing.priceOere - amountOere }
        var totalOere: Int? { extraFeeOere.map { differenceOere + $0 } }

        var valid: Bool {
            let range = 0...9_999_999_900
            return (1...160).contains(reference.trimmingCharacters(in: .whitespacesAndNewlines).count) &&
                !reference.contains(where: \.isNewline) && offeredAt.timeIntervalSince1970 >= 0 &&
                amountOere > 0 && range.contains(amountOere) && extraFeeOere.map(range.contains) != false
        }
    }

    let id: String
    let owner: UUID
    let title: String
    let createdAt: Date
    var updatedAt: Date
    var version: Int
    var content: Content
    var history: [Snapshot] = []
    var comparison: Comparison? = nil
    var schedule: Schedule? = nil
    var runs: [Run] = []
    var favorites: [Favorite] = []
    var carCheck: CarCheck? = nil
    var poloOffers: [PoloOffer]? = nil
    var carListings: [CarListing] {
        id == Self.mineBilfundID && !isDemo ? CarListing.entries(in: content) : []
    }
    func activeOffer(for listing: CarListing) -> PoloOffer? {
        (poloOffers ?? []).first { !$0.requiresReconfirmation && $0.listing == listing && carListings.contains(listing) }
    }
    var refreshPrompt: String? = nil
    var isDemo = false
    private(set) var instanceId = UUID()
    var instanceID: UUID { instanceId }

    var snapshot: Snapshot { Snapshot(timestamp: updatedAt, version: version, summary: content.summary, kpis: content.kpis, content: content) }

    var nextRunAt: Date? { schedule?.nextRunAt(since: updatedAt) }

    /// Editing the schedule changes updatedAt. Only a completed refresh establishes
    /// a successful run. Journal order also resolves retries in the same second.
    var lastSuccessfulRunAt: Date? { runs.last { $0.state == .completed }?.finishedAt }
    var lastRefreshProblem: Run? {
        guard let run = runs.last, run.state == .failed || run.state == .interrupted else { return nil }
        return run
    }
    var canRefresh: Bool {
        !isDemo && !(schedule?.updatePrompt ?? refreshPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func slug(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "da_DK"))
            .lowercased()
            .split(whereSeparator: { !$0.isASCII || (!$0.isLetter && !$0.isNumber) })
            .joined(separator: "-")
    }
}

extension Notification.Name {
    static let assistantPagesChanged = Self("FadedAI.AssistantPagesChanged")
}

/// Serialized local journal. Each accepted update preserves the previous data version.
/// Project-owned IDs are stored in the journal and never become filesystem paths.
actor AssistantPageStore {
    static let shared = AssistantPageStore()
    static let defaultFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FadedAI/Assistant/pages.json")

    enum Failure: LocalizedError {
        case missing, duplicate, stale, invalid, tooLarge, full, interrupted, readOnly, unrestorable

        var errorDescription: String? {
            switch self {
            case .missing: "Siden findes ikke i dette arbejdsrum."
            case .unrestorable: "Kun resumé er bevaret for denne version — den kan ikke gendannes."
            case .duplicate: "Der findes allerede en side med dette navn eller id. Åbn den eksisterende side."
            case .stale: "Siden blev ændret. Hent dens seneste version, og prøv igen."
            case .invalid: "Sidens felter, datagrænser eller opdateringsplan er ugyldige."
            case .tooLarge: "Siden er for stor til agentens værktøj. Gør tabeller og grafer kortere, og prøv igen."
            case .full: "Pages-lageret er fyldt. Du kan frigøre plads ved at slette en side."
            case .interrupted: "Kørslen findes ikke længere som aktiv på denne side."
            case .readOnly: "Demosiden indeholder fiktive data. Opret den rigtige side til opdateringer."
            }
        }
    }

    struct Claim: Sendable {
        let page: AssistantPage
        let runID: UUID
    }

    private struct Operation: Codable, Equatable {
        enum Kind: String, Codable { case create, update, schedule }
        let id: UUID
        let owner: UUID
        let pageId: String
        let instanceId: UUID
        let kind: Kind
    }
    private struct Journal: Codable {
        var pages: [AssistantPage] = []
        var operations: [Operation] = []
    }

    private let file: URL
    private var cached: Journal?
    private static let maximumFileBytes = 16_000_000

    init(file: URL = AssistantPageStore.defaultFile) {
        self.file = file
    }

    func list(owner: UUID) throws -> [AssistantPage] {
        try load().pages.filter { $0.owner == owner }.sorted {
            if $0.updatedAt == $1.updatedAt { return $0.id < $1.id }
            return $0.updatedAt > $1.updatedAt
        }
    }

    func get(id: String, owner: UUID) throws -> AssistantPage {
        let journal = try load()
        return journal.pages[try index(of: id, owner: owner, in: journal)]
    }

    @discardableResult
    func create(id: String, owner: UUID, title: String, content: AssistantPage.Content,
                refreshPrompt: String? = nil, operationID: UUID? = nil, now: Date = .now) throws -> AssistantPage {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id == AssistantPage.slug(id), (1...80).contains(id.count), id != AssistantPage.mineBilfundDemoID,
              (1...120).contains(name.count), name.utf8.count <= 480, Self.validPrompt(refreshPrompt) else { throw Failure.invalid }
        var journal = try load()
        if let page = try replay(operationID, owner: owner, pageId: id, kind: .create, in: journal) { return page }
        guard !journal.pages.contains(where: {
            $0.owner == owner && ($0.id == id || AssistantPage.slug($0.title) == AssistantPage.slug(name))
        }) else { throw Failure.duplicate }
        guard journal.pages.lazy.filter({ $0.owner == owner }).count < 60 else { throw Failure.full }
        try Self.validate(content)
        var page = AssistantPage(id: id, owner: owner, title: name, createdAt: now, updatedAt: now,
                                 version: 1, content: content, refreshPrompt: refreshPrompt)
        if !page.carListings.isEmpty { page.carCheck = .init(date: now, repeated: []) }
        journal.pages.append(page)
        record(operationID, page: page, kind: .create, in: &journal)
        try save(journal)
        return page
    }

    @discardableResult
    func update(id: String, owner: UUID, expectedVersion: Int, content: AssistantPage.Content,
                expectedInstanceID: UUID? = nil, operationID: UUID? = nil, now: Date = .now) throws -> AssistantPage {
        var journal = try load()
        if let page = try replay(operationID, owner: owner, pageId: id, kind: .update, in: journal) { return page }
        let position = try editableIndex(id: id, owner: owner, version: expectedVersion, instance: expectedInstanceID, in: journal)
        try Self.validate(content)
        let previous = journal.pages[position]
        if previous.content.collection != nil && content.collection == nil { throw Failure.invalid }
        if content.collection != nil && (previous.schedule?.enabled == true || previous.refreshPrompt != nil) { throw Failure.invalid }
        Self.replaceContent(&journal.pages[position], with: content, now: now)
        let page = journal.pages[position]
        record(operationID, page: page, kind: .update, in: &journal)
        try save(journal)
        return journal.pages[position]
    }

    /// 09C (Plan 5): gendan en tidligere version som en NY version.
    /// Indholdet hentes fra historikkens snapshot og skrives gennem den
    /// eksisterende update-sti, så gendannelsen selv får en historikpost,
    /// en sammenligning og et versionsnummer — intet overskrives tavst.
    /// Snapshots uden gemt indhold (fra før Plan 5) afvises ærligt.
    @discardableResult
    func restore(id: String, owner: UUID, version: Int, now: Date = .now) throws -> AssistantPage {
        let page = try get(id: id, owner: owner)
        guard let snapshot = page.history.first(where: { $0.version == version }),
              let content = snapshot.content else { throw Failure.unrestorable }
        return try update(id: id, owner: owner, expectedVersion: page.version, content: content,
                          expectedInstanceID: page.instanceID, now: now)
    }

    func delete(id: String, owner: UUID, expectedVersion: Int, expectedInstanceID: UUID? = nil) throws {
        var journal = try load()
        let position = try index(of: id, owner: owner, in: journal)
        let page = journal.pages[position]
        guard page.version == expectedVersion, expectedInstanceID == nil || page.instanceID == expectedInstanceID else {
            throw Failure.stale
        }
        journal.pages.remove(at: position)
        // A call receipt holds only IDs. Keeping it prevents a recovered create call from restoring a deleted page.
        try save(journal)
        Task { try? await PageCollectionFiles.shared.remove(page.instanceID) }
    }

    @discardableResult
    func clearComparison(id: String, owner: UUID, expectedVersion: Int, expectedInstanceID: UUID) throws -> AssistantPage {
        var journal = try load()
        let position = try editableIndex(id: id, owner: owner, version: expectedVersion, instance: expectedInstanceID, in: journal)
        journal.pages[position].comparison = nil
        try save(journal)
        return journal.pages[position]
    }

    /// Called only by the confirmation form. Compare the old offer as well as
    /// the page version so two open sheets cannot overwrite each other's edits.
    @discardableResult
    func setPoloOffer(owner: UUID, expectedVersion: Int, expectedInstanceID: UUID,
                      previous: AssistantPage.PoloOffer?, offer: AssistantPage.PoloOffer?,
                      now: Date = .now) throws -> AssistantPage {
        var journal = try load()
        let index = try editableIndex(id: AssistantPage.mineBilfundID, owner: owner, version: expectedVersion,
                                      instance: expectedInstanceID, in: journal)
        var page = journal.pages[index]
        var values = page.poloOffers ?? []
        guard let source = offer?.id ?? previous?.id,
              values.first(where: { $0.id == source }) == previous,
              previous == nil || previous?.id == source else { throw Failure.stale }
        values.removeAll { $0.id == source }
        if let offer {
            guard offer.valid, offer.offeredAt <= now, !offer.requiresReconfirmation,
                  page.carListings.contains(offer.listing) else { throw Failure.invalid }
            guard values.count < 150 else { throw Failure.full }
            values.append(offer)
        }
        // Like favorites, a private annotation is not a new source check.
        page.poloOffers = values.isEmpty ? nil : values
        journal.pages[index] = page
        try save(journal)
        return page
    }

    @discardableResult
    func setFavorite(id: String, owner: UUID, favorite: AssistantPage.Favorite, selected: Bool,
                     expectedInstanceID: UUID? = nil) throws -> AssistantPage {
        var journal = try load()
        let position = try index(of: id, owner: owner, in: journal)
        guard Self.validPublicURL(favorite.url), (1...160).contains(favorite.title.count) else { throw Failure.invalid }
        if let expectedInstanceID, journal.pages[position].instanceID != expectedInstanceID { throw Failure.stale }
        let before = journal.pages[position].favorites
        var entries = before.filter { $0.id != favorite.id }
        if selected {
            guard entries.count < 150 else { throw Failure.full }
            entries.append(favorite)
        }
        guard entries != before else { return journal.pages[position] }
        journal.pages[position].favorites = entries
        try save(journal)
        return journal.pages[position]
    }

    @discardableResult
    func setSchedule(id: String, owner: UUID, expectedVersion: Int, schedule: AssistantPage.Schedule?,
                     expectedInstanceID: UUID? = nil, operationID: UUID? = nil, now: Date = .now) throws -> AssistantPage {
        var journal = try load()
        if let page = try replay(operationID, owner: owner, pageId: id, kind: .schedule, in: journal) { return page }
        let position = try editableIndex(id: id, owner: owner, version: expectedVersion, instance: expectedInstanceID, in: journal)
        var next = schedule
        if let next {
            guard AssistantPage.Schedule.allowedMinutes.contains(next.intervalMinutes),
                  next.clock?.valid != false, Self.validPrompt(next.updatePrompt) else { throw Failure.invalid }
        }
        let previous = journal.pages[position].schedule
        let lastRun = next?.clock == previous?.clock ? previous?.lastRunAt : nil
        next?.lastRunAt = lastRun
        journal.pages[position].history.append(journal.pages[position].snapshot)
        journal.pages[position].schedule = next
        journal.pages[position].updatedAt = now
        journal.pages[position].version += 1
        let page = journal.pages[position]
        record(operationID, page: page, kind: .schedule, in: &journal)
        try save(journal)
        return journal.pages[position]
    }

    func due(now: Date = .now) throws -> [AssistantPage] {
        try load().pages.filter {
            !$0.isDemo && !$0.runs.contains { $0.state == .running } && ($0.nextRunAt.map { $0 <= now } ?? false)
        }.sorted { ($0.nextRunAt ?? .distantFuture) < ($1.nextRunAt ?? .distantFuture) }
    }

    func claim(id: String, owner: UUID, scheduled: Bool, now: Date = .now, expectedInstanceID: UUID? = nil) throws -> Claim? {
        var journal = try load()
        let position = try index(of: id, owner: owner, in: journal)
        let current = journal.pages[position]
        if let expectedInstanceID, current.instanceID != expectedInstanceID { throw Failure.stale }
        guard !current.isDemo else { throw Failure.readOnly }
        guard !current.runs.contains(where: { $0.state == .running }) else { return nil }
        if scheduled, !(current.nextRunAt.map { $0 <= now } ?? false) { return nil }
        let runID = UUID()
        journal.pages[position].runs = Array(current.runs.suffix(99))
        journal.pages[position].runs.append(.init(id: runID, startedAt: now, state: .running))
        journal.pages[position].schedule?.lastRunAt = now
        try save(journal)
        return Claim(page: journal.pages[position], runID: runID)
    }

    /// The reported update and completion are committed together. Failed or stale results leave the page intact.
    @discardableResult
    func finish(_ claim: Claim, content: AssistantPage.Content?, message: String, now: Date = .now) throws -> AssistantPage {
        var journal = try load()
        let position = try index(of: claim.page.id, owner: claim.page.owner, in: journal)
        var page = journal.pages[position]
        guard let run = page.runs.firstIndex(where: { $0.id == claim.runID && $0.state == .running }) else {
            throw Failure.interrupted
        }
        let unchanged = page.version == claim.page.version
        var status = unchanged ? message : "Siden er ændret under kørslen. Kør opdateringen igen."
        var complete = false
        if let content, unchanged {
            do {
                try Self.validate(content)
                Self.replaceContent(&page, with: content, now: now)
                complete = true
            } catch {
                status = error.localizedDescription
            }
        }
        page.runs[run].finishedAt = now
        page.runs[run].state = complete ? .completed : .failed
        page.runs[run].message = String(status.prefix(900))
        journal.pages[position] = page
        try save(journal)
        return page
    }

    @discardableResult
    func createMineBilfund(owner: UUID, now: Date = .now) throws -> AssistantPage {
        let id = AssistantPage.mineBilfundID
        if let page = try list(owner: owner).first(where: { $0.id == id }) { return page }
        return try create(id: id, owner: owner, title: "Mine bilfund",
            content: .init(summary: "Du har endnu ingen bilfund. Opdatér siden for at søge efter aktuelle annoncer."),
            refreshPrompt: AssistantPage.mineBilfundPrompt, now: now)
    }

    @discardableResult
    func seedMineBilfund(owner: UUID, now: Date = .now) throws -> AssistantPage {
        var journal = try load()
        let id = AssistantPage.mineBilfundDemoID
        if let page = journal.pages.first(where: { $0.id == id && $0.owner == owner }) { return page }
        guard journal.pages.lazy.filter({ $0.owner == owner }).count < 60 else { throw Failure.full }
        let first = now.addingTimeInterval(-172_800)
        let next = now.addingTimeInterval(-86_400)
        let content = AssistantPage.Content(
            summary: "Fiktive eksempler. Tre biler ligger inden for prøvebudgettet på 60.000–70.000 kr. Den konkrete Polo er endnu ikke vurderet.",
            kpis: [
                .init(label: "Eksempelbiler", value: "3", delta: "+1", trend: .up),
                .init(label: "Laveste pris", value: "62.500 kr.", target: "Højst 70.000 kr.", delta: "−2.000 kr.", trend: .down),
                .init(label: "Indbytning nævnt", value: "2 af 3", delta: "+1", trend: .up)
            ],
            charts: [
                .init(id: "pris", title: "Eksempelpriser i DKK", type: .bar, labels: ["VW Up!", "Kia Venga", "Ford C-Max"],
                      datasets: [.init(label: "Kontantpris", values: [64_800, 64_900, 62_500])]),
                .init(id: "fund-over-tid", title: "Fund over tre eksempelopslag", type: .line, labels: ["Første", "Andet", "Tredje"],
                      datasets: [.init(label: "Bilfund", values: [1, 2, 3])]),
                .init(id: "indbytning", title: "Indbytning i eksemplerne", type: .pie, labels: ["Nævnt", "Uafklaret"],
                      datasets: [.init(label: "Eksempelbiler", values: [2, 1])]),
                .init(id: "budget", title: "Laveste pris i forhold til budgetloftet", type: .progress, labels: ["Af 70.000 kr."],
                      datasets: [.init(label: "Procent", values: [89.3])])
            ],
            tables: [.init(title: "Prøveannoncer", columns: ["Bil", "Pris", "Område", "Indbytning", "Kilde"], rows: [
                ["VW Up!", "64.800 kr.", "Nørresundby", "Nævnt i prøveannoncen", "Fiktivt eksempel"],
                ["Kia Venga", "64.900 kr.", "Skagen", "Nævnt i prøveannoncen", "Fiktivt eksempel"],
                ["Ford C-Max", "62.500 kr.", "Brønderslev", "Uafklaret", "Fiktivt eksempel"]
            ])]
        )
        let previous = [
            AssistantPage.Snapshot(timestamp: first, version: 1, summary: "Første prøveopslag. Ét fiktivt fund.", kpis: [.init(label: "Eksempelbiler", value: "1")]),
            AssistantPage.Snapshot(timestamp: next, version: 2, summary: "Andet prøveopslag. Ét fiktivt fund tilføjet.", kpis: [.init(label: "Eksempelbiler", value: "2")])
        ]
        let page = AssistantPage(id: id, owner: owner, title: "Mine bilfund · Demo", createdAt: first, updatedAt: now,
            version: 3, content: content, history: previous,
            schedule: .init(enabled: false, intervalMinutes: 1_440, updatePrompt: AssistantPage.mineBilfundPrompt),
            refreshPrompt: AssistantPage.mineBilfundPrompt, isDemo: true)
        journal.pages.append(page)
        try save(journal)
        return page
    }

    private func index(of id: String, owner: UUID, in journal: Journal) throws -> Int {
        guard let position = journal.pages.firstIndex(where: { $0.id == id && $0.owner == owner }) else { throw Failure.missing }
        return position
    }

    private func editableIndex(id: String, owner: UUID, version: Int, instance: UUID?, in journal: Journal) throws -> Int {
        let position = try index(of: id, owner: owner, in: journal)
        let page = journal.pages[position]
        guard !page.isDemo else { throw Failure.readOnly }
        guard page.version == version, instance == nil || page.instanceID == instance else { throw Failure.stale }
        return position
    }

    private func replay(_ operation: UUID?, owner: UUID, pageId: String, kind: Operation.Kind,
                        in journal: Journal) throws -> AssistantPage? {
        guard let operation, let existing = journal.operations.first(where: { $0.owner == owner && $0.id == operation }) else { return nil }
        guard existing.pageId == pageId, existing.kind == kind else { throw Failure.invalid }
        let page = journal.pages[try index(of: pageId, owner: owner, in: journal)]
        guard existing.instanceId == page.instanceId else { throw Failure.missing }
        return page
    }

    private func record(_ operation: UUID?, page: AssistantPage, kind: Operation.Kind, in journal: inout Journal) {
        guard let operation else { return }
        journal.operations.append(.init(id: operation, owner: page.owner, pageId: page.id, instanceId: page.instanceId, kind: kind))
    }

    private static func replaceContent(_ page: inout AssistantPage, with content: AssistantPage.Content, now: Date) {
        if page.id == AssistantPage.mineBilfundID {
            let previous = page.carListings
            let current = AssistantPage.CarListing.entries(in: content)
            let repeated = current.filter { car in
                previous.contains { $0.source == car.source && $0.title == car.title }
            }
            page.carCheck = .init(date: now, repeated: Set(repeated.map(\.source)))
            // A changed price, recycled link or gap breaks the binding. Do not
            // reattach historical quotes even if a car later reappears.
            page.poloOffers = page.poloOffers?.map { existing in
                var saved = existing
                if !current.contains(saved.listing) { saved.requiresReconfirmation = true }
                return saved
            }
        }
        page.comparison = .compare(page.content, content, version: page.version)
        page.history.append(page.snapshot)
        page.content = content
        page.version += 1
        page.updatedAt = now
    }

    private func load() throws -> Journal {
        guard FileManager.default.fileExists(atPath: file.path) else {
            cached = nil
            return Journal()
        }
        if let cached { return cached }
        guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= Self.maximumFileBytes else { throw Failure.full }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var journal = try decoder.decode(Journal.self, from: Data(contentsOf: file))
        // With a new store after process exit, an in-flight call has no owner. Keep its last good version.
        var interrupted = false
        for position in journal.pages.indices {
            for run in journal.pages[position].runs.indices where journal.pages[position].runs[run].state == .running {
                journal.pages[position].runs[run].state = .interrupted
                journal.pages[position].runs[run].finishedAt = .now
                journal.pages[position].runs[run].message = "Kørslen blev afbrudt. Siden beholder sine senest gemte data."
                interrupted = true
            }
        }
        if interrupted { try save(journal) }
        else { cached = journal }
        return journal
    }

    private func save(_ journal: Journal) throws {
        if cached != nil, !FileManager.default.fileExists(atPath: file.path) {
            cached = nil
            throw Failure.interrupted
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(journal)
        guard data.count <= Self.maximumFileBytes else { throw Failure.full }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
        cached = journal
        Task { @MainActor in NotificationCenter.default.post(name: .assistantPagesChanged, object: nil) }
    }

    private static func validPrompt(_ value: String?) -> Bool {
        guard let value else { return true }
        return value.utf8.count <= 4_000 && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func validPublicURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), host.contains("."), host.contains(where: \.isLetter),
              !host.hasSuffix("."), !host.contains(":"), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.absoluteString.utf8.count <= 2_000 else { return false }
        return ![".local", ".internal", ".localhost", ".home.arpa"].contains(where: host.hasSuffix)
    }

    static func validate(_ content: AssistantPage.Content) throws {
        guard !content.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              content.summary.utf8.count <= 6_000, content.kpis.count <= 20, content.charts.count <= 12,
              content.tables.count <= 12, Set(content.charts.map(\.id)).count == content.charts.count else { throw Failure.invalid }
        for kpi in content.kpis {
            guard (1...120).contains(kpi.label.count), (1...160).contains(kpi.value.count),
                  (kpi.target?.count ?? 0) <= 160, (kpi.delta?.count ?? 0) <= 120 else { throw Failure.invalid }
        }
        for chart in content.charts {
            guard (1...80).contains(chart.id.count), (1...120).contains(chart.title.count),
                  (1...100).contains(chart.labels.count), (1...8).contains(chart.datasets.count),
                  chart.labels.allSatisfy({ (1...100).contains($0.count) }) else { throw Failure.invalid }
            for dataset in chart.datasets {
                guard (1...120).contains(dataset.label.count), dataset.values.count == chart.labels.count,
                      dataset.values.allSatisfy({ $0?.isFinite ?? true }) else { throw Failure.invalid }
                if chart.type == .pie || chart.type == .progress {
                    guard dataset.values.allSatisfy({ ($0 ?? 0) >= 0 }) else { throw Failure.invalid }
                }
                if chart.type == .progress {
                    guard dataset.values.allSatisfy({ ($0 ?? 0) <= 100 }) else { throw Failure.invalid }
                }
            }
        }
        for table in content.tables {
            guard (1...150).contains(table.title.count), (1...16).contains(table.columns.count),
                  table.columns.allSatisfy({ (1...120).contains($0.count) }), table.rows.count <= 250,
                  table.rows.allSatisfy({ row in row.count == table.columns.count && row.allSatisfy { $0.utf8.count <= 2_000 } })
            else { throw Failure.invalid }
        }
        // Leave room for the Page metadata within the MCP receipt limit.
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = .withoutEscapingSlashes
        guard try encoder.encode(content).count <= 10_000 else { throw Failure.tooLarge }
    }
}
