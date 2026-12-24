import Foundation
import SwiftUI

extension ChatView {
    static let mainPreferenceOwnerID = UUID(uuidString: "e9d9ad43-820d-4761-92da-c69bf39feabe")!
    var preferenceOwnerID: UUID { selectedTaskAgent ?? Self.mainPreferenceOwnerID }

    func handlePreference(_ message: String) -> Bool {
        guard !demo, task == nil, let command = AgentChatPreferences.command(message) else { return false }
        let reply: String
        switch command {
        case .remember(let value, let shared):
            guard !AssistantPreferenceSemantics.sensitive(message) else {
                chatNotice = "Undlad koder og adgangsoplysninger i et ønske. Der er intet gemt."
                return true
            }
            guard !ownerNeedsSelection, PhoneAgentToolAccess.allowed("memory_remember", owner: preferenceOwnerID) else {
                chatNotice = "Vælg en AI med adgang til at gemme ønsker."
                return true
            }
            AgentChatPreferences.remember(value, for: shared ? nil : preferenceOwnerID)
            reply = "Gemt som " + (shared ? "fælles ønske til agenterne" : "ønske til denne chat")
                + ": " + value + ". Du kan rette det med en ny besked eller skrive ‘vis mine præferencer’."
        case .show:
            let values = AgentChatPreferences.entries(for: preferenceOwnerID)
            reply = values.isEmpty ? "Der er ingen gemte ønsker."
                : values.map { ($0.bot == nil ? "Fælles: " : "Denne chat: ") + $0.value }.joined(separator: "\n")
        case .clearPersonal:
            AgentChatPreferences.clear(for: preferenceOwnerID); reply = "Ønskerne til denne chat er glemt."
        case .clearShared:
            AgentChatPreferences.clear(); reply = "De fælles ønsker er glemt."
        }
        dictation.stop(); composerFocused = false; draft = ""; savedDraft = ""
        var turn = ChatTurn(prompt: message, createdAt: .now, agentOwnerID: preferenceOwnerID)
        turn.reply = reply; turn.source = "FadedAI · Præferencer"
        turns.append(turn); save()
        return true
    }
}

/// Only the last eligible user turn can offer a rule. No source, reply or
/// private transcript enters the editor. Its undo snapshot stays in this row.
@MainActor struct ChatStyleSuggestion: View {
    let prompt: String
    let owner: UUID
    let ownerLabel: String
    let isCurrent: () -> Bool
    @State private var offer: AgentChatPreferences.Offer?
    @State private var change: AgentChatPreferences.Change?
    @State private var editing = false
    @State private var draft = ""
    @State private var notice: String?
    @State private var hidden = false
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let notice {
                Text(notice).font(.footnote).foregroundStyle(palette.secondary)
            } else if let change {
                Text("Gemt hos \(ownerLabel) · \(change.value)").font(.footnote)
                HStack(spacing: 20) {
                    Button { reverse(change, delete: false) } label: { Text("Fortryd").frame(minHeight: 44) }
                    Button(role: .destructive) { reverse(change, delete: true) } label: { Text("Slet ønske").frame(minHeight: 44) }
                }.buttonStyle(.borderless)
            } else if !hidden, let offer {
                HStack {
                    Button {
                        draft = offer.value
                        editing = true
                    } label: {
                        Label("Husk “\(offer.value)”?", systemImage: "brain")
                            .font(.subheadline.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .accessibilityHint("Redigér før du gemmer hos " + ownerLabel)
                    Button { hidden = true } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }.accessibilityLabel("Skjul forslaget")
                }.foregroundStyle(palette.iris).buttonStyle(.plain)
            }
        }
        .privacySensitive()
        .onAppear {
            guard !hidden, change == nil, notice == nil, offer == nil,
                  AssistantPreferenceSemantics.suggestedStyle(prompt) != nil, permitted else { return }
            offer = AgentChatPreferences.offer(prompt, for: owner)
        }
        .sheet(isPresented: $editing) { editor }
    }

    private var permitted: Bool {
        isCurrent() && PhoneAgentToolAccess.allowed("memory_search", owner: owner)
            && PhoneAgentToolAccess.allowed("memory_remember", owner: owner)
    }

    private var editor: some View {
        let value = AssistantPreferenceSemantics.suggestedStyle(draft)
        return NavigationStack {
            Form {
                Section {
                    TextField("Ønske til svar", text: $draft, axis: .vertical)
                    if let value {
                        Label(value, systemImage: "checkmark.circle")
                    } else {
                        Text("Prøv “Svar kort”, “Svar i punktform”, “Svar på dansk” eller “Svar uden emojis”.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Kun hos " + ownerLabel)
                } footer: {
                    Text("Gem ét ønske om sproget eller stilen. Det erstatter et tidligere ønske om samme emne. Andre AI’er påvirkes ikke.")
                }.museRowSurface()
            }.musePageSurface()
            .navigationTitle("Redigér ønske")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { editing = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gem") {
                        editing = false
                        guard let offer, permitted,
                              let saved = AgentChatPreferences.accept(offer, edited: draft, for: owner) else {
                            notice = "Intet gemt. Tjek adgangen og dine aktuelle ønsker med “Vis mine ønsker”."
                            return
                        }
                        change = saved
                    }.disabled(value == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .privacySensitive()
    }

    private func reverse(_ saved: AgentChatPreferences.Change, delete: Bool) {
        guard isCurrent() else { return }
        let ok = delete ? AgentChatPreferences.delete(saved, for: owner)
                        : (permitted && AgentChatPreferences.undo(saved, for: owner))
        notice = ok ? (delete ? "Ønsket er slettet." : "Ændringen er fortrudt.")
                    : "Intet ændret. Tjek adgangen og dine aktuelle ønsker med “Vis mine ønsker”."
        change = nil
        offer = nil
    }
}
