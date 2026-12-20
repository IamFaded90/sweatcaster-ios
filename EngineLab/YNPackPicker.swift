import SwiftUI
import UniformTypeIdentifiers
import AVKit

private enum JBDance: String, CaseIterable, Identifiable {
    case babydoll, cupid, miChico = "mi_chico", millionDollar = "million_dollar_baby", training
    var id: String { rawValue }
    var title: String {
        switch self {
        case .babydoll: "Babydoll"
        case .cupid: "Cupid"
        case .miChico: "Mi Chico"
        case .millionDollar: "Million Dollar Baby"
        case .training: "Training"
        }
    }
}

/// Created solely after choosing a clip. Leaving the studio releases the player.
private struct JBDancePreview: View {
    let clip: JBDance
    @State private var player: AVPlayer?
    @State private var missing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ZStack {
                LabWallpaper().ignoresSafeArea()
                if missing {
                    ContentUnavailableView("Klippet mangler", systemImage: "film")
                } else if let player {
                    VideoPlayer(player: player)
                        .saturation(0).colorMultiply(Color(white: 0.32))
                        .aspectRatio(9.0 / 16.0, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .padding()
                } else { ProgressView() }
            }
            .navigationTitle("Muse · " + clip.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() } }
        }
        .task(id: clip.id) {
            guard let url = Bundle.main.url(forResource: clip.rawValue, withExtension: "mp4", subdirectory: "Mascot/dances")
            else { missing = true; return }
            let local = AVPlayer(url: url)
            local.isMuted = true
            local.allowsExternalPlayback = false
            player = local
            if !reduced && phase == .active { local.play() }
        }
        .onChange(of: phase) { _, value in if value != .active { player?.pause() } }
        .onDisappear {
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }
    }
}

struct YNPackPicker: View {
    @Binding var selection: String
    let motion: Double
    @AppStorage("Lab.characterLibrary.revision") private var revision = 0
    @State private var packs = [YNPack]()
    @State private var importing = false
    @State private var inFlight: Task<Void, Never>?
    @State private var removal: YNPack?
    @State private var notice = ""
    @State private var event: YNPose = .flip
    @State private var dance: JBDance?

    private var eventPoses: [(YNPose, String)] {
        [(.flip, "Saltomortale"), (.music, "Musik"), (.notes, "Noter"), (.birthday, "Fødselsdag"),
         (.newYear, "Nytår"), (.valentine, "Valentinsdag")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if MuseLook.matches(selection) {
                DisclosureGroup("Muse · hvilebillede") {
                    Text("Kostumet vises i hvile. Når botten arbejder, bruges de originale Muse-klip.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Brug sort Muse uden kostume") { selection = "standard" }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))]) {
                        ForEach(MuseLook.allCases, id: \.self) { look in
                            Button { selection = look.variant } label: {
                                VStack {
                                    YoungYNView(mood: .idle, portrait: false, animate: false, variant: look.variant)
                                        .frame(height: 80).clipShape(RoundedRectangle(cornerRadius: 14))
                                    Text(look.title).font(.caption)
                                }.foregroundStyle(selection == look.variant ? Color.orange : Color.primary)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                DisclosureGroup("Muse · flere reaktioner") {
                    YoungYNView(mood: .idle, portrait: false, motion: motion, variant: "standard", preview: event)
                        .id(event).frame(height: 145)
                    Picker("Prøv en reaktion", selection: $event) {
                        ForEach(eventPoses, id: \.0) { item in Text(item.1).tag(item.0) }
                    }
                }
                Menu {
                    ForEach(JBDance.allCases) { clip in
                        Button(clip.title) { dance = clip }
                    }
                } label: {
                    Label("Se Muse danse", systemImage: "play.rectangle").frame(minHeight: 44)
                }
            }
            ForEach(packs) { pack in
                HStack {
                    Button {
                        selection = pack.variant
                    } label: {
                        HStack(spacing: 10) {
                            YoungYNView(mood: .idle, portrait: true, animate: false, variant: pack.variant)
                                .frame(width: 44, height: 44).clipShape(Circle())
                            Text(pack.name).lineLimit(2)
                            Spacer()
                            if selection == pack.variant { Image(systemName: "checkmark.circle.fill") }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(pack.poses.isEmpty || inFlight != nil)
                    .accessibilityValue(selection == pack.variant ? "Valgt" : "")
                    Button(role: .destructive) { removal = pack } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                    }
                    .disabled(inFlight != nil)
                    .accessibilityLabel("Slet \(pack.name)")
                }
            }
            if selection.hasPrefix("pack:") && !packs.contains(where: { $0.variant == selection }) {
                Text("Denne figur er ikke tilgængelig. Young YN vises i stedet.").font(.footnote)
            }
            if inFlight != nil {
                HStack {
                    ProgressView("Importerer…")
                    Spacer()
                    Button("Annuller", role: .cancel) { inFlight?.cancel() }
                }
            } else {
                Button { importing = true } label: {
                    Label("Importér portræt eller figurmappe", systemImage: "square.and.arrow.down")
                        .frame(minHeight: 44)
                }
            }
            Text("Vælg et billede eller en mappe i Filer. Mappen skal indeholde idle.png. Du kan tilføje fx working.png, speaking.png og milestone_level_up.png. JPEG, HEIC og WebP kan også bruges.")
                .font(.footnote).foregroundStyle(.secondary)
            if !notice.isEmpty {
                Text(notice).font(.footnote).accessibilityLabel(notice)
            }
        }
        .task(id: revision) {
            do {
                let fresh = try await YNLibrary.shared.list()
                if !Task.isCancelled { packs = fresh }
            } catch { notice = "Kunne ikke åbne figurbiblioteket." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .folder]) { result in
            switch result {
            case .success(let url): add(url)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { notice = "Kunne ikke vælge filen." }
            }
        }
        .confirmationDialog("Slet \(removal?.name ?? "figur")?",
                            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                            titleVisibility: .visible, presenting: removal) { pack in
            Button("Slet fra figurbibliotek", role: .destructive) {
                Task {
                    do {
                        try await YNLibrary.shared.delete(pack.id)
                        if selection == pack.variant { selection = "youngYN" }
                        revision &+= 1
                        notice = "Den lokale kopi er slettet."
                    } catch { notice = "Kunne ikke slette figuren." }
                }
            }
        } message: { _ in
            Text("Den importerede kopi og alle dens stillinger slettes fra denne app. Bots, der bruger figuren, viser Young YN. Originalerne i Filer bevares.")
        }
        .sheet(item: $dance) { clip in JBDancePreview(clip: clip) }
        .onDisappear { inFlight?.cancel() }
    }

    private func add(_ url: URL) {
        guard inFlight == nil else { return }
        notice = ""
        inFlight = Task { @MainActor in
            defer { inFlight = nil }
            do {
                let pack = try await YNLibrary.shared.add(url)
                if !Task.isCancelled { selection = pack.variant }
                revision &+= 1
            } catch is CancellationError {
                notice = "Importen blev annulleret."
            } catch {
                notice = (error as? YNLibrary.ImportError)?.errorDescription ?? "Kunne ikke importere figuren."
            }
        }
    }
}
