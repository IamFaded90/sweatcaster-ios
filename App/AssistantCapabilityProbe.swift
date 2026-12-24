import FadedAISpeakerRuntime
import Foundation

@MainActor enum AssistantCapabilityProbe {
    static func inspect(api: LiveAPI?, actions: Set<AssistantToolCatalog.ID>) async throws -> AssistantCapabilities {
        let memory = LocalCompute.headroom / 1_048_576
        let disk = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        var items = FadedModelRegistry.phoneInventory(headroom: memory).map(\.item)
        items.append(.init(id: "web.phone", name: "Offentlig websøgning", location: "iPhone",
                           state: AgentInternetTools.phoneWebAvailable ? .unknown : .missing,
                           detail: AgentInternetTools.webProvider.title + " · internetforbindelsen kontrolleres ved opslag"))
        items.append(.init(id: "composio.phone", name: "Composio", location: "iPhone",
                           state: ComposioPhoneKey.exists() ? .unknown : .missing,
                           detail: "En gemt nøgle er ikke bevis for en aktiv tjenesteforbindelse"))
        items += actions.sorted { $0.rawValue < $1.rawValue }.map { .init(id: $0.rawValue, name: $0.title, location: "app", state: .ready, detail: "Tilgængelig i denne samtale") }
        if let api {
            do {
                _ = try await api.health()
                items.append(.init(id: "pc", name: "PC", location: "PC", state: .ready, detail: "Health svarede nu"))
                if let models = try? await api.v2Models() {
                    items += FadedModelRegistry.pcInventory(models.models).map(\.item)
                }
                if let songs = try? await api.songStudio() {
                    items.append(.init(id: "song.pc", name: "ACE-Step", location: "PC", state: songs.ready ? .ready : .missing, detail: songs.hasActiveJobs ? "Har igangværende job" : "Motorstatus hentet"))
                }
                if let providers = try? await api.composioProviders(timeout: 5) {
                    items += providers.providers.prefix(20).map { .init(id: "service." + $0.id, name: $0.title, location: "PC", state: $0.connected ? .ready : .missing, detail: $0.status) }
                }
            } catch {
                try Task.checkCancellation()
                items.append(.init(id: "pc", name: "PC", location: "PC", state: .unknown, detail: "Kunne ikke nås; ingen PC-opgave startet"))
            }
        } else {
            items.append(.init(id: "pc", name: "PC", location: "PC", state: .missing, detail: "Ingen parret PC i denne samtale"))
        }
        try Task.checkCancellation()
        return .init(measuredAt: .now, headroomMiB: memory, freeDiskMiB: disk.map { $0 / 1_048_576 }, items: items)
    }
}

extension FadedModelRegistry {
    struct Entry {
        let use: Use
        let item: AssistantCapabilities.Item
    }

    static var installedText: [PhoneModels.TextOption] {
        PhoneModels.textOptions.filter { PhoneModels.isReady($0.id) }
    }

    @MainActor static func chatImage(preferred: String) -> StudioImageModel? {
        if let model = StudioImageModel(rawValue: preferred), model.isInstalled { return model }
        return StudioImageModel.allCases.first(where: \.isInstalled)
    }

    @MainActor static func chatVideo(preferred: PhoneVideoStudio.Engine) -> PhoneVideoStudio.Engine? {
        preferredAvailable(preferred, alternatives: PhoneVideoStudio.Engine.allCases) {
            PhoneVideoStudio.isInstalled($0)
        }
    }

    static func textVideoMode(_ catalog: PCStudioVideoCatalog) -> PCStudioVideoCatalog.Mode? {
        catalog.modes.first { $0.photos == 0 && $0.ready && !$0.id.isEmpty }
    }

    @MainActor static func pcInventory(_ models: [V2Models.Entry]) -> [Entry] {
        unique(models).map { model in
            let eligible = PCModelSelection.usable(model)
            let detail = eligible ? (model.loaded ? "Indlæst" : "Ikke indlæst") :
                (model.requiresImageForChat ? "Kræver et billede" : "Ikke klar til tekstchat")
            return Entry(use: .chat, item: .init(id: model.id, name: model.label, location: "PC",
                        state: eligible ? .ready : .missing, detail: detail))
        }
    }

    @MainActor static func phoneInventory(headroom: UInt64) -> [Entry] {
        var entries: [Entry] = []
        func add(_ use: Use, _ id: String, _ name: String, installed: Bool, required: UInt64? = nil,
                 busy: Bool = false, detail: String? = nil) {
            let state = AssistantCapabilities.modelState(installed: installed, requiredMiB: required,
                headroomMiB: headroom, busy: busy || LocalCompute.isRunning)
            entries.append(Entry(use: use, item: .init(id: id, name: name, location: "iPhone",
                state: state, detail: detail ?? use.destination)))
        }
        for option in installedText {
            add(.chat, option.id, option.name, installed: true, required: PhoneModels.minimumMemory(for: option.id))
        }
        for model in StudioImageModel.allCases {
            add(.image, model.id, model.title, installed: model.isInstalled, required: model.minimumWorkingMemoryMiB)
        }
        let video = PhoneVideoStudio.shared
        for engine in PhoneVideoStudio.Engine.allCases {
            let current = video.engine == engine
            add(.video, current ? "video.phone" : "video.phone." + engine.rawValue, engine.title,
                installed: PhoneVideoStudio.isInstalled(engine),
                required: engine == .fastWan ? 6_000 : video.length.baseWanMinimumMiB,
                busy: video.busy, detail: current ? "Valgt i Videostudiet" : "Kan vælges i Videostudiet")
        }
        let song = PhoneSongStudio.shared
        add(.song, "song.phone", "ACE-Step", installed: song.installed, required: 3_800, busy: song.busy)
        let voices = AgentVoiceDownload.shared
        add(.voice, "stemme-supertonic-original", "Supertonic 3", installed: voices.installed)
        for pack in NativeVoicePack.allCases {
            add(.voice, "stemme-native-" + pack.rawValue, pack.name, installed: pack.installed,
                busy: voices.installing == pack)
        }
        for model in AgentWhisper.Model.allCases {
            add(.dictation, "whisper-" + model.rawValue, "Whisper · " + model.title, installed: model.installed)
        }
        return entries
    }
}
