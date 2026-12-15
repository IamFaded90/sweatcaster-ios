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
        .navigationTitle(title)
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

    private var connectionCenter: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.action) {
            FadedCard(accent: palette.iris) {
                VStack(alignment: .leading, spacing: 4) {
                    centerLink("Find en tjeneste", detail: "Søg efter navn eller det, du vil gøre", symbol: "magnifyingglass") {
                        FadedServiceCatalogView { route in destination(route) }
                    }
                    Divider()
                    centerLink("Adgang og aktivitet", detail: "Hvad må hver AI bruge, og hvad har den gjort?", symbol: "person.badge.key") {
                        PhoneServiceAccessView()
                    }
                }
            }
            Text("På din iPhone").font(FadedTypography.section).accessibilityAddTraits(.isHeader)
            FadedCard {
                VStack(alignment: .leading, spacing: 4) {
                    centerLink("Apple og iPhone", detail: "Kalender, påmindelser, kontakter og kladder", symbol: "calendar") {
                        destination(.apple)
                    }
                    Divider()
                    PhoneConnectionSummary(api: pcAPI)
                    Divider()
                    centerLink("Gmail og søgning", detail: "Brug internettet med PC’en slukket", symbol: "envelope") {
                        ScrollView {
                            VStack(spacing: FadedSpacing.m) {
                                PhoneWebSearchSettings()
                                NavigationLink { PhoneServiceSetup(service: .composio, api: pcAPI) } label: {
                                    Label("Gmail via Composio", systemImage: "person.badge.key").frame(minHeight: 44)
                                }
                                FadedDetailText("Gmail kræver en tilsluttet mailkonto i Composio og læseadgang til den valgte AI.")
                            }.padding(FadedSpacing.edge)
                        }
                        .navigationTitle("Gmail og søgning")
                        .background { FadedBackground() }
                    }
                    Divider()
                    centerLink("Hugging Face", detail: "Find og administrer lokale modeller", symbol: "arrow.down.circle") {
                        destination(.huggingFace)
                    }
                    if openPairing != nil || pcAPI != nil {
                        Divider()
                        centerLink("Fælles Vault", detail: "Administrer dine gemte oplysninger", symbol: "lock.shield") {
                            PersonalVaultView()
                        }
                    }
                }
            }
            Text("Med PC").font(FadedTypography.section).accessibilityAddTraits(.isHeader)
            FadedCard {
                VStack(alignment: .leading, spacing: 6) {
                    if let openPairing {
                        HStack {
                            Label(pcConnected == true ? "PC forbundet" : "PC ikke forbundet", systemImage: "desktopcomputer")
                                .font(.headline)
                            Spacer()
                            Button("QR-login", action: openPairing).frame(minHeight: 44)
                                .disabled(pairingDisabled)
                        }
                        if pairingDisabled {
                            FadedDetailText("Vent, til den aktuelle PC-handling er færdig, før du skifter forbindelse.")
                        }
                        Divider()
                    }
                    centerLink("Konti på PC’en", detail: "Composio, Google Drive, Notion og andre biblioteker", symbol: "link") {
                        destination(.composio(""))
                    }
                    Divider()
                    centerLink("PC-tjenester", detail: "YouTube, websøgning og PC-måler", symbol: "desktopcomputer") {
                        destination(.pc)
                    }
                }
            }
            Text("Del til denne session").font(FadedTypography.section).accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private func destination(_ route: FadedCatalogRoute) -> some View {
        switch route {
        case .apple: AppleConnectionsView(onChooseNote: onChooseNote, api: pcAPI)
        case .cloud: MobileCloudConnections(api: pcAPI)
        case .huggingFace: GGUFModelsView()
        case .pc: PCServicesView(api: pcAPI)
        case .composio(let id): ComposioLibraryView(api: pcAPI, onUse: nil, focus: id)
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
        }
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
