import Foundation

@MainActor enum AssistantCapabilityProbe {
    static func inspect(api: LiveAPI?, actions: Set<AssistantToolCatalog.ID>) async throws -> AssistantCapabilities {
        let memory = LocalCompute.headroom / 1_048_576
        let disk = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        var items = PhoneModels.textOptions.filter { PhoneModels.isReady($0.id) }.prefix(20).map { option in
            AssistantCapabilities.Item(id: option.id, name: option.name, location: "iPhone", state:
                AssistantCapabilities.modelState(installed: true, requiredMiB: GGUFPhoneModel.installed(id: option.id)?.memoryEstimateMiB,
                            headroomMiB: memory, busy: LocalCompute.isRunning), detail: "Hentet; genkontrollér RAM ved start")
        }
        for model in StudioImageModel.allCases {
            items.append(.init(id: model.id, name: model.title, location: "iPhone", state:
                AssistantCapabilities.modelState(installed: model.isInstalled, requiredMiB: model.minimumWorkingMemoryMiB,
                                                 headroomMiB: memory, busy: LocalCompute.isRunning), detail: "Billedmodel"))
        }
        items.append(.init(id: "song.phone", name: "ACE-Step", location: "iPhone",
                           state: AssistantCapabilities.modelState(installed: PhoneSongStudio.shared.installed, requiredMiB: 3_800,
                                headroomMiB: memory, busy: PhoneSongStudio.shared.busy || LocalCompute.isRunning),
                           detail: "Sangmotor; RAM kontrolleres ved start"))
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
                    items += models.models.prefix(20).map { .init(id: $0.id, name: $0.label, location: "PC", state: $0.available ? .ready : .missing, detail: $0.loaded ? "Indlæst" : "Ikke indlæst") }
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
