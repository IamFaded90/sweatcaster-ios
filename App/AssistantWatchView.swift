import SwiftUI
import UserNotifications

struct AssistantWatchView: View {
    let owner: UUID
    let api: LiveAPI?
    @ObservedObject private var store = AssistantWatches.shared
    @ObservedObject private var jobs = AssistantJobs.shared
    @State private var link = ""
    @State private var onPC = false
    @State private var notice: String?
    @State private var work: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    private var watches: [AssistantWatch] { store.saved.watches.filter { $0.owner == owner } }
    private var events: [AssistantWatchEvent] { Array(store.saved.events.filter { $0.owner == owner }.reversed()) }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Følg pakker, ændringer på sider og færdige sange.").font(.title3.bold())
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            TextField("https://…", text: $link).keyboardType(.URL)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .padding(12).fadedGlassSurface(radius: 12)
                                .accessibilityLabel("Hjemmeside at holde øje med")
                            Toggle("Lad PC’en holde øje", isOn: $onPC).disabled(api == nil)
                            Text(onPC ? "PC-tjenesten kontrollerer cirka hvert 15. minut. Telefonen henter hændelser ved næste forbindelse."
                                 : "Bruger din Composio-webforbindelse og eventuel saldo. Kontrollerer mens appen er åben og når iOS giver baggrundstid.")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Hold øje med siden", systemImage: "eye") {
                                perform { notice = try await store.create(owner: owner, kind: .website, target: link.trimmingCharacters(in: .whitespacesAndNewlines), onPC: onPC, api: api) }
                            }.disabled(AssistantWatchRequest.url(link.trimmingCharacters(in: .whitespacesAndNewlines)) == nil || work != nil)
                        }
                    }
                    let songJobs = jobs.records.filter { $0.owner == owner && !$0.isVideo && $0.removed != true && ($0.active || $0.state == .waiting || $0.state == .completed) }
                    if !songJobs.isEmpty {
                        Text("Sangopgaver fra chatten").font(.headline)
                        ForEach(songJobs.prefix(6)) { record in
                            Button("Giv besked: " + record.title, systemImage: "music.note") {
                                perform {
                                    guard record.phone || record.pcTarget == api?.queueTargetID else { throw AssistantJobError.message("Forbind den PC, hvor sangjobbet kører.") }
                                    notice = try await store.create(owner: owner, kind: .song, target: record.id.uuidString, onPC: !record.phone, api: api)
                                }
                            }.disabled(work != nil)
                        }
                    }
                    if let notice { Text(notice).font(.callout).accessibilityAddTraits(.updatesFrequently) }
                    if work != nil { ProgressView("Kontrollerer…") }
                    HStack {
                        Button("Kontrollér nu", systemImage: "arrow.clockwise") {
                            perform {
                                guard !store.checkInProgress else { notice = "En kontrol kører allerede."; return }
                                await store.check(api: api, force: true)
                            }
                        }.disabled(work != nil)
                        Spacer()
                        Button("Notifikationer", systemImage: "bell") {
                            perform {
                                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                                notice = allowed ? "Notifikationer er tilladt." : "Du kan tillade notifikationer i iPhones Indstillinger → FadedAI."
                                if allowed { await store.notify() }
                            }
                        }.disabled(work != nil)
                    }.font(.subheadline)
                    Text("Mine overvågninger").font(.headline)
                    if watches.isEmpty { Text("Tilføj en side eller sangopgave her, eller bed agenten følge en PostNord-pakke i chatten.").foregroundStyle(.secondary) }
                    ForEach(watches) { watch in
                        FadedCard {
                            VStack(alignment: .leading, spacing: 10) {
                                switch watch.kind {
                                case .website: Label(URL(string: watch.target)?.host ?? "Hjemmeside", systemImage: "globe")
                                case .song: Label("Sangopgave", systemImage: "music.note")
                                case .parcel: Label("PostNord-pakke · " + String(watch.target.suffix(4)), systemImage: "shippingbox")
                                }
                                Text(watch.pcTarget == nil ? "iPhone" : "PC").font(.caption).foregroundStyle(.secondary)
                                Text(watch.notice).font(.subheadline)
                                if !watch.enabled, watch.signature != "completed" {
                                    Text("På pause · hændelserne nedenfor er bevaret og kontrolleres ikke, før du genoptager.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if let date = watch.checked { Text(date, style: .relative).font(.caption) }
                                HStack {
                                    if watch.signature != "completed" {
                                        Button(watch.enabled ? "Pause" : "Genoptag") { perform { try await store.toggle(watch, api: api) } }
                                    }
                                    Spacer()
                                    Button("Fjern", role: .destructive) { perform { try await store.remove(watch, api: api) } }
                                }.disabled(work != nil)
                            }
                        }
                    }
                    Text("Hændelser").font(.headline)
                    if events.isEmpty { Text("Ingen ændringer endnu.").foregroundStyle(.secondary) }
                    ForEach(events.prefix(30)) { event in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(event.message)
                            Text(event.created, style: .date).font(.caption).foregroundStyle(.secondary)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).fadedGlassSurface(radius: 14)
                    }
                    if !events.isEmpty { Button("Markér som læst") { store.markRead(owner: owner) } }
                }.padding()
            }.background { FadedBackground() }
                .navigationTitle("Hold øje")
                .toolbar { Button("Luk") { dismiss() } }
                .onDisappear { work?.cancel() }
        }
    }
    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard work == nil else { return }
        notice = nil
        work = Task { @MainActor in
            defer { work = nil }
            do { try await action() } catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
}

struct AssistantWatchButton: View {
    let owner: UUID
    let api: LiveAPI?
    @ObservedObject private var store = AssistantWatches.shared
    @State private var open = false
    var body: some View {
        let unread = store.saved.events.filter { $0.owner == owner && !$0.read }.count
        Button(unread > 0 ? "Hold øje · \(unread) nye" : "Hold øje", systemImage: "bell.badge") { open = true }
            .font(.caption).padding(.vertical, 4)
            .sheet(isPresented: $open) { AssistantWatchView(owner: owner, api: api) }
    }
}
