import Foundation

/// Shared by the controls and their inline feedback. Single-photo questions
/// can use the default prompt. Editing and combining images need instructions.
enum ChatComposerLimits {
    static func photoIssue(_ input: String, requiresInstruction: Bool) -> String? {
        let message = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if requiresInstruction && message.isEmpty { return "Beskriv, hvad du vil ændre i billedet." }
        let limit = requiresInstruction ? 1_000 : 1_200
        guard message.count > limit else { return nil }
        return "Forkort beskeden til højst \(limit) tegn."
    }

    // Ordinary drafts may be longer than a single message while being edited.
    // Avoid replacing the previous draft with a truncated share or a huge paste.
    static func canSaveDraft(_ text: String, preview: Bool) -> Bool {
        text.utf8.count <= 65_536 && (!preview || text.count <= 1_200)
    }

    static func agentLimit(web: Bool, hasPhoto: Bool) -> Int {
        web && !hasPhoto ? 500 : 1_200
    }
}

/// Metadata only. ChatArchive remains the sole owner of archived messages.
/// The three actions correspond to Kilde/SwiftUI/ConversationList and ChatHistory.
struct ChatShelfMark: Codable, Equatable {
    var pinned = false
    var archived = false
    var bookmark: UUID?
    /// Brugerens egen titel til samtalen. Feltet er tilføjet bagudkompatibelt:
    /// gamle gemte marks uden nøglen afkodes som nil (automatisk titel), og
    /// nil skrives ikke ud som en ny påkrævet nøgle. Selve samtalen og
    /// SavedAgentSession-formatet røres ikke.
    var customTitle: String? = nil

    /// Tom eller kun mellemrum betyder: tilbage til den automatiske titel
    /// (første besked). Titlen trimmes og afkortes, så listen ikke kan
    /// sprænges af en indsat tekstblok.
    mutating func setCustomTitle(_ raw: String?) {
        let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        customTitle = cleaned.isEmpty ? nil : String(cleaned.prefix(120))
    }

    mutating func togglePin() {
        guard !archived else { return }
        pinned.toggle()
    }

    mutating func toggleArchive() {
        archived.toggle()
        if archived { pinned = false }
    }

    mutating func toggleBookmark(_ turn: UUID) {
        bookmark = bookmark == turn ? nil : turn
    }

    static func change(_ marks: inout [UUID: Self], session: UUID, _ update: (inout Self) -> Void) {
        var mark = marks[session] ?? Self()
        update(&mark)
        marks[session] = mark == Self() ? nil : mark
    }
}

/// Kilde/SwiftUI/ConversationList uses preview metadata. Derive it once
/// from the live archive to avoid stale dates or bookmarks after deletion.
struct ChatShelfSummary {
    var latest: Date?
    var favorite = false
    var bookmark: UUID?

    static func scan<T>(_ turns: [T], bookmark: UUID?,
                        read: (T) -> (UUID, Date?, Bool)) -> Self {
        var summary = Self()
        for turn in turns {
            let (id, date, starred) = read(turn)
            if let date, summary.latest == nil || date > (summary.latest ?? .distantPast) { summary.latest = date }
            if starred { summary.favorite = true }
            if bookmark == id { summary.bookmark = id }
        }
        return summary
    }

    enum Group { case pinned, favorite, today, week, earlier }
    func group(pinned: Bool, today: DateInterval?, weekStart: Date?) -> Group {
        if pinned { return .pinned }
        if favorite { return .favorite }
        guard let latest else { return .earlier }
        if let today, latest >= today.start, latest < today.end { return .today }
        if let weekStart, latest >= weekStart { return .week }
        return .earlier
    }
}

/// Kilde/SwiftUI/ContextMeter share and thresholds. These are Unicode scalars
/// from the local history builder, never a guess at a tokenizer's capacity.
struct ChatHistoryBudget: Equatable {
    /// Adapted from Kilde's LokalKontekst.seneste, keeping the previous eligibility rules.
    static func newest<T>(_ items: [T], limit: Int, eligible: (T) -> Bool) -> [T] {
        guard limit > 0 else { return [] }
        var result: [T] = []
        result.reserveCapacity(min(items.count, limit))
        for item in items.reversed() where eligible(item) {
            result.append(item)
            if result.count == limit { break }
        }
        result.reverse()
        return result
    }

    let message: Int
    let history: Int
    let capacity: Int

    var share: Double {
        guard capacity > 0 else { return 0 }
        return min(1, max(0, (Double(message) + Double(history)) / Double(capacity)))
    }
    var warning: Bool { share >= 0.9 }

    static func window<T>(_ items: [T], compact: Bool) -> [T] {
        compact ? Array(items.suffix(2)) : items
    }
}

/// Scroll intent shared by local private chat and the PC conversation.
/// A growing reply must not be mistaken for the person scrolling upwards.
struct ChatFollowState: Equatable {
    private(set) var followsLatest = true
    private(set) var hasUnread = false
    private var userScrolling = false
    private var nearBottom = true
    var permitsAutomaticScroll: Bool { followsLatest && !userScrolling }

    mutating func interaction(_ active: Bool) {
        let wasScrolling = userScrolling
        userScrolling = active
        if wasScrolling && !active && nearBottom { jumpToLatest() }
    }
    mutating func measure(nearBottom: Bool) {
        self.nearBottom = nearBottom
        if userScrolling {
            followsLatest = nearBottom
            if nearBottom { hasUnread = false }
        }
    }
    mutating func receivedContent() {
        if !followsLatest { hasUnread = true }
    }
    mutating func browseEarlier() {
        userScrolling = false
        followsLatest = false
        nearBottom = false
    }
    mutating func jumpToLatest() {
        userScrolling = false
        nearBottom = true
        followsLatest = true
        hasUnread = false
    }
}

/// The legacy PC stream emits deltas, unlike AgentReplyDriver's snapshots.
/// Only publish a redacted snapshot on the main actor when a frame is due.
/// Retain the complete text for the final safety pass, never as SwiftUI state.
@MainActor final class ChatDeltaBuffer {
    private(set) var text = ""
    private var published: ContinuousClock.Instant?
    private(set) var pending = false

    func append(_ delta: String, now: ContinuousClock.Instant = .now) -> Bool {
        guard !delta.isEmpty else { return false }
        text += delta
        if let published, published.duration(to: now) < .milliseconds(50) {
            pending = true
            return false
        }
        published = now
        pending = false
        return true
    }

    func finish() -> String {
        pending = false
        return text
    }
}
