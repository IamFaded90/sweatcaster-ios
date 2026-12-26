import EventKit
import CoreTransferable
import Foundation
import ImageIO
import Observation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ConnectorStatus: Equatable {
    case ready, selected(Int), unavailable

    var title: String {
        switch self {
        case .ready: "Klar til at vælge"
        case .selected(let count): "\(count) valgt"
        case .unavailable: "Ikke tilgængelig"
        }
    }
}

struct ConnectorItem: Identifiable, Sendable {
    let id: UUID
    let name: String
    let size: Int
}

@MainActor protocol Connector: AnyObject {
    var id: String { get }
    var name: String { get }
    var icon: String { get }
    var status: ConnectorStatus { get }

    func connect() async throws
    func disconnect() async
    func list(path: String) async throws -> [ConnectorItem]
    func search(query: String) async throws -> [ConnectorItem]
    func fetch(id: UUID) async throws -> Data
    func upload(data: Data, path: String) async throws
}

private enum PickerConnectorError: Error, Equatable {
    case invalidFile, tooLarge, unknownItem, selectionOnly, readOnly
}

private struct ConnectorPhoto: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let url = received.file
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw PickerConnectorError.invalidFile }
            guard let size = values.fileSize, (1...80_000_000).contains(size) else { throw PickerConnectorError.tooLarge }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                throw PickerConnectorError.invalidFile
            }
            return ConnectorPhoto(data: try jpegPreview(from: source))
        }
    }

    static func preview(for data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let identifier = CGImageSourceGetType(source), UTType(identifier as String)?.conforms(to: .image) == true,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              (1...12_000).contains(width), (1...12_000).contains(height), width * height <= 80_000_000 else {
            return nil
        }
        return try? jpegPreview(from: source)
    }

    private static func jpegPreview(from source: CGImageSource) throws -> Data {
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 640
        ] as CFDictionary) else { throw PickerConnectorError.invalidFile }
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw PickerConnectorError.invalidFile
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw PickerConnectorError.invalidFile }
        return bytes as Data
    }
}

@MainActor @Observable final class PickerConnector: Connector {
    enum Source { case photos, files }

    struct Record: Identifiable {
        let item: ConnectorItem
        let data: Data
        let photoPreview: Data?
        var id: UUID { item.id }
    }

    let source: Source
    var showPicker = false
    private(set) var records: [Record] = []
    private(set) var notice: String?
    private(set) var loading = false
    private var readTask: Task<Void, Never>?

    init(source: Source) { self.source = source }

    var id: String { source == .photos ? "apple-photos" : "icloud-files" }
    var name: String { source == .photos ? "Apple Fotos" : "Filer" }
    var icon: String { source == .photos ? "photo.on.rectangle" : "folder" }
    var status: ConnectorStatus { records.isEmpty ? .ready : .selected(records.count) }

    func connect() async throws { showPicker = true }

    func disconnect() async {
        readTask?.cancel()
        readTask = nil
        showPicker = false
        records = []
        notice = nil
        loading = false
    }

    func list(path: String) async throws -> [ConnectorItem] {
        guard path.isEmpty || path == "/" else { throw PickerConnectorError.selectionOnly }
        return records.map(\.item)
    }

    func search(query: String) async throws -> [ConnectorItem] {
        let items = try await list(path: "")
        return query.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    func fetch(id: UUID) async throws -> Data {
        guard let record = records.first(where: { $0.id == id }) else { throw PickerConnectorError.unknownItem }
        return record.data
    }

    func upload(data: Data, path: String) async throws { throw PickerConnectorError.readOnly }

    func pickPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        startRead {
            var selected: [Record] = []
            for (index, item) in items.prefix(3).enumerated() {
                try Task.checkCancellation()
                guard let photo = try await item.loadTransferable(type: ConnectorPhoto.self) else {
                    throw PickerConnectorError.invalidFile
                }
                selected.append(Self.record(name: "Foto \(index + 1)", data: photo.data, photoPreview: photo.data))
            }
            return selected
        }
    }

    func pickFile(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            startRead {
                let reader = Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    let data = try Self.readFile(url)
                    try Task.checkCancellation()
                    return (data, ConnectorPhoto.preview(for: data))
                }
                let (data, preview) = try await withTaskCancellationHandler {
                    try await reader.value
                } onCancel: {
                    reader.cancel()
                }
                return [Self.record(name: url.lastPathComponent, data: data, photoPreview: preview)]
            }
        case .failure(let error):
            guard (error as? CocoaError)?.code != .userCancelled else { return }
            AppDiagnostics.record(error)
            notice = "Filer kunne ikke åbne dit valg. Tryk på Vælg fil for at prøve igen."
        }
    }

    private func startRead(_ work: @escaping @MainActor () async throws -> [Record]) {
        readTask?.cancel()
        loading = true
        notice = nil
        readTask = Task {
            defer {
                if !Task.isCancelled {
                    loading = false
                    readTask = nil
                }
            }
            do {
                let items = try await work()
                try Task.checkCancellation()
                records = items
            } catch {
                AppDiagnostics.record(error)
                guard !Task.isCancelled else { return }
                notice = (error as? PickerConnectorError) == .tooLarge
                    ? "Filen er for stor til en lokal forhåndsvisning."
                    : "Det valgte indhold kunne ikke læses. Prøv at vælge igen."
            }
        }
    }

    private static func record(name: String, data: Data, photoPreview: Data?) -> Record {
        Record(item: ConnectorItem(id: UUID(), name: name, size: data.count), data: data, photoPreview: photoPreview)
    }

    nonisolated private static func readFile(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let limit = 5_000_000
        if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) {
            guard values.isRegularFile != false, values.isSymbolicLink != true else { throw PickerConnectorError.invalidFile }
            if let size = values.fileSize, size > limit { throw PickerConnectorError.tooLarge }
        }
        var coordinationError: NSError?
        var read: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { coordinatedURL in
            read = Result { try LocalFileStore.readBytes(from: coordinatedURL, maximumBytes: limit) }
        }
        if let coordinationError { throw coordinationError }
        guard let read else { throw PickerConnectorError.invalidFile }
        do { return try read.get() }
        catch LocalFileStore.Failure.tooLarge { throw PickerConnectorError.tooLarge }
    }
}

@MainActor struct ConnectionsView: View {
    private let onChooseNote: ((String) -> Void)?
    private let title: String
    private let showServices: Bool
    private let pcConnected: Bool?
    private let openPairing: (() -> Void)?
    private let pairingDisabled: Bool
    private let pcAPI: LiveAPI?
    @Environment(\.scenePhase) private var connectionPhase
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @Environment(\.fadedPalette) private var palette
    @State private var photos = PickerConnector(source: .photos)
    @State private var files = PickerConnector(source: .files)
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var photoToAnalyze: PickerConnector.Record?

    init(title: String = "Forbindelser", showServices: Bool = false, pcConnected: Bool? = nil, openPairing: (() -> Void)? = nil,
         pairingDisabled: Bool = false, pcAPI: LiveAPI? = nil,
         onChooseNote: ((String) -> Void)? = nil) {
        self.title = title
        self.showServices = showServices || openPairing != nil || pcAPI != nil
        self.pcConnected = pcConnected
        self.openPairing = openPairing
        self.pairingDisabled = pairingDisabled
        self.pcAPI = pcAPI
        self.onChooseNote = onChooseNote
    }

    var body: some View {
        @Bindable var photoConnector = photos
        @Bindable var fileConnector = files
        ScrollView {
            VStack(alignment: .leading, spacing: FadedSpacing.action) {
                if onChooseNote == nil && showServices {
                    connectionCenter
                } else {
                    centerLink("Apple og iPhone", detail: "Kalender, påmindelser og kontakter", symbol: "iphone") {
                        AppleConnectionsView(onChooseNote: onChooseNote, api: pcAPI)
                    }
                }
                Text("Vælg indhold fra din telefon. Valget vises kun her i denne session.")
                    .foregroundStyle(palette.secondary)
                pickerCard(photos, detail: "Vælg op til tre billeder i Apples billedvælger. Her vises små lokale forhåndsvisninger.")
                pickerCard(files, detail: "Vælg én fil op til 5 MB fra iCloud Drive eller en anden placering i Filer. Se billeder og uddrag fra tekstfiler her.")
            }
            .padding(FadedSpacing.edge).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background { FadedBackground() }
        .foregroundStyle(palette.text)
        .navigationTitle(onChooseNote == nil && showServices ? (palette.isDark ? "" : "FadedAI") : title)
        .onAppear { if showServices { readSettings() } }
        .onReceive(NotificationCenter.default.publisher(for: ConnectionLedger.changed)) { _ in if showServices { readSettings() } }
        .onChange(of: pcAPI?.queueTargetID) { _, _ in clearPCProof() }
        .onChange(of: pcConnected) { _, _ in clearPCProof() }
        .onChange(of: connectionPhase) { _, phase in
            if phase == .active && showServices { readSettings() }
            if phase == .background { clearPCProof(); mailboxGeneration = nil }
        }
        .navigationBarTitleDisplayMode(.inline)
        .photosPicker(isPresented: $photoConnector.showPicker, selection: $photoSelection,
                      maxSelectionCount: 3, matching: .images)
        .onChange(of: photoSelection) { _, items in
            photos.pickPhotos(items)
            photoSelection = []
        }
        .fileImporter(isPresented: $fileConnector.showPicker, allowedContentTypes: [.data], onCompletion: files.pickFile)
        .sheet(item: $photoToAnalyze) { record in
            if let preview = record.photoPreview {
                LocalImageAnalysisView(data: preview, onChooseNote: onChooseNote)
            }
        }
    }

    @State private var connectionQuery = ""
    @State private var showServiceSearch = false
    @State private var statusFilter = 0
    @State private var providers: [ComposioProviders.Provider] = []
    @State private var providerIssue: String?
    @State private var checking = false
    @State private var didCheck = false
    @State private var keys: Set<PhoneConnection> = []
    @State private var mailboxGeneration: UUID?
    @State private var checked: Set<PhoneConnection> = []
    @State private var calendarReady = false
    @State private var remindersReady = false
    @State private var checkID = UUID()

    private func matches(_ name: String, _ connected: Bool) -> Bool {
        (connectionQuery.isEmpty || name.localizedStandardContains(connectionQuery)) &&
            (statusFilter == 0 || (statusFilter == 1) == connected)
    }

    private func readSettings() {
        keys = Set(PhoneConnection.allCases.filter { $0.hasCredential })
        checked = keys.filter { ConnectionLedger.shared.evidence($0).state(configured: true, now: Date()) == .checked }
        calendarReady = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        remindersReady = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    private func clearPCProof() {
        checkID = UUID(); providers = []; didCheck = false; checking = false; providerIssue = nil
    }

    private func checkServices() async {
        guard let pcAPI, pcConnected != false, !checking else { return }
        let id = UUID()
        checkID = id; checking = true; providerIssue = nil
        defer { if checkID == id { checking = false } }
        do {
            let results = try await pcAPI.composioProviders(refresh: true)
            guard checkID == id, !Task.isCancelled else { return }
            providers = results.providers
            didCheck = true
        } catch {
            guard checkID == id else { return }
            providers = []; didCheck = false
            providerIssue = "Kunne ikke kontrollere tjenesterne på PC’en. Din adgang på iPhone er uændret."
        }
    }

    private func serviceIcon(_ symbol: String, slug: String) -> some View {
        let tint: Color = switch symbol {
        case "calendar": palette.coral
        case "list.bullet.circle": palette.green
        case "person.crop.circle": palette.purple
        default: palette.cyan
        }
        let icon = ["openai": "bubble.left.and.bubble.right", "claude": "sparkle",
                    "grok": "bolt.circle", "nvidia": "cpu", "openrouter": "arrow.triangle.branch",
                    "composio": "link"][slug] ?? symbol
        return Image(systemName: icon).font(.title2.weight(.medium)).foregroundStyle(tint)
            .frame(width: 34, height: 34).accessibilityHidden(true)
    }

    private func serviceLink<Content: View>(_ name: String, _ detail: String, _ slug: String, _ symbol: String,
                                           ready: Bool, @ViewBuilder destination: @escaping () -> Content) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                if UIImage(named: "Composio-" + slug) != nil {
                    ComposioLogo(slug: slug, size: palette.isDark ? 34 : 42, fallback: symbol)
                } else if palette.isDark {
                    serviceIcon(symbol, slug: slug)
                } else {
                    Image(systemName: symbol).font(.title2).foregroundStyle(palette.iris)
                        .frame(width: 42, height: 42).background(palette.iris.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                }
                VStack(alignment: .leading, spacing: palette.isDark ? 1 : 3) {
                    Text(name).font(palette.isDark ? .body.weight(.medium) : .headline)
                    HStack(spacing: 5) {
                        if !palette.isDark {
                            Image(systemName: ready ? "checkmark.circle.fill" : "info.circle")
                                .foregroundStyle(ready ? palette.green : palette.secondary)
                        }
                        Text(detail).foregroundStyle(palette.secondary)
                    }.font(palette.isDark ? .caption : .subheadline)
                }
                Spacer(minLength: 0)
                if palette.isDark && ready {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.cyan)
                        .accessibilityLabel("Adgang kontrolleret")
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.secondary)
                    .accessibilityHidden(true)
            }.padding(.vertical, palette.isDark ? 4 : 9).frame(minHeight: 46).contentShape(Rectangle())
                .animation(reducedMotion || calmMotion ? nil : .easeInOut(duration: 0.18), value: ready)
        }.buttonStyle(.plain)
    }

    private var directServices: some View {
        VStack(alignment: .leading, spacing: 0) {
            let mailboxReady = keys.contains(.composio) && mailboxGeneration == ConnectionLedger.shared.generation(.composio)
            if matches("Gmail indbakke mail Composio", mailboxReady) {
                serviceLink("Gmail", mailboxReady ? "Indbakke læst på iPhone" : (keys.contains(.composio) ? "Åbn og tjek konto" : "Forbind via Composio"), "gmail", "envelope", ready: mailboxReady) {
                    if keys.contains(.composio) { GmailReadView(api: nil, onUse: nil, onAccess: { mailboxGeneration = $0 }) }
                    else { PhoneServiceSetup(service: .composio, api: pcAPI) }
                }
                Divider()
            }
            if matches("Kalender Apple", calendarReady) {
                serviceLink("Kalender", calendarReady ? "Adgang på iPhone" : "Opret eller vælg adgang", "", "calendar", ready: calendarReady) {
                    AppleScheduleView(kind: .calendar, onChooseNote: nil)
                }
                Divider()
            }
            if matches("Påmindelser Apple", remindersReady) {
                serviceLink("Påmindelser", remindersReady ? "Adgang på iPhone" : "Vælg adgang", "", "list.bullet.circle", ready: remindersReady) {
                    AppleScheduleView(kind: .reminders, onChooseNote: nil)
                }
                Divider()
            }
            if matches("Kontakter Apple", false) {
                serviceLink("Kontakter", "Du vælger selv en kontakt", "", "person.crop.circle", ready: false) { AppleContactView(onChooseNote: nil) }
                Divider()
            }
            let filtered = PhoneConnection.allCases.filter { matches($0.rawValue + " " + $0.purpose, checked.contains($0)) }
            ForEach(filtered) { service in
                let ready = checked.contains(service)
                serviceLink(service.rawValue, ready ? service.proof : (keys.contains(service) ? "Nøgle gemt · Tjek adgang" : "Tilføj nøgle"),
                            service.rawValue.lowercased(), "cloud", ready: ready) {
                    PhoneServiceSetup(service: service, api: pcAPI)
                }
                Divider()
            }
            if statusFilter == 1 && checked.isEmpty && !mailboxReady && !calendarReady && !remindersReady {
                FadedDetailText("Ingen bekræftede forbindelser her. Vælg Alle for at tjekke en nøgle.")
            } else if filtered.isEmpty && !matches("Gmail indbakke mail Composio", mailboxReady)
                        && !matches("Kalender Apple", calendarReady) && !matches("Påmindelser Apple", remindersReady)
                        && !matches("Kontakter Apple", false) {
                FadedDetailText("Ingen match på iPhone. Prøv hele kataloget.")
            }
        }
    }

    private var pcServices: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label(pcConnected == true ? "PC forbundet" : (pcConnected == false ? "PC offline" : "Tjenester på PC"), systemImage: "desktopcomputer").font(.headline)
                Spacer()
                if checking { ProgressView() }
                else if pcAPI != nil && pcConnected != false {
                    Button("Tjek") { Task { await checkServices() } }.buttonStyle(.bordered)
                }
            }
            if let providerIssue { FadedDetailText(providerIssue) }
            if pcConnected == false {
                FadedDetailText("Dine iPhone-forbindelser kan stadig bruges. Tjek PC-tjenesterne igen, når din PC er online.")
            } else if !didCheck && pcAPI != nil { FadedDetailText("Tjek spørger din PC, hvilke tjenester den kan læse.") }
            ForEach(providers.filter { matches($0.title + " " + $0.subtitle, $0.connected && $0.availability == "ready") }) { provider in
                Divider()
                let ready = provider.connected && provider.availability == "ready"
                serviceLink(provider.title, provider.status, provider.id, provider.icon, ready: ready) {
                    if ready, let pcAPI, provider.id == "gmail" { GmailReadView(api: pcAPI, onUse: nil) }
                    else if ready { ComposioItemsView(api: pcAPI, provider: provider, onUse: nil) }
                    else { destination(.composio(provider.id)) }
                }
            }
            Divider()
            centerLink("Konti på PC’en", detail: "Composio og andre biblioteker", symbol: "link") { destination(.composio("")) }
            if let openPairing {
                Button("QR-login", systemImage: "qrcode", action: openPairing).disabled(pairingDisabled).frame(minHeight: 44)
                if pairingDisabled { FadedDetailText("Vent, til PC-handlingen er færdig.") }
            }
        }
    }

    private var connectionHero: some View {
        let isOnline = pcConnected == true && pcAPI != nil
        let label = isOnline ? "PC forbundet" : (pcConnected == false ? "PC offline" : "PC ikke bekræftet")
        let filtering = showServiceSearch || !connectionQuery.isEmpty || statusFilter != 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(palette.theme == .faded ? FadedTypography.darkPage : .title.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    showServiceSearch = !filtering
                    if !showServiceSearch { connectionQuery = ""; statusFilter = 0 }
                } label: {
                    Image(systemName: filtering ? "xmark" : "magnifyingglass")
                        .foregroundStyle(palette.cyan).frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel(filtering ? "Luk og nulstil søgning" : "Søg og filtrer forbindelser")
            }
            if !filtering {
                Color.clear.aspectRatio(435.0 / 286.0, contentMode: .fit)
                    .background(palette.card)
                    .overlay(alignment: .top) {
                        if let image = MuseBoardPhoto.connections ?? MusePlace.network.darkArtwork {
                            image.resizable().scaledToFit().accessibilityHidden(true)
                        }
                    }
                    .overlay {
                        LinearGradient(stops: [.init(color: .clear, location: 0.62),
                                               .init(color: palette.card, location: 0.83)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .clipShape(.rect(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(palette.border) }
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 7) {
                            Circle().fill(isOnline ? palette.green : palette.secondary)
                                .frame(width: 10, height: 10).accessibilityHidden(true)
                            Text(label).font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .overlay { Capsule().strokeBorder(palette.border) }
                        .padding(8)
                        .animation(reducedMotion || calmMotion ? nil : .easeInOut(duration: 0.18), value: label)
                    }
            }
        }
    }

    @ViewBuilder private func serviceGroup<Content: View>(compact: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        if palette.isDark {
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                content()
            }
        } else {
            FadedCard(size: compact ? .compact : .standard, accent: compact ? nil : palette.iris) { content() }
        }
    }

    private var connectionCenter: some View {
        VStack(alignment: .leading, spacing: palette.isDark ? 9 : FadedSpacing.m) {
            if palette.isDark {
                connectionHero
            } else if palette.isNormal || palette.theme == .faded {
                MuseIllustratedHeader(title, pose: .network)
            } else {
                Text(title).font(palette.theme == .faded ? FadedTypography.darkPage : .title.bold()).accessibilityAddTraits(.isHeader)
            }
            if !palette.isDark || showServiceSearch || !connectionQuery.isEmpty || statusFilter != 0 {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(palette.secondary)
                    TextField("Find en tjeneste", text: $connectionQuery).autocorrectionDisabled()
                    if !connectionQuery.isEmpty {
                        Button("Ryd", systemImage: "xmark.circle.fill") { connectionQuery = "" }
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    }
                }.frame(minHeight: 46).padding(.horizontal).fadedGlassSurface(radius: 16, tint: palette.card, border: palette.border)
                if palette.isDark {
                    Picker("Adgang", selection: $statusFilter) {
                        Text("Alle").tag(0); Text("Tilsluttet").tag(1); Text("Ledige").tag(2)
                    }.pickerStyle(.segmented)
                }
            }
            if palette.isDark {
                directServices.padding(.horizontal, 12).padding(.vertical, 3)
                    .fadedGlassSurface(radius: 14, border: palette.border)
                    .animation(reducedMotion || calmMotion ? nil : .easeInOut(duration: 0.18), value: statusFilter)
            }
            serviceGroup {
                centerLink(connectionQuery.isEmpty ? "Alle tjenester" : "Søg i hele kataloget",
                           detail: "Forbind konti, test adgang og vælg, hvad dine AI’er må læse",
                           symbol: "square.grid.2x2") {
                    FadedServiceCatalogView(initialQuery: connectionQuery, pcAPI: pcAPI,
                                            providers: providers, pcConnected: pcConnected) { route in destination(route) }
                }
            }
            if !palette.isDark {
                Picker("Adgang", selection: $statusFilter) {
                    Text("Alle").tag(0); Text("Tilsluttet").tag(1); Text("Ledige").tag(2)
                }.pickerStyle(.segmented)
            }
            serviceGroup(compact: true) {
                VStack(alignment: .leading, spacing: 0) {
                    centerLink("Tilføj API-nøgle", detail: "Gem eller udskift en nøgle på denne iPhone", symbol: "key") {
                        PhoneAPIKeyView()
                    }
                    Divider()
                    centerLink("Selvdiagnose og forbindelsestjek", detail: "Tjek telefonen, cloudtjenester og PC", symbol: "stethoscope") {
                        PhoneConnectionDiagnosticsView(api: pcAPI, openPairing: pairingDisabled ? nil : openPairing)
                    }
                }
            }
            if !palette.isDark {
                Text("På iPhone").font(FadedTypography.section).accessibilityAddTraits(.isHeader)
                FadedCard { directServices }
            }
            Text("Via PC").font(FadedTypography.section).accessibilityAddTraits(.isHeader)
            FadedCard { pcServices }
            serviceGroup {
                VStack(alignment: .leading, spacing: 4) {
                    centerLink("Adgang og aktivitet", detail: "Vælg, hvad hver AI må læse", symbol: "person.badge.key") { PhoneServiceAccessView() }
                    Divider()
                    centerLink("Apple og iPhone", detail: "Beskeder, kladder og flere værktøjer", symbol: "iphone") { destination(.apple) }
                    centerLink("Gmail og søgning", detail: "Web og konti med PC’en slukket", symbol: "globe") {
                        ScrollView {
                            VStack(spacing: FadedSpacing.m) {
                                PhoneWebSearchSettings()
                                MuseRoute("Gmail via Composio", icon: "envelope") { PhoneServiceSetup(service: .composio, api: pcAPI) }
                                FadedDetailText("Gmail kræver en tilsluttet mailkonto i Composio og læseadgang til den valgte AI.")
                            }.padding(FadedSpacing.edge)
                        }.navigationTitle("Gmail og søgning").background { FadedBackground() }
                    }
                    centerLink("Cloud", detail: "Modeller og nøgler", symbol: "cloud") { destination(.cloud) }
                    centerLink("Hugging Face", detail: "Lokale modeller", symbol: "arrow.down.circle") { destination(.huggingFace) }
                    if openPairing != nil || pcAPI != nil {
                        centerLink("Fælles Vault", detail: "Administrer gemte oplysninger", symbol: "lock.shield") { PersonalVaultView() }
                    }
                    centerLink("PC-tjenester", detail: "YouTube, websøgning og PC-måler", symbol: "desktopcomputer") { destination(.pc) }
                }
            }
            Text("Del til denne session").font(FadedTypography.section).accessibilityAddTraits(.isHeader)
        }
        .animation(reducedMotion || calmMotion ? nil : .easeInOut(duration: 0.2), value: showServiceSearch)
    }

    @ViewBuilder private func destination(_ route: FadedCatalogRoute) -> some View {
        Self.serviceDestination(route, pcAPI: pcAPI, onChooseNote: onChooseNote)
    }

    @ViewBuilder static func serviceDestination(_ route: FadedCatalogRoute, pcAPI: LiveAPI?, onChooseNote: ((String) -> Void)? = nil) -> some View {
        switch route {
        case .apple: AppleConnectionsView(onChooseNote: onChooseNote, api: pcAPI)
        case .cloud: MobileCloudConnections(api: pcAPI)
        case .huggingFace: GGUFModelsView()
        case .pc: PCServicesView(api: pcAPI)
        case .composio(let id): ComposioLibraryView(api: pcAPI, onUse: nil, focus: id)
        case .direct(let id): PhoneDirectConnectionsView(serviceID: id)
        }
    }

    private func centerLink<Content: View>(_ name: String, detail: String, symbol: String,
                                           @ViewBuilder destination: @escaping () -> Content) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 32, height: 36)
                    .foregroundStyle(palette.iris).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline)
                    FadedDetailText(detail)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondary).accessibilityHidden(true)
            }.frame(minHeight: 52).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func pickerCard(_ connector: PickerConnector, detail: String) -> some View {
        FadedCard(accent: palette.cyan) {
            VStack(alignment: .leading, spacing: 10) {
                Label(connector.name, systemImage: connector.icon).font(FadedTypography.section).accessibilityAddTraits(.isHeader)
                Text(connector.status.title).font(.caption.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(palette.secondary)
                FadedSecondaryButton(connector.source == .photos ? "Vælg billeder" : "Vælg fil", icon: connector.icon) {
                    Task { try? await connector.connect() }
                }.disabled(connector.loading)
                if connector.loading { ProgressView("Læser dit valg…") }
                if let notice = connector.notice { Text(notice).font(.caption).foregroundStyle(palette.secondary) }
                ForEach(connector.records) { record in
                    if let preview = record.photoPreview, let image = UIImage(data: preview) {
                        if connector.source == .files { fileLabel(record) }
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 190)
                            .clipShape(RoundedRectangle(cornerRadius: FadedRadius.small))
                            .accessibilityLabel(record.item.name)
                        FadedSecondaryButton("Analysér på telefonen", icon: "text.viewfinder") {
                            photoToAnalyze = record
                        }
                    } else {
                        fileLabel(record)
                        if let excerpt = noteExcerpt(record) {
                            Text(verbatim: excerpt).font(.caption).lineLimit(4).textSelection(.enabled)
                            if let onChooseNote {
                                FadedSecondaryButton("Vedhæft tekstuddrag", icon: "note.text") { onChooseNote(excerpt) }
                            }
                        }
                    }
                }
                if !connector.records.isEmpty {
                    FadedSecondaryButton("Fjern valg", icon: "xmark") { Task { await connector.disconnect() } }
                }
            }
        }
    }

    private func fileLabel(_ record: PickerConnector.Record) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            Label(record.item.name, systemImage: "doc").font(.subheadline)
            Text(ByteCountFormatter.string(fromByteCount: Int64(record.item.size), countStyle: .file))
                .font(.caption).foregroundStyle(palette.secondary)
        }
    }

    private func noteExcerpt(_ record: PickerConnector.Record) -> String? {
        let ext = (record.item.name as NSString).pathExtension.lowercased()
        guard ["txt", "md", "markdown"].contains(ext), record.data.count <= 96_000,
              let text = String(data: record.data, encoding: .utf8) else { return nil }
        let excerpt = String(text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(600))
        return excerpt.isEmpty ? nil : excerpt
    }

}
struct PCDriveFiles: Decodable, Sendable {
    struct Entry: Decodable, Hashable, Identifiable, Sendable {
        let id: String
        let name: String
        let folder: Bool

        var viewer: URL? {
            guard id.range(of: #"^[A-Za-z0-9_-]{1,200}$"#, options: .regularExpression) != nil else { return nil }
            return URL(string: "https://drive.google.com/open?id=" + id)
        }
    }

    let configured: Bool
    let files: [Entry]
    let nextPage: String?
}

@MainActor struct PCDriveView: View {
    let api: LiveAPI?
    @State private var folders: [PCDriveFiles.Entry] = []
    @State private var files: [PCDriveFiles.Entry] = []
    @State private var nextPage: String?
    @State private var configured = true
    @State private var loading = false
    @State private var notice: String?
    @State private var update = UUID()
    @State private var page: String?

    var body: some View {
        List {
            if api == nil {
                Text("Par din iPhone med FadedAI på PC’en.")
            } else if !configured {
                Text("Forbind Google Drive på PC’en, og tryk Opdatér her bagefter.")
            } else {
                if !folders.isEmpty {
                    Button("Til forrige mappe", systemImage: "chevron.left") {
                        folders.removeLast()
                        reload()
                    }
                }
                Section(folders.last?.name ?? "Mit drev") {
                    ForEach(files) { file in
                        if file.folder {
                            Button {
                                folders.append(file)
                                reload()
                            } label: { Label(file.name, systemImage: "folder") }
                            .disabled(loading)
                        } else if let viewer = file.viewer {
                            Link(destination: viewer) { Label(file.name, systemImage: "doc") }
                        }
                    }
                    if let nextPage {
                        Button("Hent flere filer") { page = nextPage; update = UUID() }
                            .disabled(loading)
                    }
                    if files.isEmpty && !loading && notice == nil { Text("Ingen filer i denne mappe.") }
                }
            }
            if let notice { Text(notice).foregroundStyle(.secondary) }
            if loading { ProgressView("Henter filer…") }
        }.musePageSurface()
        .navigationTitle("Google Drive")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Opdatér", systemImage: "arrow.clockwise", action: reload)
                .disabled(api == nil || loading)
        }
        .task(id: update) { await load() }
    }

    private func reload() {
        files = []
        nextPage = nil
        page = nil
        update = UUID()
    }

    private func load() async {
        guard let api else { return }
        let ticket = update
        let cursor = page
        loading = true
        notice = nil
        defer { if update == ticket { loading = false } }
        do {
            let result = try await api.googleDriveFiles(parent: folders.last?.id, page: cursor)
            guard !Task.isCancelled, update == ticket else { return }
            configured = result.configured
            nextPage = result.nextPage
            var seen = Set(files.map(\.id))
            files.append(contentsOf: result.files.filter { seen.insert($0.id).inserted })
        } catch {
            guard !Task.isCancelled, update == ticket else { return }
            notice = "Google Drive kunne ikke hentes. Tjek PC-forbindelsen og dit Google-login."
        }
    }
}
