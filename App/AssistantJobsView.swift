import SwiftUI

struct AssistantJobsView: View {
    let owner: UUID
    let api: LiveAPI?
    @ObservedObject private var jobs = AssistantJobs.shared
    @State private var expanded = false
    private var records: [AssistantJobRecord] { jobs.records.filter { $0.owner == owner } }
    var body: some View {
        AssistantWatchButton(owner: owner, api: api)
        if let current = records.first {
            Button { expanded = true } label: {
                HStack {
                    if current.active { ProgressView().controlSize(.small) }
                    else { Image(systemName: current.state == .completed ? "checkmark.circle" : "music.note") }
                    Text(current.message).font(.caption).lineLimit(2)
                    Spacer(); Image(systemName: "chevron.right")
                }.padding(10)
            }.buttonStyle(.plain).fadedGlassSurface(radius: 14)
            .sheet(isPresented: $expanded) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(records) { record in
                                FadedCard {
                                    VStack(alignment: .leading, spacing: 10) {
                                        Text(record.title).font(.headline)
                                        Text(record.phone ? "På iPhone" : "På PC").font(.caption)
                                        Text(record.message).font(.subheadline)
                                        if record.active {
                                            Button(record.phone ? "Stop" : "Stop statusvisning") { jobs.stop(record) }
                                        }
                                        if record.state == .waiting {
                                            Button("Hent status") { jobs.resume(record, api: api) }
                                                .disabled(api?.queueTargetID != record.pcTarget)
                                        }
                                        if let track = record.trackID, record.state == .completed {
                                            Button("Afspil resultat", systemImage: "play.fill") {
                                                MusicPlayer.shared.play(.init(id: track, title: record.title, artist: "Skabt i FadedAI"))
                                            }
                                        }
                                        if !record.active && record.state != .waiting { Button("Skjul fra chatten") { jobs.hide(record) } }
                                    }
                                }
                            }
                        }.padding()
                    }.background { FadedBackground() }
                        .navigationTitle("Mine chatopgaver")
                        .toolbar { Button("Luk") { expanded = false } }
                }
            }
        }
    }
}

extension ChatView {
    func handleSongJob(_ message: String) -> Bool {
        guard !demo, task == nil, stagedPhoto == nil, imageRevision == nil, attachedNote == nil, attachedQuote == nil,
              AssistantSongRequest.accepts(message) else { return false }
        do {
            let receipt = try AssistantJobs.shared.startSong(owner: preferenceOwnerID, original: message,
                context: AssistantContextStore.shared.current, api: api as? LiveAPI)
            var turn = ChatTurn(prompt: message, createdAt: .now); turn.reply = receipt
            turns.append(turn); draft = ""; savedDraft = ""; composerFocused = false; dictation.stop(); save()
        } catch { chatNotice = error.localizedDescription }
        return true
    }
}

extension AgentPhoneChat {
    func handleSongJob(_ message: String) -> Bool {
        guard keepHistory, running == nil, nextDocument == nil, attachedPhoto == nil,
              AssistantSongRequest.accepts(message) else { return false }
        do {
            let receipt = try AssistantJobs.shared.startSong(owner: bot.id, original: message,
                context: AssistantContextStore.shared.current, api: api)
            let turn = PrivateChatTurn(prompt: message, reply: receipt, botID: bot.id)
            turns.append(turn); draft = ""; composerFocused = false; appleDictation.stop(); saveDraft()
            try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns() + [turn])
        } catch { notice = error.localizedDescription }
        return true
    }
}
