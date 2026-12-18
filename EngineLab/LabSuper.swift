#if canImport(UIKit)
import SwiftUI
import LabSuperRuntime

// Only this actor touches the Core ML objects. No API credentials, audio or
// prompt text ever enter the download code.
private actor LabSuperRenderer {
    private var manager: Supertonic3Manager?

    func render(pack: LabSuperPack, folder: URL, id: String, text: String, language: String) async throws -> Data {
        let code = try LabSuperPack.language(language)
        let styleURL = try pack.styleURL(in: folder, id: id)
        try Task.checkCancellation()
        if manager == nil {
            guard pack.installed(in: folder) else { throw LabVoiceFailure.unavailable }
            // Detect same-size corruption too before Core ML opens a cold model.
            for file in pack.files {
                try Task.checkCancellation()
                try file.verify(folder.appendingPathComponent(file.name))
            }
            manager = Supertonic3Manager(directory: folder)
        }
        guard let manager else { throw LabVoiceFailure.unavailable }
        let style = try Supertonic3VoiceStyle.load(from: styleURL)
        let output = try await manager.synthesize(text: text, language: code, style: style)
        try Task.checkCancellation()
        return try LabSuperPack.wav(output.samples)
    }

    func unload() async {
        let active = manager
        manager = nil
        await active?.cleanup()
    }
}

@MainActor enum LabSuper {
    private static let renderer = LabSuperRenderer()
    static var installedExample: LabVoiceChoice? {
        let library = LabSuperLibrary.shared
        guard !library.working else { return nil }
        library.refresh()
        guard library.installed, let id = library.pack?.voices.first else { return nil }
        return LabVoiceChoice(kind:.supertonic,id:id,name:"Supertonic 3")
    }

    static func validate(id: String) throws {
        let library = LabSuperLibrary.shared
        guard !library.working else { throw LabSuperError.changing }
        library.refresh()
        guard library.installed, library.pack?.voices.contains(id) == true else { throw LabVoiceFailure.unavailable }
    }

    static func audio(id: String, text: String, language: String) async throws -> Data {
        let library = LabSuperLibrary.shared
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LabVoiceFailure.invalid }
        guard text.count <= 220, text.utf8.count <= 4096 else { throw LabVoiceFailure.long }
        guard !library.working else { throw LabSuperError.changing }
        guard let pack = library.pack, pack.voices.contains(id), library.installed else {
            throw LabVoiceFailure.unavailable
        }
        return try await LabVoiceGate.run(engine: .supertonic, minimumMiB: 600) {
            // A transfer or removal could have started while waiting for the gate.
            guard !library.working else { throw LabSuperError.changing }
            guard library.installed else { throw LabVoiceFailure.unavailable }
            do {
                return try await renderer.render(pack: pack, folder: library.folder, id: id, text: text, language: language)
            } catch {
                try Task.checkCancellation()
                library.refresh()
                if let failure = error as? LabVoiceFailure { throw failure }
                throw LabSuperError.synthesis
            }
        }
    }

    static func unload() async { await renderer.unload() }
}

private enum LabSuperError: LocalizedError {
    case synthesis, changing
    var errorDescription: String? {
        switch self {
        case .synthesis:
            return "Supertonic kunne ikke danne lyden. Prøv en kortere tekst, eller kontrollér pakken i Stemmestudiet."
        case .changing:
            return "Stemmepakken ændres. Vent med at afspille, til Supertonic er klar."
        }
    }
}

// One transfer per device even when the user leaves this sheet and opens it
// from a different bot. Reopening the app resumes from verified file boundaries.
@MainActor private final class LabSuperLibrary: ObservableObject {
    static let shared = LabSuperLibrary()
    let pack: LabSuperPack?
    private let root = URL.applicationSupportDirectory.appendingPathComponent("LabVoicePacks/supertonic", isDirectory: true)
    var folder: URL { root.appendingPathComponent(LabSuperPack.version, isDirectory: true) }
    @Published private(set) var hasFiles = false
    @Published private(set) var installed = false
    @Published private(set) var working = false
    @Published private(set) var paused = false
    @Published private(set) var progress: Double?
    @Published private(set) var message: String?
    private var download: Task<Void, Never>?

    private init() {
        if let url = Supertonic3Manager.manifest, let data = try? Data(contentsOf: url) {
            pack = try? LabSuperPack.decode(data)
        } else {
            pack = nil
        }
        refresh()
    }

    func refresh() {
        hasFiles = FileManager.default.fileExists(atPath: root.path)
        installed = pack?.installed(in: folder) == true
    }

    private func reserve() -> Bool {
        guard !working, !LabVoiceGate.busy else {
            message = "Lad den lokale opgave blive færdig, før du ændrer pakken."
            return false
        }
        message = nil
        working = true
        return true
    }

    func start() {
        guard let pack, reserve() else { return }
        paused = false
        progress = 0
        download = Task {
            defer {
                refresh()
                download = nil
                progress = nil
                working = false
            }
            await LabSuper.unload()
            do {
                try Task.checkCancellation()
                try await pack.download(in: folder) { [weak self] value in
                    await self?.report(value)
                }
            } catch {
                if Task.isCancelled {
                    paused = true
                    message = "Hentning på pause. Kontrollerede filer er bevaret."
                } else if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
                    message = "Der er for lidt plads på iPhone. Frigør plads og genoptag."
                } else if (error as? CocoaError)?.code == .fileReadCorruptFile {
                    message = "En fil bestod ikke kontrollen. Prøv igen for at hente den på ny."
                } else {
                    message = "Kunne ikke hente pakken. Kontrollér nettet, og prøv igen."
                }
            }
        }
    }

    private func report(_ value: Double) { progress = value }

    func pause() { download?.cancel() }

    func remove() {
        guard hasFiles, reserve() else { return }
        paused = false
        Task {
            defer { refresh(); working = false }
            await LabSuper.unload()
            do {
                if FileManager.default.fileExists(atPath: root.path) {
                    try FileManager.default.removeItem(at: root)
                }
                message = "Supertonic er slettet fra denne iPhone."
            } catch {
                message = "Pakken kunne ikke slettes helt. Prøv igen."
            }
        }
    }
}

@MainActor struct LabSuperView: View {
    let choose: (LabVoiceChoice) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = LabSuperLibrary.shared
    @State private var confirmRemoval = false

    init(choose: @escaping (LabVoiceChoice) -> Void) { self.choose = choose }

    var body: some View {
        List {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("10 stemmer på iPhone").font(.headline)
                        Text("Dansk og engelsk · Core ML").foregroundStyle(.secondary).font(.subheadline)
                    }
                } icon: {
                    Image(systemName: "waveform.circle.fill").font(.title).foregroundStyle(.tint)
                }
                if let progress = library.progress {
                    ProgressView("Henter og kontrollerer · \(Int(progress * 100)) %", value: progress, total: 1)
                    Button("Sæt på pause", systemImage: "pause.circle") { library.pause() }
                } else if library.working {
                    ProgressView("Sletter Supertonic…")
                } else if library.pack == nil {
                    Text("Pakkelisten mangler eller er ugyldig i denne appversion.")
                } else if library.installed {
                    Label("Klar uden internet", systemImage: "checkmark.circle.fill")
                    Button("Kontrollér og reparér", systemImage: "arrow.triangle.2.circlepath") { library.start() }
                } else {
                    Button(library.hasFiles || library.paused ? "Genoptag hentning" : "Hent stemmer · 220 MB",
                           systemImage: "arrow.down.circle.fill") { library.start() }
                }
                if let message = library.message { Text(message).font(.callout) }
            } footer: {
                Text("Hentning og reparation bruger Hugging Face. Ved pause beholdes færdige filer. Tale dannes på iPhone uden at sende tekst eller lyd.")
            }

            if library.installed && !library.working, let pack = library.pack {
                Section {
                    ForEach(pack.voices, id: \.self) { id in
                        Button {
                            guard library.installed && !library.working else { return }
                            choose(LabVoiceChoice(kind: .supertonic, id: id, name: "Supertonic · \(id)"))
                        } label: {
                            HStack {
                                Label("Stemme \(id)", systemImage: "waveform").foregroundStyle(.primary)
                                Spacer()
                                Text("Vælg").foregroundStyle(.tint)
                            }
                        }
                    }
                } header: {
                    Text("Vælg en stemme og prøvelyt i Stemmestudiet")
                } footer: {
                    Text("Supertonic har én engelsk sprogindstilling. Accenten kan variere mellem stemmerne.")
                }
            }
            if library.hasFiles && !library.working {
                Section {
                    Button(role: .destructive) {
                        confirmRemoval = true
                    } label: {
                        Label(library.installed ? "Slet stemmepakken" : "Slet delvis hentning", systemImage: "trash")
                    }
                    .confirmationDialog("Slet Supertonic fra iPhone?", isPresented: $confirmRemoval,
                                        titleVisibility: .visible) {
                        Button("Slet Supertonic", role: .destructive) { library.remove() }
                        Button("Annuller", role: .cancel) {}
                    } message: {
                        Text("Alle lokale Supertonic-filer, også delvise hentninger, slettes for alle bots. Gemte lydklip og andre stemmer bevares.")
                    }
                }
            }
        }
        .navigationTitle("Supertonic 3")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } } }
        .onAppear { library.refresh() }
    }
}
#endif
