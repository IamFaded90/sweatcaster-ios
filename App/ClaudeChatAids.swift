import Foundation
import SwiftUI

// Fn 14: Tryk-for-at-vælge (strukturerede valg) som chatkomponent.
// Fn 18: Letvægts-reaktioner i chat.
// Fn 24: "Sig det, du ikke ved" — kildekort og "Ubekræftet"-markering.
//
// Komponenterne her er app-lag. At motoren udsender valg og kildekort på de
// rigtige tidspunkter er motorarbejde og er specificeret til Codex.

// MARK: - Fn 14: Strukturerede valg

/// Et afgrænset valg fra botten: 2–4 muligheder, svaret er ét tryk.
/// Brugerens tryk returneres som deres svar — der skrives ikke for dem.
struct ClaudeChoicePrompt: Codable, Equatable, Identifiable {
    var id = UUID()
    var question: String
    var options: [String]

    var isValid: Bool {
        options.count >= 2 && options.count <= 4 && options.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

struct ClaudeChoicePromptView: View {
    let prompt: ClaudeChoicePrompt
    var onPick: (String) -> Void = { _ in }
    @State private var picked: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(prompt.question).font(.callout)
            if prompt.isValid {
                ForEach(prompt.options, id: \.self) { option in
                    Button {
                        picked = option
                        onPick(option)
                    } label: {
                        HStack {
                            Text(option)
                            Spacer()
                            if picked == option { Image(systemName: "checkmark") }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .disabled(picked != nil)
                }
                if picked != nil {
                    Text("Du valgte: \(picked ?? "")").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Valget kunne ikke vises (der skal være 2–4 muligheder). Svar i stedet med almindelig tekst.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Fn 18: Reaktioner

/// Små bekræftelser uden at forstyrre. Kvitteringer er stadig til
/// handlinger med konsekvens — reaktioner er kun til småting.
enum ClaudeReaction: String, Codable, CaseIterable {
    case thumbsUp = "👍"
    case heart = "❤️"
    case thanks = "🙏"
    case noted = "✅"

    var title: String {
        switch self {
        case .thumbsUp: return "Tommel op"
        case .heart: return "Hjerte"
        case .thanks: return "Tak"
        case .noted: return "Noteret"
        }
    }
}

struct ClaudeReactionBook: Codable, Equatable {
    /// messageKey (besked-id som streng) → valgte reaktioner.
    private(set) var reactions: [String: [String]] = [:]

    func reactions(for messageKey: String) -> [ClaudeReaction] {
        (reactions[messageKey] ?? []).compactMap { ClaudeReaction(rawValue: $0) }
    }

    mutating func toggle(_ reaction: ClaudeReaction, for messageKey: String) {
        var current = reactions[messageKey] ?? []
        if current.contains(reaction.rawValue) {
            current.removeAll { $0 == reaction.rawValue }
        } else {
            current.append(reaction.rawValue)
        }
        reactions[messageKey] = current
    }
}

enum ClaudeReactionStore {
    private static let store = ClaudeFileStore<ClaudeReactionBook>(fileName: "reactions.json")
    static func load() -> ClaudeReactionBook { store.load(default: ClaudeReactionBook()) }
    @discardableResult static func save(_ book: ClaudeReactionBook) -> Bool { store.save(book) }
}

/// Reaktionsbjælke til én besked. Tryk slår en reaktion til/fra.
struct ClaudeReactionBarView: View {
    let messageKey: String
    @State private var book = ClaudeReactionStore.load()
    @State private var saveFailed = false

    var body: some View {
        HStack(spacing: 6) {
            ForEach(ClaudeReaction.allCases, id: \.rawValue) { reaction in
                let active = book.reactions(for: messageKey).contains(reaction)
                Button(reaction.rawValue) {
                    var current = ClaudeReactionStore.load()
                    current.toggle(reaction, for: messageKey)
                    saveFailed = !ClaudeReactionStore.save(current)
                    if !saveFailed { book = current }
                }
                .font(.callout)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .background(active ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12), in: Capsule())
                .accessibilityLabel(reaction.title + (active ? " (valgt)" : ""))
            }
        }
        .onAppear { book = ClaudeReactionStore.load() }
        .alert("Reaktionen blev ikke gemt", isPresented: $saveFailed) { Button("OK") {} }
    }
}

// MARK: - Fn 24: Kildekort og ubekræftede påstande

/// Et kildekort til et svar med udefrakommende viden. Uden kilde vises
/// påstanden som ubekræftet — aldrig som et faktum.
struct ClaudeSourceCard: Codable, Equatable, Identifiable {
    var id = UUID()
    var claim: String
    var sourceTitle: String?
    var sourceDetail: String?
    var verifiedAt: Date?

    var isVerified: Bool { sourceTitle != nil && verifiedAt != nil }
}

struct ClaudeSourceCardView: View {
    let card: ClaudeSourceCard
    var readPage: Bool? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.claim).font(.callout)
            if let readPage {
                Label(readPage ? "Side læst" : "Kun søgeuddrag", systemImage: readPage ? "doc.text" : "magnifyingglass")
                    .font(.caption)
                if let detail = card.sourceDetail { Text(detail).font(.caption).lineLimit(4) }
            } else if card.isVerified, let title = card.sourceTitle {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.seal")
                    Text("Kilde: \(title)")
                    if let detail = card.sourceDetail, !detail.isEmpty { Text("· \(detail)") }
                    if let at = card.verifiedAt { Text("· tjekket \(at.formatted(date: .omitted, time: .shortened))") }
                }
                .font(.caption).foregroundStyle(.secondary)
            } else {
                Label("Ubekræftet — ingen kilde er tjekket for denne påstand.", systemImage: "questionmark.circle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Reglen som tekst, så den kan vises, hvor research-svar gives:
/// Ved manglende viden svares ærligt, og der siges, hvad der kan undersøges.
extension ClaudeChoicePrompt {
    static func fromReply(_ text: String, id: UUID) -> Self? {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (3...5).contains(lines.count), let question = lines.first,
              question.hasSuffix("?"), question.count <= 240 else { return nil }
        var options: [String] = []
        for line in lines.dropFirst() {
            let prefix = "\(options.count + 1). "
            guard line.hasPrefix(prefix) else { return nil }
            let option = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            guard !option.isEmpty, option.count <= 100, !options.contains(option) else { return nil }
            options.append(option)
        }
        return Self(id: id, question: question, options: options)
    }
}

enum ClaudeHonestyRule {
    static let userText = "Hvis jeg ikke ved noget, siger jeg ”det ved jeg ikke” og fortæller, hvad jeg kan undersøge — i stedet for at gætte."
    static func dontKnow(what canBeChecked: String) -> String {
        canBeChecked.trimmingCharacters(in: .whitespaces).isEmpty
            ? "Det ved jeg ikke."
            : "Det ved jeg ikke. Jeg kan undersøge: \(canBeChecked)."
    }
}
