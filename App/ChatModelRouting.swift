import SwiftUI

enum ChatComputeLocation: String, CaseIterable, Codable, Sendable {
    case phone = "iPhone"
    case pc = "PC"
    case cloud = "Cloud"

    // Read only the active catalog. A PC refresh can finish after the user switches devices.
    func options(phone: @autoclosure () -> [ModelRouter.Candidate],
                 pc: @autoclosure () -> [V2Models.Entry],
                 connectedCloud: @autoclosure () -> [ChatModelOption]) -> [ChatModelOption] {
        switch self {
        case .phone:
            return phone().filter(\.ready).map { ChatModelOption(source: .phone, modelID: $0.id, title: $0.name) }
        case .pc:
            return pc().filter(PCModelSelection.usable).map { ChatModelOption(source: .pc, modelID: $0.id, title: $0.label) }
        case .cloud:
            return connectedCloud()
        }
    }
}

struct ChatRouteChoice: Codable, Equatable, Sendable {
    var location: ChatComputeLocation = .phone
    var phoneModelID: String?
    var pcModelID: String?
    var cloudSource: ChatView.ReplySource?
    var cloudModelID: String?

    var usesAuto: Bool {
        switch location {
        case .phone: phoneModelID == nil
        case .pc: pcModelID == nil
        case .cloud: false
        }
    }

    mutating func select(_ source: ChatView.ReplySource, modelID: String?) {
        location = source.location
        switch location {
        case .phone: phoneModelID = modelID
        case .pc: pcModelID = modelID
        case .cloud:
            cloudSource = source
            cloudModelID = modelID
        }
    }
}

extension ChatView {
    enum ReplySource: String, CaseIterable, Codable, Sendable {
        case phone = "Telefon"
        case pc = "PC"
        case grok = "Grok"
        case composio = "Composio"
        case nvidia = "NVIDIA"
        case openrouter = "OpenRouter"
        case openAI = "OpenAI"
        case anthropic = "Claude"

        var location: ChatComputeLocation {
            switch self {
            case .phone: .phone
            case .pc: .pc
            default: .cloud
            }
        }

        var icon: String {
            switch location {
            case .phone: "iphone"
            case .pc: "desktopcomputer"
            case .cloud: "cloud"
            }
        }
    }

    var chatRouteModelTitle: String? {
        guard !demo else { return nil }
        return inFlightAutoRoute?.candidate.name ?? currentModelTitle
    }

    var initialRouteChoice: ChatRouteChoice {
        var choice = ChatRouteChoice()
        if !autoRouterEnabled {
            let preferred = PhoneModels.effectiveModelID(phoneModel)
            if PhoneModels.isReady(preferred) { choice.phoneModelID = preferred }
            choice.pcModelID = PCModelSelection.saved(for: api as? LiveAPI)
        }
        return choice
    }

    var chatModelSelectionButton: some View {
        let hasPCCatalog = api is LiveAPI && !legacyChat
        let pcSetup: (() -> Void)? = hasPCCatalog ? { showPCModelSetup = true } : (api == nil ? reconnectPC : nil)
        let pcHint: String?
        if api == nil {
            pcHint = "PC’en er offline."
        } else if modelsLoading {
            pcHint = "Henter PC’ens modeller…"
        } else if pcEngineOffline {
            pcHint = pcEngineOfflineMessage
        } else if legacyChat {
            pcHint = "Auto bruger PC’ens standardmodel (v1)."
        } else {
            pcHint = modelsError
        }
        return ChatModelSelectionButton(
            showing: $choosingChatModel, effort: $chatEffort, location: routeChoice.location, title: currentModelTitle,
            source: effectiveReplySource, selectedModelID: resolvedRoute.modelID, options: scopedModelOptions,
            blocked: task != nil, automatic: routeChoice.usesAuto,
            pcEntries: models, pcScope: (api as? LiveAPI)?.queueTargetID ?? "offline", pcHint: pcHint,
            pcSetupTitle: hasPCCatalog ? "Se hele PC-kataloget" : "Forbind til PC",
            onOpen: { composerFocused = false; if routeChoice.location == .pc && !modelsLoading { Task { await loadModels() } } },
            onChoose: { chooseChatModel($0.source, modelID: $0.modelID) },
            onAuto: { chooseChatModel(routeChoice.location == .pc ? .pc : .phone) },
            onPhoneSetup: { showPhoneModelSetup = true }, onPCSetup: pcSetup,
            onCloudSetup: { showCloudConnections = true }
        )
    }

    private var currentModelTitle: String {
        if routeChoice.usesAuto { return "Auto" }
        let route = resolvedRoute
        if let match = scopedModelOptions.first(where: { $0.source == route.source && $0.modelID == route.modelID }) {
            return routeChoice.location == .cloud ? "\(match.source.rawValue) · \(match.title)" : match.title
        }
        if routeChoice.location == .cloud && routeChoice.cloudSource == nil { return "Vælg en cloudmodel" }
        let title = route.modelID ?? route.source.rawValue
        return "\(title) · ikke klar"
    }

    private var scopedModelOptions: [ChatModelOption] {
        routeChoice.location.options(phone: phoneRoutingCandidates,
                                     pc: api != nil && !modelsLoading && !pcEngineOffline ? models : [],
                                     connectedCloud: connectedCloudModelOptions)
    }

    private var connectedCloudModelOptions: [ChatModelOption] {
        var options: [ChatModelOption] = []
        if cloudKeyAvailable {
            options.append(ChatModelOption(source: .grok, modelID: nil, title: GrokAPI.requestedModelID))
        }
        if composioCloud.allows("deepseek") {
            options.append(ChatModelOption(source: .composio, modelID: "deepseek-chat", title: "DeepSeek"))
            options.append(ChatModelOption(source: .composio, modelID: "deepseek-reasoner", title: "DeepSeek · Tænk grundigt"))
        }
        if composioCloud.allows("grok") {
            options.append(ChatModelOption(source: .composio, modelID: "grok-4.7", title: "Grok"))
        }
        if nvidiaCloud.enabled {
            options += nvidiaCloud.models.map { ChatModelOption(source: .nvidia, modelID: $0, title: NvidiaCloud.title($0)) }
        }
        if openRouterCloud.enabled {
            options += openRouterCloud.models.map { ChatModelOption(source: .openrouter, modelID: $0, title: OpenRouterCloud.title($0)) }
        }
        for provider in DirectCloudProvider.allCases {
            let source: ReplySource = provider == .openAI ? .openAI : .anthropic
            options += directCloud.models(for: provider).map {
                ChatModelOption(source: source, modelID: $0, title: provider.modelTitle($0))
            }
        }
        return options
    }
}
