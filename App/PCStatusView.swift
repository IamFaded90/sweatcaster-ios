// Read-only diagnostics for features of the currently paired PC.

import Foundation
import SwiftUI
import UIKit

struct PCStatusView: View {
    let api: LiveAPI?
    let commentaryEnabled: Bool
    @Environment(\.fadedPalette) private var palette
    @State private var refreshCount = 0
    @State private var reportCopied = false
    @State private var liveTarget: String?
    @State private var snapshot: Snapshot?
    @State private var setupResult: PCSetupReceipt?
    @State private var samples: [ConnectionSample] = []

    private struct Request: Equatable {
        let targetID: String?
        let commentaryEnabled: Bool
        let refreshCount: Int
    }

    private struct Snapshot {
        let request: Request
        let checkedAt: Date
        let rows: [PCFeatureCheck.Row]
    }

    private struct ConnectionSample: Identifiable, Sendable {
        let id = UUID()
        let profile: ConnectionProfile
        let checkedAt = Date.now
        let milliseconds: Int?

        var status: String { milliseconds.map { "Svar på \($0) ms" } ?? "Intet svar" }
    }

    private var request: Request {
        .init(targetID: api?.queueTargetID, commentaryEnabled: commentaryEnabled, refreshCount: refreshCount)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.section) {
                MuseIllustratedHeader(api == nil ? "Forbind\ndin PC." : "Fra iPhone\ntil PC.", pose: .pc)
                if let api {
                    selectedPCHeader(api)
                    FadedPrimaryButton("Se og styr PC’en", icon: "play.desktopcomputer") {
                        liveTarget = api.queueTargetID
                    }
                    PCLiveMetrics(api: api, refreshCount: refreshCount)
                    PCSetupOverview(api: api, refreshCount: refreshCount, status: $setupResult)
                    if let snapshot, snapshot.request == request {
                        ForEach(snapshot.rows) { row in featureRow(row) }
                        Text("Tjekket \(snapshot.checkedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(palette.secondary)
                    } else {
                        LoadingSkeleton(label: "Tjekker øvrige funktioner på PC’en…")
                    }
                } else {
                    FadedEmptyState(icon: "link.badge.plus", title: "Ingen parret PC",
                                    detail: "Gå til Indstillinger → Forbindelse for at parre din PC.")
                }
                reportActions
            }
            .padding(FadedSpacing.edge)
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .navigationTitle("PC-status")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Tjek PC'en igen", systemImage: "arrow.clockwise") { refreshCount += 1 }
                .disabled(api == nil)
        }
        .task(id: request) { await refresh() }
        .fullScreenCover(isPresented: Binding(get: { liveTarget != nil }, set: { if !$0 { liveTarget = nil } })) {
            if let api, api.queueTargetID == liveTarget {
                AgentRemoteDesktop(api: api, botName: "Manuel PC-styring", bot: nil)
                    .id(api.queueTargetID)
            }
        }
        .onChange(of: request.targetID) { _, _ in liveTarget = nil }
    }

    private var reportActions: some View {
        FadedCard(size: .compact) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("Fejlrapport")
                // S19: delevejen bruger den samme rensede rapport som kopiér-knappen.
                ShareLink(item: sanitizedErrorReport) {
                    Label("Del fejlstatus", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                }
                // 11E (Runde B): kopiér den samme rapport med ét tryk.
                // Rapporten renses først (se sanitizedErrorReport), så
                // nøgler, tokens og lange hemmelige strenge aldrig kopieres.
                Button(reportCopied ? "Fejlrapport kopieret" : "Kopiér fejlrapport",
                       systemImage: reportCopied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = sanitizedErrorReport
                    reportCopied = true
                }
                .frame(minHeight: 44)
                Text("Rapporten indeholder kun versioner og status — ingen nøgler eller adgangskoder.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }

    private var statusReport: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "ukendt"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "ukendt"
        let current = snapshot.flatMap { api != nil && $0.request == request ? $0 : nil }
        let setup = setupResult.flatMap {
            $0.targetID == request.targetID && $0.refreshCount == request.refreshCount ? $0.result : nil
        }
        let sample = current == nil ? nil : samples.first
        let pcVersion = (setup?.pcVersion).flatMap { value in
            value.range(of: #"^[0-9]+(?:\.[0-9]+){0,3}$"#, options: .regularExpression) == nil ? nil : value
        }
        var lines = ["FadedAI · Fejlstatus", "iPhone \(version) (build \(build))",
                     "PC-version \(pcVersion ?? "ukendt")", "Forbindelse · \(sample?.status ?? "ikke målt")"]
        lines += (current?.rows ?? []).map { "\($0.feature.title) · \($0.status)" }
        if let setup { lines += setup.reportLines }
        return lines.joined(separator: "\n")
    }

    /// 11E: statusReport bygges kun af versioner og statustekster, men
    /// renses alligevel som et ekstra værn, før den kopieres: alt, der
    /// ligner en nøgle/et token (nøgleord + værdi, Bearer-strenge og lange
    /// hex/base64-strenge), erstattes med "[skjult]".
    private var sanitizedErrorReport: String {
        var text = statusReport
        let patterns = [
            #"(?i)(token|nøgle|key|secret|password|adgangskode)\s*[:=]\s*\S+"#,
            #"(?i)bearer\s+\S+"#,
            #"\b[0-9a-fA-F]{32,}\b"#,
            #"\b[A-Za-z0-9_\-]{40,}\b"#
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(of: pattern, with: "[skjult]", options: .regularExpression)
        }
        return text
    }

    // Board 08, screen 01: the selected PC is identified at the top with pairing,
    // route and the latest measurement. The status badge only turns green from an
    // actual successful measurement, so a powered-off PC never looks live.
    private func selectedPCHeader(_ api: LiveAPI) -> some View {
        let latest = snapshot?.request == request ? samples.first : nil
        return FadedCard(size: .compact, accent: palette.iris) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                HStack(spacing: 10) {
                    Image(systemName: "desktopcomputer").font(.title2)
                        .foregroundStyle(palette.iris).frame(width: 42, height: 42)
                        .background(palette.raised, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Parret PC").font(.headline)
                        Text(api.server.profile.route).font(.subheadline).foregroundStyle(palette.secondary)
                    }
                    Spacer(minLength: 0)
                    if let latest {
                        FadedBadge(latest.milliseconds == nil ? "Intet svar" : "Svarede",
                                   tone: latest.milliseconds == nil ? .warning : .success)
                    } else {
                        ProgressView().accessibilityLabel("Måler forbindelsen")
                    }
                }
                if let latest {
                    Text("\(latest.checkedAt.formatted(date: .omitted, time: .shortened)) · \(latest.status)")
                        .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                    if latest.milliseconds == nil {
                        Label("Tjek, at PC’en er tændt, og at FadedAI kører.", systemImage: "network.slash")
                            .font(.subheadline).foregroundStyle(palette.warning)
                    }
                    if samples.count > 1 {
                        DisclosureGroup {
                            ForEach(samples) { sample in
                                Text("\(sample.checkedAt.formatted(date: .omitted, time: .shortened)) · \(sample.status)")
                                    .font(.footnote.monospacedDigit()).foregroundStyle(palette.secondary)
                            }
                        } label: {
                            HStack {
                                Text("Svartider")
                                Spacer()
                                latencyHistory
                            }
                        }.frame(minHeight: 44, alignment: .leading)
                    }
                } else {
                    Text("Måler forbindelsen…").font(.caption).foregroundStyle(palette.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // Ældste til venstre. Et manglende svar er aldrig en måling på nul ms.
    private var latencyHistory: some View {
        let peak = max(1, samples.compactMap(\.milliseconds).max() ?? 1)
        return HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(samples.reversed())) { sample in
                if let ms = sample.milliseconds {
                    Capsule().fill(LinearGradient(colors: [palette.lime, palette.cyan],
                                                  startPoint: .top, endPoint: .bottom))
                        .frame(width: 9, height: max(3, 26 * CGFloat(ms) / CGFloat(peak)))
                } else {
                    Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(palette.warning)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func featureRow(_ row: PCFeatureCheck.Row) -> some View {
        FadedCard(size: .compact, accent: row.tone.color(in: palette)) {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedDetailText(row.detail)
                    if let next = row.next { FadedDetailText(next) }
                }.padding(.top, FadedSpacing.s)
            } label: {
                VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                    Label(row.feature.title, systemImage: row.feature.icon).font(FadedTypography.action)
                    FadedBadge(row.status, tone: row.tone)
                }.frame(minHeight: 44, alignment: .leading)
            }
        }
    }

    @MainActor private func refresh() async {
        let requested = request
        guard let api, api.queueTargetID == requested.targetID else { return }
        async let rows = PCFeatureCheck.measure(api: api, commentaryEnabled: requested.commentaryEnabled)
        async let sample = measureConnection(api.server)
        let (measuredRows, measuredConnection) = await (rows, sample)
        guard !Task.isCancelled, requested == request else { return }
        if snapshot?.request.targetID != requested.targetID { samples.removeAll() }
        samples = [measuredConnection] + Array(samples.prefix(4))
        snapshot = .init(request: requested, checkedAt: .now, rows: measuredRows)
    }

    @MainActor private func measureConnection(_ server: Server) async -> ConnectionSample {
        do {
            return .init(profile: server.profile, milliseconds: try await Model.probe(server))
        } catch {
            if !Task.isCancelled { AppDiagnostics.record(error) }
            return .init(profile: server.profile, milliseconds: nil)
        }
    }
}

struct PCSetup: Decodable, Sendable {
    let desktops, image, lumiImage, web, gmail: String
    let pcVersion: String?

    var reportLines: [String] {
        let known = ["ready": "Klar", "responding": "Svarer", "missingImage": "AIO Sandbox mangler",
                     "missingModel": "Model mangler", "offline": "Intet svar", "missingProject": "Composio mangler",
                     "signIn": "Kræver login", "enableAgent": "Vælg agent", "unsupported": "Kræver opdatering"]
        return [("Agentcomputere", desktops), ("Chatbilleder", image), ("Lumi-billeder", lumiImage),
                ("Websøgning", web), ("Gmail", gmail)].map { "\($0.0) · \(known[$0.1] ?? "Ukendt")" }
    }
}

private struct PCSetupReceipt {
    let targetID: String
    let refreshCount: Int
    let result: PCSetup
}

private struct PCSetupOverview: View {
    let api: LiveAPI
    let refreshCount: Int
    @Environment(\.scenePhase) private var phase
    @Binding var status: PCSetupReceipt?
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            FadedSectionHeader("Tjek opsætning", detail: "Se, hvilke tjenester der er klar, og hvad du kan gøre, hvis noget mangler.")
            PCImageEngineStatusRow(api: api, refreshCount: refreshCount)
            if let receipt = status, receipt.targetID == api.queueTargetID, receipt.refreshCount == refreshCount {
                let status = receipt.result
                FadedCard(size: .compact) {
                    VStack(alignment: .leading, spacing: FadedSpacing.m) {
                        service("Agenternes computere", icon: "desktopcomputer", state: status.desktops,
                                detail: "Docker og AIO Sandbox er tilgængelige.",
                                offline: "Åbn Docker Desktop på PC’en, og vent til den er klar.")
                        service("Billeder fra Chat", icon: "photo", state: status.image, detail: "ComfyUI kan se Stable Diffusion 1.5.")
                        service("Lumis billedmodel", icon: "photo.on.rectangle", state: status.lumiImage, detail: "ComfyUI kan se Lumis billedmodel.")
                        service("Websøgning", icon: "magnifyingglass", state: status.web, detail: "SearXNG svarer på PC’en.",
                                offline: "Tjek, at SearXNG kører i Docker på PC’en.")
                        service("Gmail-aftaler", icon: "calendar.badge.envelope", state: status.gmail, detail: "Gmail er tilsluttet, og en agent er valgt.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let notice {
                FadedDetailText(notice)
            } else {
                LoadingSkeleton(label: "Tjekker Docker, billedmodeller, websøgning og Gmail…")
            }
        }
        .task(id: "\(api.queueTargetID):\(phase == .active):\(refreshCount)") {
            guard phase == .active else { return }
            await refresh()
        }
        .onDisappear {
            if status?.targetID == api.queueTargetID { status = nil }
        }
    }

    private func service(_ title: String, icon: String, state: String, detail: String,
                         offline: String = "Start ComfyUI på PC’en, og prøv igen.") -> some View {
        let message: String
        let label: String
        let tone: FadedStatusTone
        switch state {
        case "ready":
            (label, message, tone) = ("Klar", detail, .success)
        case "responding":
            (label, message, tone) = ("Svarer", detail, .success)
        case "missingImage":
            (label, message, tone) = ("AIO Sandbox mangler", "Hent AIO Sandbox fra FadedAI-opsætningen på PC’en.", .warning)
        case "missingModel":
            (label, message, tone) = ("Model mangler", "Hent den valgte model til ComfyUI på PC’en.", .warning)
        case "offline":
            (label, message, tone) = ("Intet svar", offline, .warning)
        case "missingProject":
            (label, message, tone) = ("Kræver opsætning", "Åbn Forbind Composio i FadedAI på PC’en.", .warning)
        case "signIn":
            (label, message, tone) = ("Kræver login", "Åbn agentens computer, vælg Gmail-aftaler, og log ind.", .warning)
        case "enableAgent":
            (label, message, tone) = ("Vælg en agent", "Åbn Gmail-aftaler på agentens computer, og slå aftalesøgning til.", .info)
        case "unsupported":
            (label, message, tone) = ("Kræver opdatering", "Opdatér FadedAI på PC’en.", .warning)
        default:
            (label, message, tone) = ("Kunne ikke tjekkes", "Tjek forbindelsen på PC’en, og prøv igen.", .info)
        }
        return VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            Label(title, systemImage: icon).font(FadedTypography.action)
            FadedBadge(label, tone: tone)
            FadedDetailText(message)
        }
    }

    @MainActor private func refresh() async {
        status = nil
        notice = nil
        do {
            let result = try await api.pcSetup()
            guard !Task.isCancelled else { return }
            status = .init(targetID: api.queueTargetID, refreshCount: refreshCount, result: result)
        } catch let APIError.http(code, _) where code == 404 {
            guard !Task.isCancelled else { return }
            notice = "Opdatér FadedAI på PC’en for at bruge opsætningstjekket."
        } catch {
            guard !Task.isCancelled else { return }
            notice = "PC’en kunne ikke tjekke opsætningen. Tjek forbindelsen, og prøv igen."
        }
    }
}

private enum PCImageEngineState: String, Decodable {
    case checking, ready, starting, offline, gpuError, unresponsive, needsUpdate, pcUnavailable

    var title: String {
        switch self {
        case .checking: "Tjekker billedmotor"
        case .ready: "Billedmotor klar"
        case .starting: "Billedmotor starter"
        case .offline: "Billedmotor kører ikke"
        case .gpuError: "Grafikkortfejl i billedmotoren"
        case .unresponsive: "Billedmotor svarer ikke"
        case .needsUpdate: "Billedstatus kræver opdatering"
        case .pcUnavailable: "Billedstatus utilgængelig"
        }
    }

    var detail: String? {
        switch self {
        case .checking, .ready: nil
        case .starting: "Vent et øjeblik. Status opdateres automatisk."
        case .offline: "Åbn FadedAI med genvejen på PC’en, og tjek igen."
        case .gpuError: "Luk tunge grafikopgaver, og genstart ComfyUI på PC’en, når billedkøen er tom."
        case .unresponsive: "Vent på igangværende opgaver, og tjek igen. Se ComfyUI på PC’en, hvis det fortsætter."
        case .needsUpdate: "Opdatér FadedAI på PC’en for at se billedmotorens status."
        case .pcUnavailable: "Tjek, at FadedAI kører på din parrede PC."
        }
    }

    var tone: FadedStatusTone {
        switch self {
        case .ready: .success
        case .checking, .starting, .needsUpdate: .info
        case .gpuError: .error
        case .offline, .unresponsive, .pcUnavailable: .warning
        }
    }
}

struct PCImageEngineStatusRow: View {
    let api: LiveAPI
    var refreshCount = 0
    @Environment(\.scenePhase) private var phase
    @State private var status = PCImageEngineState.checking
    @State private var retries = 0

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            FadedBadge(status.title, tone: status.tone)
                .accessibilityAddTraits(.updatesFrequently)
            if let detail = status.detail { FadedDetailText(detail) }
            if status != .checking {
                Button("Tjek billedmotor igen", systemImage: "arrow.clockwise") { retries += 1 }
                    .frame(minHeight: 44)
            }
        }
        .task(id: "\(api.queueTargetID):\(phase == .active):\(refreshCount):\(retries)") {
            guard phase == .active else { return }
            await checkEngine()
        }
    }

    @MainActor private func checkEngine() async {
        struct Sample: Decodable { let state: PCImageEngineState }
        status = .checking
        for attempt in 0...12 {
            do {
                let sample: Sample = try await api.moduleJSON("pc-image-engine", timeout: 6, maximumBytes: 512)
                try Task.checkCancellation()
                status = sample.state
                guard status == .starting, attempt < 12 else { return }
                try await Task.sleep(for: .seconds(5))
            } catch let APIError.http(code, _) where code == 404 {
                if !Task.isCancelled { status = .needsUpdate }
                return
            } catch {
                if !Task.isCancelled { status = .pcUnavailable }
                return
            }
        }
    }
}

private enum PCFeatureCheck {
    enum Feature: String, CaseIterable, Hashable, Sendable {
        case chat, video, code, hub, memory

        var title: String {
            switch self {
            case .chat: "Chat"
            case .video: "Video"
            case .code: "Code Bot"
            case .hub: "Agent-Hub"
            case .memory: "Hukommelse"
            }
        }

        var icon: String {
            switch self {
            case .chat: "bubble.left"
            case .video: "film"
            case .code: "chevron.left.forwardslash.chevron.right"
            case .hub: "person.2"
            case .memory: "brain"
            }
        }
    }

    struct Row: Identifiable {
        let feature: Feature
        let status: String
        let tone: FadedStatusTone
        let detail: String
        let next: String?
        var id: Feature { feature }

        init(_ feature: Feature, _ status: String, _ tone: FadedStatusTone, _ detail: String, next: String? = nil) {
            self.feature = feature
            self.status = status
            self.tone = tone
            self.detail = detail
            self.next = next
        }
    }

    private enum Issue: Sendable {
        case unpaired, unreachable, unsupported, busy, unknown

        init(_ error: Error) {
            if let failure = error as? APIError {
                switch failure {
                case .token, .http(401, _), .http(403, _): self = .unpaired
                case .http(404, _), .http(405, _), .http(501, _): self = .unsupported
                case .http(503, _): self = .busy
                case .offline, .localNetwork: self = .unreachable
                case .transport(let code): self = Self.networkIssue(code)
                default: self = .unknown
                }
            } else if case .http(let status, _, _)? = error as? V2Failure {
                switch status {
                case 401, 403: self = .unpaired
                case 404, 405, 501: self = .unsupported
                case 503: self = .busy
                default: self = .unknown
                }
            } else if let failure = error as? URLError {
                self = Self.networkIssue(failure.errorCode)
            } else {
                self = .unknown
            }
        }

        private static func networkIssue(_ code: Int) -> Self {
            let unreachable: [URLError.Code] = [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                                                .notConnectedToInternet, .networkConnectionLost, .timedOut]
            return unreachable.contains(where: { $0.rawValue == code }) ? .unreachable : .unknown
        }

        func row(_ feature: Feature) -> Row {
            switch self {
            case .unpaired:
                .init(feature, "Adgang afvist", .error, "PC’en afviste forespørgslen.",
                      next: "Tjek IP og token i Indstillinger → Forbindelse.")
            case .unreachable:
                .init(feature, "Intet svar", .warning, "PC’en svarede ikke på statusmålingen.",
                      next: "Tjek PC, Wi-Fi eller Tailscale, og opdatér status.")
            case .unsupported:
                .init(feature, "Ikke tilgængelig", .info, "Denne statusrute er utilgængelig på den parrede PC.",
                      next: "Tjek PC’ens version og moduler.")
            case .busy:
                .init(feature, "Optaget", .warning, "PC’en beder appen prøve igen senere.",
                      next: "Opdatér status, når PC’en er klar.")
            case .unknown:
                .init(feature, "Ukendt", .info, "Svaret var ikke nok til at bekræfte status.",
                      next: "Opdatér status, eller se fejlloggen under Fejlfinding.")
            }
        }
    }

    private enum Probe<Value: Sendable>: Sendable {
        case answer(Value)
        case failed(Issue)

        var value: Value? {
            if case .answer(let value) = self { return value }
            return nil
        }

        var issue: Issue? {
            if case .failed(let issue) = self { return issue }
            return nil
        }
    }

    private static func read<Value: Sendable>(_ fetch: @Sendable () async throws -> Value) async -> Probe<Value> {
        do {
            try Task.checkCancellation()
            return .answer(try await fetch())
        } catch {
            return .failed(Issue(error))
        }
    }

    static func measure(api: LiveAPI, commentaryEnabled: Bool) async -> [Row] {
        let capabilities = await read { try await api.capabilities() }
        if let issue = capabilities.issue {
            switch issue {
            case .unpaired, .unreachable, .busy:
                return Feature.allCases.map { issue.row($0) }
            case .unsupported, .unknown:
                break
            }
        }

        async let videoJobs = read { try await api.jobs() }
        async let catalog = read { try await api.v2Models() }
        async let code = codeRow(api)
        async let agents = agentRows(api)
        let (jobs, models, codeStatus, agentStatus) = await (videoJobs, catalog, code, agents)
        return [chatRow(models, jobs: jobs, capabilities: capabilities.value),
                videoRow(jobs, capabilities: capabilities, commentaryEnabled: commentaryEnabled), codeStatus] + agentStatus
    }

    private static func chatRow(_ models: Probe<V2Models>, jobs: Probe<Jobs>, capabilities: Capabilities?) -> Row {
        if capabilities?.dependencies.contains(where: { $0.name == "ollama" && !$0.ready }) == true {
            return .init(.chat, "Mangler Ollama", .error, "PC’en melder Ollama utilgængelig.",
                         next: "Start eller tjek Ollama på PC’en.")
        }
        if jobs.value?.jobs.contains(where: { $0.status == .rendering }) == true {
            return .init(.chat, "Optaget", .warning, "Appen venter med PC-chat, mens PC’en renderer video.",
                         next: "Prøv igen, når videoen er færdig, eller vælg en telefonmodel.")
        }
        if case .failed(.unsupported) = models {
            return .init(.chat, "V1 mulig", .info, "PC’en giver ikke et V2-modelkatalog. Ældre versioner kan bruge V1-chat.",
                         next: "Send en almindelig PC-chatbesked for at afprøve den.")
        }
        guard let catalog = models.value else { return (models.issue ?? .unknown).row(.chat) }
        let count = PCModelSelection.installed(in: catalog).filter(PCModelSelection.usable).count
        guard count > 0 else {
            return .init(.chat, "Mangler model", .error, "Kataloget viser ingen tilgængelig tekstmodel.",
                         next: "Installér en chatmodel via Ollama på PC’en, og opdatér status.")
        }
        let detail = count == 1 ? "PC’en viser én tilgængelig chatmodel." : "PC’en viser \(count) tilgængelige chatmodeller."
        guard jobs.value != nil else {
            return .init(.chat, "Kan ikke bekræftes", .info, detail,
                         next: "Videokøens status kunne ikke læses. Opdatér status, eller prøv en PC-chatbesked.")
        }
        return .init(.chat, "Klar", .success, detail)
    }

    private static func videoRow(_ jobs: Probe<Jobs>, capabilities: Probe<Capabilities>, commentaryEnabled: Bool) -> Row {
        guard let info = capabilities.value else { return (capabilities.issue ?? .unknown).row(.video) }
        let required: Set<String> = commentaryEnabled ? Capabilities.requiredDependencies : ["ffmpeg", "ffprobe"]
        let missing = info.missingRequired.filter { required.contains($0.name) }.map(\.name).sorted()
        if !missing.isEmpty {
            return .init(.video, "Mangler \(missing.joined(separator: ", "))", .error,
                         "PC’en melder en nødvendig videokomponent utilgængelig.",
                         next: "Tjek komponenterne på PC’en. Uden kommentator kræves kun ffmpeg og ffprobe.")
        }
        guard info.limit > 0, !info.moods.isEmpty else {
            return .init(.video, "Ikke klar", .warning, "PC’en tillader ingen klip eller tilbyder ingen videostilarter.",
                         next: "Tjek PC’ens videoopsætning.")
        }
        guard let queue = jobs.value else { return (jobs.issue ?? .unknown).row(.video) }
        let active = queue.jobs.filter { $0.status.active && $0.status != .queued }.count
        if active > 0 {
            return .init(.video, "Optaget", .warning,
                         active == 1 ? "Ét videojob behandles." : "\(active) videojobs behandles.",
                         next: "Åbn Video → Jobs for at følge arbejdet.")
        }
        guard required.isSubset(of: Set(info.dependencies.map(\.name))) else {
            return .init(.video, "Kan ikke bekræftes", .info, "PC’en rapporterer kun nogle af videokomponenterne.",
                         next: "Tjek den aktuelle opskrift i Video Studio.")
        }
        let detail = commentaryEnabled ? "Videokomponenterne til opskriften med kommentator svarer."
            : "ffmpeg og ffprobe er klar til video uden kommentator."
        return .init(.video, "Klar", .success, detail)
    }

    private static func codeRow(_ api: LiveAPI) async -> Row {
        let batches = await read { try await api.codeBatches() }
        if let list = batches.value {
            let active = list.jobs.filter { ["queued", "running"].contains($0.status) }.count
            let detail = active > 0 ? "Batchkøen svarer og har \(active) job i kø eller under behandling."
                : "Batchkøen svarer. PC’en oplyser ikke, hvilke repoer der er godkendt."
            return .init(.code, active > 0 ? "Optaget" : "Batchkø klar", active > 0 ? .warning : .success, detail,
                         next: "Se filvalg og repo under Code Bot.")
        }
        guard case .failed(.unsupported) = batches else { return (batches.issue ?? .unknown).row(.code) }
        let workspace = await read { try await api.v2CodeWorkspace() }
        guard let files = workspace.value?.files else {
            if case .failed(.unsupported) = workspace {
                return .init(.code, "Mangler PC-modul", .error, "Hverken batchkø eller filområdet svarer på de kendte ruter.",
                             next: "Tjek Code Bot-modulet og PC’ens version.")
            }
            return (workspace.issue ?? .unknown).row(.code)
        }
        return .init(.code, "Kun filområde", .info, "Filområdet svarer med \(files.count) filer. Batchkøen er utilgængelig.",
                     next: "Brug Code Bot til enkeltfiler, eller tjek PC’ens batchmodul.")
    }

    private static func agentRows(_ api: LiveAPI) async -> [Row] {
        let hub = await read { try await api.v2Hub() }
        guard let snapshot = hub.value else {
            let issue = hub.issue ?? .unknown
            return [issue.row(.hub),
                    .init(.memory, "Ukendt", .info, "Hukommelsen kræver en agent, som appen kan finde i Agent-Hub.")]
        }
        let count = snapshot.summary.active_agents
        let hubRow: Row = count > 0
            ? .init(.hub, "Klar", .success, count == 1 ? "PC’en melder én aktiv agent." : "PC’en melder \(count) aktive agenter.")
            : .init(.hub, "Ingen aktive agenter", .info, "Agent-Hub svarer. Ingen agenter er aktive lige nu.")
        guard let agent = snapshot.agents.first(where: { $0.status != .offline }) ?? snapshot.agents.first else {
            return [hubRow, .init(.memory, "Ukendt", .info, "Agent-Hub viser ingen agent, hvis hukommelse kan tjekkes.")]
        }
        let memory = await read { try await api.v2Memory(agentID: agent.id).items.isEmpty }
        guard let empty = memory.value else {
            if case .failed(.unsupported) = memory {
                return [hubRow, .init(.memory, "Ikke bekræftet", .info, "PC’en tilbyder ikke hukommelsesruten for den testede agent.",
                                      next: "Tjek hukommelsesopsætningen på PC’en.")]
            }
            return [hubRow, (memory.issue ?? .unknown).row(.memory)]
        }
        return [hubRow, .init(.memory, "Kan læses", .success,
                              empty ? "Hukommelsen svarer for én agent og returnerer ingen poster på første side."
                                    : "Hukommelsen svarer og indeholder poster for én agent.")]
    }
}
