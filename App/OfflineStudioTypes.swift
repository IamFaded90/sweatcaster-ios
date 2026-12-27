// OfflineStudioTypes.swift
// Definerer studiets modeller, billedfremviser og stemmehjælp.

import AVFAudio
import CryptoKit
import Security
import CoreTransferable
import ImageIO
import MediaGenerationKit
import NaturalLanguage
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Session-only monotonic timings; never stores voice content or a transcript.
struct LumiReplyTiming {
    let turnID: UUID
    let submitted: ContinuousClock.Instant
    private(set) var firstText: ContinuousClock.Instant? = nil
    private(set) var accepted: ContinuousClock.Instant? = nil
    private(set) var playbackStarted: ContinuousClock.Instant? = nil

    init(turnID: UUID, submitted: ContinuousClock.Instant) {
        self.turnID = turnID
        self.submitted = submitted
    }

    mutating func markFirstText(_ now: ContinuousClock.Instant) {
        guard firstText == nil, now >= submitted else { return }
        firstText = now
    }

    mutating func markAccepted(_ now: ContinuousClock.Instant) {
        guard accepted == nil, now >= (firstText ?? submitted) else { return }
        accepted = now
    }

    mutating func markPlayback(_ now: ContinuousClock.Instant) {
        guard playbackStarted == nil, let accepted, now >= accepted else { return }
        playbackStarted = now
    }

    var firstTextDelay: Duration? { firstText.map { submitted.duration(to: $0) } }
    var acceptedDelay: Duration? { accepted.map { submitted.duration(to: $0) } }
    var audioDelay: Duration? { playbackStarted.map { submitted.duration(to: $0) } }
}

extension Array where Element == PrivateChatTurn {
    @discardableResult mutating func detachImage(named name: String) -> Bool {
        var changed = false
        for index in indices {
            if self[index].imageName == name { self[index].imageName = nil; changed = true }
            if self[index].imageParentName == name { self[index].imageParentName = nil; changed = true }
        }
        return changed
    }
}

struct PrivateChatTurn: Codable, Identifiable {
    var id = UUID()
    let prompt: String
    var reply: String
    var imageName: String? = nil
    var source: String? = nil
    var botID: UUID? = nil
    var replyModelName: String? = nil
    var replyCard: AgentReplyCard? = nil
    var webSources: [AgentWebSources.Source]? = nil
    var documentSources: [AgentDocumentSource]? = nil
    var agentAction: AgentChatAction? = nil
    var memorySources: [UUID]? = nil
    var memorySourceVersions: [String:Int]? = nil
    var imageParentName: String? = nil
    var localGamingClipID: UUID? = nil
    var mediaJobID: UUID? = nil
    var phoneTaskID: UUID? = nil
}

/// One local continuation, separate from ordinary chats, exports, PC jobs and models.
/// Only the authenticated private chat may open this store.
struct PrivateStudioArchive {
    nonisolated static let directoryName = "PrivateStudioResume"
    nonisolated static let autoClearKey = "fadedai.privateStudio.autoClear.v1"

    struct Snapshot: Codable {
        var turns: [PrivateChatTurn]
        var issues: [UUID: String]
        var draft: String
        var note: String
        var scene: LumiSceneCard?
        var imageDraft: String
        var negative: String
        var model: String
        var imageModel: String
        var idleMinutes: Double
        var images: [String: UUID] = [:]
        var details: [String: StudioImageDetails] = [:]
        var photos: [UUID: UUID] = [:]

        var assets: Set<UUID> { Set(images.values).union(photos.values) }
    }

    private let store: LocalFileStore
    private var index: URL { store.root.appendingPathComponent("session.json") }
    private func blob(_ id: UUID) -> URL { store.root.appendingPathComponent(id.uuidString) }
    init(root: URL = URL.applicationSupportDirectory.appending(path: PrivateStudioArchive.directoryName, directoryHint: .isDirectory)) {
        store = LocalFileStore(root: root)
    }

    func clear() throws {
        // Only this archive is owned here, never the gallery, scene library or models.
        do { try FileManager.default.removeItem(at: store.root) }
        catch where LocalFileStore.isMissing(error) { return }
    }

    // A device-only key, kept separate from PC pairing and all cloud credentials.
    private func archiveKey(create: Bool) throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dk.fadedai.private-studio",
            kSecAttrAccount as String: "resume-v1"
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard create, status == errSecItemNotFound else { throw APIError.storage }
        let key = SymmetricKey(size: .bits256)
        var record = query
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        record[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        let result = SecItemAdd(record as CFDictionary, nil)
        if result == errSecDuplicateItem { return try archiveKey(create: false) }
        guard result == errSecSuccess else { throw APIError.storage }
        return key
    }

    private static let marker = Data("FadedAI.Private.v1:".utf8)
    private func seal(_ data: Data, at url: URL, key: SymmetricKey) throws {
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(url.lastPathComponent.utf8))
        guard let combined = box.combined else { throw LocalFileStore.Failure.invalidFile }
        try LocalFileStore.writeBytes(Self.marker + combined, to: url, within: store.root)
    }

    private func open(_ raw: Data, at url: URL, key: SymmetricKey) throws -> Data {
        guard raw.starts(with: Self.marker) else { throw LocalFileStore.Failure.invalidFile }
        let box = try AES.GCM.SealedBox(combined: raw.dropFirst(Self.marker.count))
        return try AES.GCM.open(box, using: key, authenticating: Data(url.lastPathComponent.utf8))
    }

    private func validate(_ snapshot: Snapshot) throws {
        let ids = Set(snapshot.turns.map(\.id))
        guard ids.count == snapshot.turns.count, snapshot.images.count <= 16,
              snapshot.photos.keys.allSatisfy({ ids.contains($0) }),
              snapshot.images.keys.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\\") })
        else { throw LocalFileStore.Failure.invalidFile }
    }

    func load() throws -> (Snapshot, [UUID: Data])? {
        let raw: Data
        let overhead = Self.marker.count + 28 // default nonce + authentication tag
        do {
            let url = try LocalFileStore.safeWriteURL(index, within: store.root)
            raw = try LocalFileStore.readBytes(from: url, maximumBytes: store.maximumBytes + overhead)
        } catch where LocalFileStore.isMissing(error) { return nil }
        let legacy = raw.first == 0x7B // old JSONEncoder output starts with {
        let key = try archiveKey(create: legacy)
        let json = legacy ? raw : try open(raw, at: index, key: key)
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: json)
        try validate(snapshot)
        var bytes = [UUID: Data]()
        var remaining = 128_000_000
        for id in snapshot.assets {
            let limit = min(remaining, 48_000_000)
            let stored = try LocalFileStore.readBytes(from: blob(id), maximumBytes: limit + overhead)
            let plaintext = legacy && !stored.starts(with: Self.marker)
            let data = plaintext ? stored : try open(stored, at: blob(id), key: key)
            guard !data.isEmpty, data.count <= limit else { throw LocalFileStore.Failure.invalidFile }
            bytes[id] = data
            remaining -= data.count
        }
        // Commit index last. A failed migration can reopen both old and converted blobs.
        if legacy {
            for (id, data) in bytes { try seal(data, at: blob(id), key: key) }
            try seal(json, at: index, key: key)
        }
        return (snapshot, bytes)
    }

    /// Store each immutable image once. Typing in the draft updates just the index.
    func save(_ snapshot: Snapshot, bytes: [UUID: Data]) throws {
        try validate(snapshot)
        let ids = snapshot.assets
        guard ids == Set(bytes.keys), bytes.values.allSatisfy({ !$0.isEmpty && $0.count <= 48_000_000 }),
              bytes.values.reduce(0, { $0 + $1.count }) <= 128_000_000
        else { throw LocalFileStore.Failure.tooLarge }
        var directory = store.root
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let existing = Set(files.compactMap { UUID(uuidString: $0.lastPathComponent) })
        do {
            let key = try archiveKey(create: !store.exists(index))
            let json = try JSONEncoder().encode(snapshot)
            guard json.count <= store.maximumBytes else { throw LocalFileStore.Failure.tooLarge }
            for (id, data) in bytes where !existing.contains(id) {
                try seal(data, at: blob(id), key: key)
            }
            try seal(json, at: index, key: key)
        } catch {
            for id in ids.subtracting(existing) { try? store.delete(blob(id)) }
            throw error
        }
        for id in existing.subtracting(ids) { try store.delete(blob(id)) }
    }
}

/// En visuel stil i billedstudiet. Flisen er ærligt ikon/gradient-baseret:
/// ægte samme-motiv-forhåndsvisninger kræver en asset-pipeline, som ikke
/// findes i appen endnu. `addition` er den engelske prompt-tilføjelse, som
/// Beskrivelsesbyggeren føjer synligt til prompten (motorerne arbejder bedst
/// med engelske stilord). Selve stilvalget skrives som i dag som
/// "Titel: motiv" i promptteksten via StudioImageDraft.toggling.
struct StudioImageStyle: Identifiable {
    let title: String
    let addition: String
    let symbol: String
    let colors: [Color]
    var id: String { title }

    static let builtIn: [StudioImageStyle] = [
        .init(title: "Fotorealistisk", addition: "photorealistic, shot on a 35mm camera, natural light, ultra detailed", symbol: "camera.fill", colors: [.orange, .pink]),
        .init(title: "Filmisk", addition: "cinematic film still, dramatic lighting, shallow depth of field, subtle film grain", symbol: "film.fill", colors: [.indigo, .purple]),
        .init(title: "Portræt", addition: "portrait photography, soft studio light, sharp focus on the eyes, 85mm lens", symbol: "person.crop.rectangle", colors: [.pink, .purple]),
        .init(title: "Natur", addition: "nature photography, lush landscape, golden hour light, rich detail", symbol: "leaf.fill", colors: [.green, .teal]),
        .init(title: "Arkitektur", addition: "architectural photography, clean lines, wide angle, balanced composition", symbol: "building.2.fill", colors: [.gray, .blue]),
        .init(title: "Produktfoto", addition: "professional product photography, studio lighting, clean background, commercial quality", symbol: "cube.box.fill", colors: [.blue, .cyan]),
        .init(title: "Fantasy", addition: "epic fantasy art, magical atmosphere, rich colors, highly detailed", symbol: "wand.and.stars", colors: [.purple, .pink]),
        .init(title: "Science fiction", addition: "science fiction concept art, futuristic technology, neon accents, highly detailed", symbol: "atom", colors: [.cyan, .indigo]),
        .init(title: "Anime", addition: "anime style, clean line art, vibrant colors, studio quality", symbol: "sparkles", colors: [.pink, .orange]),
        .init(title: "Tegneserie", addition: "comic book art, bold outlines, halftone shading, dynamic composition", symbol: "bubble.left.and.bubble.right.fill", colors: [.red, .orange]),
        .init(title: "3D", addition: "3D render, octane render, soft global illumination, high detail", symbol: "cube.transparent.fill", colors: [.teal, .blue]),
        .init(title: "Akvarel", addition: "watercolor painting, soft washes, visible paper texture, gentle colors", symbol: "drop.fill", colors: [.blue, .teal]),
        .init(title: "Oliemaleri", addition: "oil painting, visible brushstrokes, rich texture, classical lighting", symbol: "paintpalette.fill", colors: [.brown, .orange]),
        .init(title: "Pixel art", addition: "pixel art, retro game style, limited color palette, crisp pixels", symbol: "square.grid.3x3.fill", colors: [.green, .yellow]),
        .init(title: "Logo", addition: "minimal logo design, vector style, clean shapes, flat colors", symbol: "seal.fill", colors: [.yellow, .orange]),
        .init(title: "Plakat", addition: "poster design, bold typography space, strong composition, print quality", symbol: "megaphone.fill", colors: [.red, .purple]),
        .init(title: "Albumcover", addition: "album cover art, striking composition, music artwork, square format", symbol: "opticaldisc", colors: [.purple, .blue]),
        .init(title: "Wallpaper", addition: "wallpaper art, immersive scene, rich atmosphere, high resolution feel", symbol: "photo.on.rectangle.angled", colors: [.indigo, .cyan]),
        // Bevaret fra den oprindelige tre-stils vælger, så intet eksisterende valg fjernes.
        .init(title: "Tegning", addition: "pencil drawing, detailed sketch, hand-drawn lines", symbol: "pencil.and.outline", colors: [.gray, .brown])
    ]

    /// Titler, StudioImageDraft skal genkende som stilpræfiks. "Foto" er det
    /// oprindelige navn for Fotorealistisk og genkendes stadig, så gamle
    /// prompter og favoritter bliver ved med at virke.
    static var knownTitles: [String] { builtIn.map(\.title) + ["Foto"] }

    static func named(_ title: String?) -> StudioImageStyle? {
        guard let title else { return nil }
        if title == "Foto" { return builtIn.first { $0.title == "Fotorealistisk" } }
        return builtIn.first { $0.title == title }
    }
}

/// Brugerens egen gemte stil: et navn og en prompt-tilføjelse (tekst).
/// Gemmes i AppStorage af OfflineStudio og vises i samme vælger som de
/// indbyggede stile. Kan slettes igen fra vælgeren.
struct StudioCustomStyle: Codable, Identifiable, Equatable {
    var name: String
    var addition: String
    var id: String { name }
}

/// The style chips share the editor's draft. A style by itself isn't a subject.
enum StudioLook: String, CaseIterable {
    case coast = "Natur", photo = "Fotorealistisk", paint = "Akvarel", pencil = "Tegning"
    case film = "Filmisk", album = "Albumcover", product = "Produktfoto", poster = "Plakat"

    @MainActor var art: Image? {
        switch self {
        case .coast: MuseBoardPhoto.coast ?? MuseTool.garden.artwork
        case .photo: MuseBoardPhoto.style(.photo)
        case .paint: MuseBoardPhoto.style(.watercolor)
        case .pencil: MuseBoardPhoto.style(.sketch)
        case .film: MuseBoardPhoto.racing ?? MuseTool.dawn.artwork
        case .album: MuseTool.vinyl.artwork
        case .product: MuseTool.headphones.artwork
        case .poster: MuseTool.rock.artwork
        }
    }

    var canvas: StudioCanvas {
        switch self {
        case .film, .coast: .landscape
        case .poster, .pencil: .portrait
        default: .square
        }
    }

    var subject: String {
        switch self {
        case .coast: "En lille hytte ved havet i morgensol"
        case .photo: "En rød ræv ved en stille skovsø"
        case .paint: "En blomstrende have i blød sommerregn"
        case .pencil: "En ugle på en gren i måneskin"
        case .film: "En racerbil på en våd vej med neonlys"
        case .album: "En sort vinylplade over et lilla bylandskab"
        case .product: "Hovedtelefoner i børstet stål på en mørk sokkel"
        case .poster: "En elektrisk guitar i en kegle af gyldent lys"
        }
    }

    func applying(to draft: StudioImageDraft, reference: Bool) -> String? {
        let fallback = reference ? "Bevar motivet i mit foto og skift billedets stil" : subject
        let text = rawValue + ": " + (draft.hasSubject ? draft.subject : fallback)
        return text.count <= 2000 ? text : nil
    }
}

struct StudioImageDraft {
    // Keep saved prompts editable. Expand only at the local render boundary.
    static func localPrompt(_ text: String) -> String {
        let draft = StudioImageDraft(text)
        guard draft.hasSubject, let style = StudioImageStyle.named(draft.style) else { return text }
        if draft.subject.localizedCaseInsensitiveContains(style.addition) { return draft.subject }
        let expanded = draft.subject + ", " + style.addition
        return expanded.count <= 2000 ? expanded : text
    }
    let style: String?
    let subject: String

    init(_ text: String, knownTitles extraTitles: [String] = []) {
        let candidates = (StudioImageStyle.knownTitles + extraTitles)
            .sorted { $0.count > $1.count }
        let selected = candidates.first { text == $0 + ":" || text.hasPrefix($0 + ": ") }
        style = selected
        subject = selected.map { String(text.dropFirst($0.count + 2)) } ?? text
    }

    var hasSubject: Bool { !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func toggling(_ title: String) -> String {
        style == title ? subject : title + ": " + subject
    }

    func adding(_ suggestion: String) -> String {
        let prefix = style.map { $0 + ": " } ?? ""
        return prefix + (hasSubject ? subject.trimmingCharacters(in: .whitespacesAndNewlines) + ", " : "") + suggestion
    }
}

enum StudioImagePhase: String {
    case ready, queued, preparing, creating, saving, completed, failed, stopped
    var title: String {
        switch self {
        case .ready: "Klar til dit billede"
        case .queued: "Billedet står i kø"
        case .preparing: "Klargør billedmotoren"
        case .creating: "Skaber dit billede"
        case .saving: "Gør resultatet klar"
        case .completed: "Billedet er klar"
        case .failed: "Billedet kunne ikke laves"
        case .stopped: "Billedopgaven er stoppet"
        }
    }
}

/// Geometry adapted from KIlde/SwiftKilde/SelectedResources.swift (AgentImage).
/// Chat keeps its existing thumbnail resolution and JPEG output contract.
enum StudioPhotoGeometry {
    static let maxEdge = 768
    static let maxSourcePixels = 120_000_000

    struct Size: Equatable {
        let width: Int
        let height: Int
    }

    static func fit(width: Int, height: Int, orientation: Int) -> Size? {
        guard width > 0, height > 0, width <= maxSourcePixels / height else { return nil }
        let rotated = (5...8).contains(orientation)
        let scale = min(1, Double(maxEdge) / Double(max(width, height)))
        return Size(width: max(1, Int((Double(rotated ? height : width) * scale).rounded())),
                     height: max(1, Int((Double(rotated ? width : height) * scale).rounded())))
    }
}

/// All dimensions after import are upright, with the origin at top left.
/// Only the model copy is scaled. The final canvas is never silently reduced.
struct StudioMaskGeometry: Equatable, Sendable {
    static let maximumEncodedBytes = 48_000_000
    let width: Int
    let height: Int

    init?(width: Int, height: Int, orientation: Int) {
        guard (1...8).contains(orientation), (16...8_192).contains(width),
              (16...8_192).contains(height), width <= 16_000_000 / height else { return nil }
        self.width = orientation >= 5 ? height : width
        self.height = orientation >= 5 ? width : height
    }

    // Decoder, original and edit bitmaps, mask, PNG encoder and temporary copies.
    // Checked again after inference while holding the existing compute lease.
    var requiredBytes: UInt64 { UInt64(width * height) * 32 + 128 * 1_048_576 }

    /// Fit instead of cropping a long photo. The model and the mask share
    /// exactly the same integer frame, even when the padding is odd.
    func frame(inWidth w: Int, height h: Int) -> CGRect? {
        guard (64...1_024).contains(w), (64...1_024).contains(h),
              w.isMultiple(of: 64), h.isMultiple(of: 64) else { return nil }
        let scale = min(Double(w) / Double(width), Double(h) / Double(height))
        let x = Int((Double(width) * scale).rounded())
        let y = Int((Double(height) * scale).rounded())
        guard x >= 16, y >= 16 else { return nil }
        return CGRect(x: (w - x) / 2, y: (h - y) / 2, width: x, height: y)
    }

    /// BGRA in memory, ARGB words. Both buffers are tightly packed at the
    /// original resolution. Unselected pixels are never written to.
    func compose(original: UnsafeMutableBufferPointer<UInt32>, edit: UnsafeBufferPointer<UInt32>,
                 mask: [UInt8]) throws -> Bool {
        guard original.count == width * height, edit.count == original.count,
              mask.count == original.count else { return false }
        var changed = false
        for row in 0..<height {
            if row.isMultiple(of: 64) { try Task.checkCancellation() }
            let start = row * width
            for i in start..<(start + width) where mask[i] > 127 {
                let value = edit[i]
                guard value >> 24 == 255 else { return false }
                if value != original[i] { changed = true }
                original[i] = value
            }
        }
        return changed
    }
}

struct StudioPhotoInput: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let bytes = try LocalFileStore.checkedFileSize(received.file, maximumBytes: 24_000_000)
            guard (1...24_000_000).contains(bytes) else { throw CocoaError(.fileReadTooLarge) }
            let data = try autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(received.file as CFURL, sourceOptions),
                      let data = thumbnailJPEG(source) else { throw CocoaError(.fileReadCorruptFile) }
                return data
            }
            return StudioPhotoInput(data: data)
        }
        DataRepresentation(importedContentType: .image) { bytes in
            guard let data = downsample(bytes) else { throw CocoaError(.fileReadCorruptFile) }
            return StudioPhotoInput(data: data)
        }
    }

    private static var sourceOptions: CFDictionary {
        [kCGImageSourceShouldCache: false] as CFDictionary
    }

    static func downsample(_ bytes: Data) -> Data? {
        guard (1...24_000_000).contains(bytes.count) else { return nil }
        return autoreleasepool {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, sourceOptions) else { return nil }
            return thumbnailJPEG(source)
        }
    }

    private static func thumbnailJPEG(_ source: CGImageSource) -> Data? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              let target = StudioPhotoGeometry.fit(width: width, height: height,
                                                   orientation: properties[kCGImagePropertyOrientation] as? Int ?? 1),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(target.width, target.height)
              ] as CFDictionary)
        else { return nil }

        // Re-encode our small image without forwarding the original photo's metadata.
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.9)
    }
}

/// Private image editing only. The small, upright JPEG remains the only
/// reference handed to chat or PC. Original bytes never leave the session.
struct StudioEditingPhoto: Transferable, Sendable {
    let preview: Data
    let original: Data?
    let geometry: StudioMaskGeometry?

    init(bytes: Data, preview: Data) {
        self.preview = preview
        let dimensions = Self.dimensions(of: bytes)
        geometry = dimensions
        original = dimensions == nil ? nil : bytes
    }

    private static func dimensions(of bytes: Data) -> StudioMaskGeometry? {
        guard (1...StudioMaskGeometry.maximumEncodedBytes).contains(bytes.count),
              let image = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(image) == 1, CGImageSourceGetStatus(image) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return StudioMaskGeometry(width: w, height: h, orientation: info[kCGImagePropertyOrientation] as? Int ?? 1)
    }

    private static func load(_ bytes: Data) throws -> Self {
        guard let preview = StudioPhotoInput.downsample(bytes) else { throw CocoaError(.fileReadCorruptFile) }
        return Self(bytes: bytes, preview: preview)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try load(LocalFileStore.readBytes(from: received.file, maximumBytes: 24_000_000))
        }
        DataRepresentation(importedContentType: .image) { bytes in try load(bytes) }
    }
}

enum StudioImageInterruption: Error { case heat, battery }

enum StudioImageModel: String, CaseIterable, Identifiable, Sendable {
    case stableDiffusion = "sd_v1.5_f16.ckpt"
    case fluxKlein = "flux_2_klein_4b_q8p.ckpt"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .stableDiffusion: "Stable Diffusion 1.5"
        case .fluxKlein: "FLUX.2 Klein 4B"
        }
    }
    var minimumFreeBytes: Int64 {
        downloadFiles.filter { !$0.isPresent }.reduce(1_000_000_000) { $0 + $1.bytes }
    }
    var renderSize: Int { self == .fluxKlein ? 1024 : 512 }
    var renderSteps: Int { self == .fluxKlein ? 4 : 16 }
    func referenceStrength(mode: StudioReferenceMode?, masked: Bool, variation: Bool) -> Float {
        // Klein is a four-step instruction editor. Truncating its noise schedule
        // like SD img2img can leave no useful editing steps and reproduce the input.
        if self == .fluxKlein { return 1 }
        if variation { return 0.32 }
        return masked ? (mode?.maskedStrength ?? 0.78) : (mode?.strength ?? 0.55)
    }
    var minimumWorkingMemoryMiB: UInt64 { self == .fluxKlein ? 4_096 : 2_048 }
    var downloadFiles: [StudioImageDownloadFile] {
        // Match the model filenames and hashes from the pinned Draw Things ModelZoo catalog.
        switch self {
        case .stableDiffusion:
            [StudioImageDownloadFile(name: id, bytes: 1_721_266_176, sha256: "bf867591702e4c5d86cb126a3601d7e494180cce956b8dfaf90e5093d2e7c0f6"),
             StudioImageDownloadFile(name: "clip_vit_l14_f16.ckpt", bytes: 246_517_760, sha256: "809bfd12c8d4b3d79c14e850b99130a70854f6fd8dedcacdf429417c02fa3007"),
             StudioImageDownloadFile(name: "vae_ft_mse_840000_f16.ckpt", bytes: 167_538_688, sha256: "3b35514e11dd2b913e0579089babc1dfbd36589a77044c2e9b8065187e2f4154")]
        case .fluxKlein:
            [StudioImageDownloadFile(name: id, bytes: 4_039_196_672, sha256: "430ba0f94ee0851a7f95c1383527f931afa6219898a51c5aa8e37979e9e4c86a"),
             StudioImageDownloadFile(name: "qwen_3_4b_q8p.ckpt", bytes: 4_535_328_768, sha256: "a24e3f832917aafe7f6186e6dfb96ab19a4a0729cdf60a875b5da20024333350"),
             StudioImageDownloadFile(name: "flux_2_vae_f16.ckpt", bytes: 168_534_016, sha256: "48369d4b1495aec3df0579591f4bf9c199a73cc288130df2359c4a173c5ae864")]
        }
    }

    var isInstalled: Bool {
        // Status is used while scrolling and restoring a transfer. Open the pipeline on a render request.
        return downloadFiles.allSatisfy(\.isPresent)
    }
}

struct StudioImageDownloadsView: View {
    let canStart: Bool
    private var downloads: StudioImageDownloads { .shared }
    private var orderedModels: [StudioImageModel] {
        guard let active = downloads.activeModel else { return StudioImageModel.allCases }
        return [active] + StudioImageModel.allCases.filter { $0 != active }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.section) {
            FadedSectionHeader("Billedmodeller", detail: "Hent modellen én gang. Download fortsætter i baggrunden.")
            ForEach(orderedModels) { model in
                FadedCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(model.title, systemImage: "photo").font(.headline)
                        FadedDetailText(model == .stableDiffusion
                                        ? "Ca. 2,1 GB at hente. Afsæt 3,2 GB, første gang du henter den."
                                        : "Ca. 8,7 GB at hente. Afsæt 9,8 GB lagerplads. For at prøve modellen skal FadedAI også have mindst 4 GiB ledig arbejdshukommelse.")
                        if model == .fluxKlein, !downloads.isInstalled(model), LocalCompute.headroom < model.minimumWorkingMemoryMiB * 1_048_576 {
                            FadedDetailText("Lige nu er der for lidt ledig arbejdshukommelse til at lave et FLUX-billede på denne iPhone.")
                        }
                        if downloads.activeModel == model {
                            StudioImageDownloadProgress()
                        } else if downloads.isInstalled(model) {
                            Label("Gemt på telefonen", systemImage: "checkmark.circle")
                            StudioImageTestButton(model: model).disabled(!canStart)
                        } else {
                            FadedSecondaryButton("Hent billedmodel", icon: "arrow.down.circle") { downloads.start(model) }
                                .accessibilityLabel("Hent \(model.title)").disabled(!canStart)
                        }
                        StudioImageModelDeleteButton(model: model, canChange: canStart)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !downloads.isInterrupted, let notice = downloads.notice {
                FadedDetailText(notice).accessibilityAddTraits(.updatesFrequently)
            }
        }
    }
}

struct StudioImageModelDeleteButton: View {
    let model: StudioImageModel
    let canChange: Bool
    @State private var confirming = false

    var body: some View {
        let downloads = StudioImageDownloads.shared
        if downloads.hasLocalFiles(model), downloads.activeModel != model {
            FadedSecondaryButton("Slet billedmodel", icon: "trash", role: .destructive) { confirming = true }
                .accessibilityLabel("Slet \(model.title)")
                .disabled(!canChange || downloads.activeModel != nil)
                .confirmationDialog("Slet \(model.title)?", isPresented: $confirming) {
                    Button("Slet billedmodellen", role: .destructive) { downloads.removeLocalFiles(model) }
                } message: {
                    Text("Kun \(model.title)s egne lokale filer fjernes — også delvise hentninger. Filer, som deles med andre billedmodeller, og dine gemte billeder bevares.")
                }
        }
    }
}

struct StudioImageDetails: Codable, Sendable {
    var prompt: String? = nil
    var negativePrompt: String? = nil
    var seed: UInt32? = nil
    var model: String? = nil
    var steps: Int? = nil
    var tags: [String] = []
    var favorite = false
    // Older sidecars decode without a folder or a parent. Never resolve a
    // stored name as a path. Version links may only select indexed images.
    var folder: String?
    var parentImageName: String?
    var editOperation: String?

    func derived(from original: URL, operation: String) -> Self {
        var copy = self
        copy.parentImageName = original.lastPathComponent
        copy.editOperation = operation
        return copy
    }

    static func folderName(_ raw: String) -> String? {
        let name = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

enum StudioImageRoute: String, CaseIterable, Identifiable {
    case automatic, phone, pc, nvidia

    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Auto"
        case .phone: "Telefon"
        case .pc: "PC"
        case .nvidia: "NVIDIA"
        }
    }
}

enum StudioReferenceMode: String, CaseIterable, Identifiable {
    case preserve = "Behold motiv"
    case edit = "Redigér"
    case creative = "Fri fortolkning"

    var id: Self { self }
    var strength: Float {
        switch self {
        case .preserve: 0.24
        case .edit: 0.40
        case .creative: 0.58
        }
    }

    var maskedStrength: Float { min(0.78, strength + 0.28) }

    static func dimensions(width: Int, height: Int, edge: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (edge, edge) }
        let aspect = Double(min(width, height)) / Double(max(width, height))
        let shortEdge = max(edge / 2, Int((aspect * Double(edge) / 64).rounded()) * 64)
        return width < height ? (shortEdge, edge) : (edge, shortEdge)
    }
}

struct StudioReferenceMask: Sendable {
    var strokes: [[CGPoint]] = []
    static let brushWidth: CGFloat = 0.09
    var isEmpty: Bool { strokes.isEmpty }

    static func cropFrame(source: CGSize, width: Int, height: Int) -> CGRect {
        let w = Int(source.width), h = Int(source.height)
        guard w > 0, h > 0 else { return .zero }
        let wide = w * height > h * width
        let scaledWidth = wide ? w * height / h : width
        let scaledHeight = wide ? height : h * width / w
        let x = (width - scaledWidth) / 2
        let y = height - scaledHeight - (height - scaledHeight) / 2
        return CGRect(x: x, y: y, width: scaledWidth, height: scaledHeight)
    }

    func raster(frame: CGRect, width: Int, height: Int) throws -> [UInt8] {
        guard !isEmpty, !frame.isEmpty, width > 0, height > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let lineWidth = Self.brushWidth * min(frame.width, frame.height)
        var gray = [UInt8](repeating: 0, count: width * height)
        try gray.withUnsafeMutableBytes { pixels in
            guard let context = CGContext(data: pixels.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                throw CocoaError(.fileWriteUnknown)
            }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.setShouldAntialias(false)
            context.setStrokeColor(gray: 1, alpha: 1)
            context.setFillColor(gray: 1, alpha: 1)
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            for stroke in strokes {
                let points = stroke.map { CGPoint(x: frame.minX + frame.width * $0.x, y: frame.minY + frame.height * $0.y) }
                guard let first = points.first else { continue }
                context.fillEllipse(in: CGRect(x: first.x - lineWidth / 2, y: first.y - lineWidth / 2,
                                               width: lineWidth, height: lineWidth))
                if points.count > 1 {
                    context.beginPath()
                    context.addLines(between: points)
                    context.strokePath()
                }
            }
        }
        guard gray.contains(where: { $0 > 127 }) else { throw CocoaError(.fileReadCorruptFile) }
        return gray
    }

    /// Draw Things uses low-bit class 2 to repaint pixels, and class 0 to preserve them.
    func encoded(source: CGSize, width: Int, height: Int, repaintValue: UInt8 = 2,
                 fittedFrame: CGRect? = nil) throws -> Data {
        guard source.width > 0, source.height > 0, width > 0, height > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let frame = fittedFrame ?? Self.cropFrame(source: source, width: width, height: height)
        let gray = try raster(frame: frame, width: width, height: height)
        let codes = Data(gray.map { $0 > 127 ? repaintValue : 0 })
        guard let provider = CGDataProvider(data: codes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let png = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(png as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
        return png as Data
    }
}

enum StudioCanvas: String, CaseIterable, Sendable {
    case square = "Firkant", portrait = "Høj", landscape = "Bred"
    func dimensions(edge: Int) -> (width: Int, height: Int) {
        let short = max(64, edge * 3 / 4 / 64 * 64)
        switch self {
        case .square: return (edge, edge)
        case .portrait: return (short, edge)
        case .landscape: return (edge, short)
        }
    }
}

struct StudioImageRequest {
    var enhance = false
    var canvas: StudioCanvas = .square
    let model: String
    let route: StudioImageRoute
    let pcModel: StudioPCImageModel
    let prompt: String
    let negative: String
    let lora: String
    var count: Int
    let seed: UInt32?
    let sourceImage: Data?
    var secondReference: Data? = nil
    var chatDraft: String? = nil
    var imageParentName: String? = nil
    let referenceMode: StudioReferenceMode?
    let referenceMask: StudioReferenceMask?
    var maskPhoto: StudioEditingPhoto? = nil
    let isPrivate: Bool
    let autoSave: Bool
    let botID: UUID?
    let allowPCFallback: Bool

    var suggestionSeeds: [UInt32] {
        let first = seed ?? UInt32.random(in: 1...UInt32.max)
        return (0..<count).map { first &+ UInt32($0) }
    }

    var supportsPC: Bool {
        !isPrivate && sourceImage == nil && seed == nil && [1, 4].contains(count)
            && prompt.count <= 1_000 && negative.isEmpty && lora.isEmpty
    }

    var supportsReferencePair: Bool {
        switch route {
        case .phone: return model == StudioImageModel.fluxKlein.id
        case .pc: return isPrivate && pcModel.isFlux
        case .automatic, .nvidia: return false
        }
    }

    var referencePairBlocker: String? {
        guard secondReference != nil else { return nil }
        guard sourceImage != nil else { return "Vælg foto 1 først." }
        guard referenceMask == nil else { return "Fjern markeringen for at bruge to fotos sammen." }
        return supportsReferencePair ? nil : "Vælg FLUX.2 Klein på iPhone eller FLUX 2 på PC for at bruge begge fotos."
    }
}

struct StudioSessionPreferences {
    var textModel = DolphinPhoneRuntime.modelID
    var imageRoute = StudioImageRoute.phone
    var pcImageModel = StudioPCImageModel.flux2Adult
    var imageModel = "sd_v1.5_f16.ckpt"
    var referenceMode = StudioReferenceMode.preserve
    var lora = ""
    var voiceLanguage = "da-DK"
    var danishVoice = ""
    var englishVoice = ""
    var backdrop = Data()
    var idleMinutes = 5.0
    var modelTimeoutMinutes = 5.0
}

enum StudioGalleryFilter: String, CaseIterable, Identifiable {
    case all = "Alle", favorites = "Favoritter", today = "I dag", week = "Denne uge"
    var id: Self { self }
}

struct StudioImageSheet: Identifiable {
    enum Origin: Hashable { case gallery(URL), recent(URL), result(URL) }
    let url: URL
    var origin: Origin? = nil
    var id: URL { url }
}

struct StudioMultiShare: Identifiable {
    let id = UUID()
    let files: [URL]
}

struct StudioImageShareController: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct StudioImageViewer: View {
    let initialFiles: [URL]
    let library: [URL]
    let metadata: [URL: StudioImageDetails]
    let privateImages: [URL: Data]
    @State private var linkedFiles: [URL] = []
    private var files: [URL] { initialFiles + linkedFiles }
    @State var selected: URL
    @Environment(\.dismiss) var dismiss
    @State private var viewerDetails = StudioImageDetails()
    @State private var showViewerInfo = false

    init(files: [URL], selected: URL, privateImages: [URL: Data] = [:],
         library: [URL] = [], metadata: [URL: StudioImageDetails] = [:]) {
        self.initialFiles = files
        self.library = library
        self.metadata = metadata
        self.privateImages = privateImages
        _selected = State(initialValue: selected)
    }

    /// Kun rigtige filer i StudioImages-biblioteket har sidecar-metadata på
    /// disk. Private billeder lever kun i hukommelsen og får derfor ingen
    /// Del/Favorit/Info-række her — de deles og markeres fra studiet selv.
    private var selectedIsLibraryFile: Bool {
        privateImages[selected] == nil && selected.isFileURL
            && selected.deletingLastPathComponent() == StudioImageFiles.library
    }

    private func loadViewerDetails() {
        viewerDetails = StudioImageSidecar.read(selected) ?? StudioImageDetails()
    }

    // One hop at a time also handles missing originals and cyclic metadata.
    @ViewBuilder private var versionMenu: some View {
        let parentName = metadata[selected]?.parentImageName
        let parent = library.first { $0 != selected && $0.lastPathComponent == parentName }
        let children = library.filter { $0 != selected && metadata[$0]?.parentImageName == selected.lastPathComponent }
        if parentName != nil || !children.isEmpty {
            Menu {
                if let parent {
                    Button("Forrige version", systemImage: "arrow.uturn.backward") { showVersion(parent) }
                } else if parentName != nil {
                    Text("Forrige version mangler")
                }
                ForEach(Array(children.enumerated()), id: \.offset) { index, child in
                    Button("\(index + 1) · \(metadata[child]?.editOperation ?? "Ny version")") {
                        showVersion(child)
                    }
                }
            } label: {
                Label("Versioner", systemImage: "clock.arrow.circlepath")
            }
            .accessibilityLabel("Versioner")
        }
    }

    private func showVersion(_ file: URL) {
        guard library.contains(file) else { return }
        if !files.contains(file) { linkedFiles.append(file) }
        selected = file
    }

    private func toggleViewerFavorite() {
        guard selectedIsLibraryFile else { return }
        var updated = viewerDetails
        updated.favorite.toggle()
        if StudioImageSidecar.write(updated, for: selected) { viewerDetails = updated }
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selected) {
                ForEach(files, id: \.self) { file in
                    GeometryReader { size in
                        let limit = Int(max(size.size.width, size.size.height) * 3)
                        if let current = files.firstIndex(of: selected), let candidate = files.firstIndex(of: file),
                           abs(current - candidate) > 1 {
                            Color.clear
                        } else if let source = studioImageSource(file, privateImages: privateImages),
                           let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: max(1024, min(2400, limit))
                           ] as CFDictionary) {
                            Image(uiImage: UIImage(cgImage: thumbnail)).resizable().scaledToFit()
                                .frame(width: size.size.width, height: size.size.height)
                                .accessibilityLabel("Billede i fuld skærm")
                        } else {
                            ContentUnavailableView("Billedet mangler", systemImage: "photo")
                        }
                    }.tag(file)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: files.count > 1 ? .automatic : .never))
            .musePageSurface()
            .navigationTitle("Billedfremviser").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { versionMenu }
                ToolbarItem(placement: .topBarTrailing) { Button("Luk") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selectedIsLibraryFile { viewerActionBar }
            }
            .onAppear { loadViewerDetails() }
            .onChange(of: selected) { _, _ in loadViewerDetails() }
            .sheet(isPresented: $showViewerInfo) { viewerInfoSheet }
        }
    }

    /// Bundrække i fremviseren: Del, Favorit og Info for det viste billede.
    /// Favorit og Info bruger samme sidecar-metadata som galleriet
    /// (StudioImageSidecar nedenfor er den fælles læse/skrive-vej til
    /// <billede>.png.json), så der ikke opstår en parallel sandhed.
    private var viewerActionBar: some View {
        HStack(spacing: 8) {
            ShareLink(item: selected) {
                Label("Del", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44)
            }
            Button {
                toggleViewerFavorite()
            } label: {
                Label(viewerDetails.favorite ? "Favorit" : "Gem som favorit",
                      systemImage: viewerDetails.favorite ? "star.fill" : "star")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityLabel(viewerDetails.favorite ? "Fjern favorit" : "Gem som favorit")
            Button {
                showViewerInfo = true
            } label: {
                Label("Info", systemImage: "info.circle").frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.ultraThinMaterial)
    }

    private var viewerInfoSheet: some View {
        NavigationStack {
            Form {
                LabeledContent("Fil", value: selected.lastPathComponent)
                if let folder = viewerDetails.folder { LabeledContent("Mappe", value: folder) }
                if let edit = viewerDetails.editOperation { LabeledContent("Ændring", value: edit) }
                LabeledContent("Model", value: viewerDetails.model.map {
                    StudioImageModel(rawValue: $0)?.title ?? $0
                } ?? "Ikke registreret")
                LabeledContent("Seed", value: viewerDetails.seed.map { String($0) } ?? "Ikke registreret")
                LabeledContent("Trin", value: viewerDetails.steps.map { String($0) } ?? "Ikke registreret")
                LabeledContent("Favorit", value: viewerDetails.favorite ? "Ja" : "Nej")
                if let prompt = viewerDetails.prompt {
                    Section("Prompt") { Text(prompt).textSelection(.enabled) }
                }
                if let negative = viewerDetails.negativePrompt, !negative.isEmpty {
                    Section("Negativ prompt") { Text(negative).textSelection(.enabled) }
                }
                if !viewerDetails.tags.isEmpty {
                    Section("Tags") { Text(viewerDetails.tags.joined(separator: ", ")) }
                }
            }
            .musePageSurface()
            .navigationTitle("Billedinfo").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { showViewerInfo = false } }
        }
    }
}

/// Fælles sidecar-adgang for billedfremviseren: metadata ligger som JSON ved
/// siden af billedfilen (<navn>.png.json) i StudioImages-biblioteket, præcis
/// som galleriet gemmer dem via OfflineStudio.storeImageDetails.
enum StudioImageSidecar {
    static func read(_ file: URL) -> StudioImageDetails? {
        guard file.isFileURL, file.deletingLastPathComponent() == StudioImageFiles.library,
              let bytes = try? LocalFileStore.readBytes(from: file.appendingPathExtension("json"),
                                                        maximumBytes: 32_768)
        else { return nil }
        return try? JSONDecoder().decode(StudioImageDetails.self, from: bytes)
    }

    @discardableResult
    static func write(_ details: StudioImageDetails, for file: URL) -> Bool {
        guard file.isFileURL, file.deletingLastPathComponent() == StudioImageFiles.library,
              FileManager.default.fileExists(atPath: file.path),
              let bytes = try? JSONEncoder().encode(details), bytes.count <= 32_768
        else { return false }
        do {
            try LocalFileStore.writeBytes(bytes, to: file.appendingPathExtension("json"),
                                          within: StudioImageFiles.library)
            return true
        } catch { return false }
    }
}

func studioImageSource(_ file: URL, privateImages: [URL: Data]) -> CGImageSource? {
    if let bytes = privateImages[file] { return CGImageSourceCreateWithData(bytes as CFData, nil) }
    guard (try? LocalFileStore.checkedFileSize(file, maximumBytes: 80_000_000)) != nil else { return nil }
    return CGImageSourceCreateWithURL(file as CFURL, nil)
}

struct StudioImageComparisonSource {
    var results: Set<URL>
    let bytes: Data
    let mask: StudioReferenceMask?

    init?(result: URL, bytes: Data?, mask: StudioReferenceMask? = nil) {
        // The generation input has already been downsampled by StudioPhotoInput.
        guard let bytes, (1...2_000_000).contains(bytes.count) else { return nil }
        results = [result]
        self.bytes = bytes
        self.mask = mask
    }
}

struct StudioImageComparison: View {
    let source: StudioImageComparisonSource
    let result: UIImage
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Før og efter", isExpanded: $expanded) {
            if expanded {
                if let base = UIImage(data: source.bytes) {
                    StudioImageComparisonCanvas(base: base, result: result, mask: source.mask)
                        .padding(.top, FadedSpacing.s)
                } else {
                    FadedDetailText("Basebilledet kunne ikke vises.")
                }
            }
        }
        .frame(minHeight: 44)
    }
}

struct StudioImageComparisonCanvas: View {
    let base: UIImage
    let result: UIImage
    let mask: StudioReferenceMask?
    @Environment(\.fadedPalette) private var palette
    @State private var reveal = 0.5
    @State private var showsMask = true

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.s) {
            GeometryReader { geometry in
                let edge = geometry.size.width * CGFloat(1 - reveal)
                ZStack {
                    palette.background
                    fittedImage(result, in: geometry.size)
                    fittedImage(base, in: geometry.size, mask: showsMask ? mask : nil)
                        .background(palette.background)
                        .mask(alignment: .leading) { Rectangle().frame(width: edge) }
                    if reveal > 0, reveal < 1 {
                        Rectangle().fill(palette.text).frame(width: 2)
                            .padding(.horizontal, 1).background(palette.background)
                            .position(x: edge, y: geometry.size.height / 2)
                        Image(systemName: "arrow.left.and.right")
                            .font(.subheadline.bold()).foregroundStyle(palette.onIris)
                            .frame(width: 36, height: 36).background(palette.iris, in: Circle())
                            .overlay { Circle().strokeBorder(palette.onIris, lineWidth: 1) }
                            .frame(width: 52, height: 52).contentShape(Rectangle())
                            .position(x: edge, y: geometry.size.height / 2)
                            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("comparison"))
                                .onChanged { value in
                                    let fraction = Double(value.location.x / max(geometry.size.width, 1))
                                    reveal = max(0.01, min(0.99, 1 - fraction))
                                })
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .coordinateSpace(name: "comparison")
            .clipShape(.rect(cornerRadius: 20))
            .accessibilityHidden(true)
            HStack {
                FadedDetailText("Original")
                Spacer()
                FadedDetailText("Resultat")
            }
            Slider(value: $reveal, in: 0...1)
                .frame(minHeight: 44)
                .accessibilityLabel("Vis mere af basebilledet eller resultatet")
                .accessibilityValue("\(reveal.formatted(.percent.precision(.fractionLength(0)))) resultat")
            if mask != nil {
                Toggle("Vis markering på originalen", isOn: $showsMask).frame(minHeight: 44)
            }
        }
    }

    private func fittedImage(_ image: UIImage, in size: CGSize, mask: StudioReferenceMask? = nil) -> some View {
        let scale = min(size.width / max(1, image.size.width), size.height / max(1, image.size.height))
        return Image(uiImage: image).resizable()
            .frame(width: image.size.width * scale, height: image.size.height * scale)
            .overlay { if let mask { StudioReferenceMaskOverlay(mask: mask) } }
            .frame(width: size.width, height: size.height)
    }
}

enum SpeechRegion {
    // Migrate old language preferences without rewriting saved voice identifiers.
    static func preferred(_ locale: String) -> String {
        let base = locale.replacingOccurrences(of: "_", with: "-").split(separator: "-").first
        return base?.lowercased() == "en" ? "en-US" : locale
    }

    static func matches(_ candidate: String, language: String) -> Bool {
        let locale = candidate.replacingOccurrences(of: "_", with: "-").lowercased()
        if preferred(language) == "en-US" { return locale == "en-us" }
        return locale.split(separator: "-").first == language.lowercased().split(separator: "-").first
    }
}

enum LocalSpeechVoice {
    static let downloadHint = "Hent en Forbedret- eller Premium-stemme under Indstillinger → Tilgængelighed → Læs og tal (Oplæst indhold) → Stemmer."

    static var personalVoices: [AVSpeechSynthesisVoice] {
        guard AVSpeechSynthesizer.personalVoiceAuthorizationStatus == .authorized else { return [] }
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.voiceTraits.contains(.isPersonalVoice) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func options(language: String, includePersonalVoices: Bool = false) -> [AVSpeechSynthesisVoice] {
        let language = SpeechRegion.preferred(language)
        let systemVoices = AVSpeechSynthesisVoice.speechVoices().filter {
            !$0.voiceTraits.contains(.isPersonalVoice) && SpeechRegion.matches($0.language, language: language)
        }
            .sorted { lhs, rhs in
                let leftMatch = lhs.language == language
                let rightMatch = rhs.language == language
                if leftMatch != rightMatch { return leftMatch }
                if lhs.quality != rhs.quality { return lhs.quality.rawValue > rhs.quality.rawValue }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        let personal = includePersonalVoices ? personalVoices.filter {
            language != "en-US" || SpeechRegion.matches($0.language, language: language)
        } : []
        return personal + systemVoices
    }

    static func preferred(language: String) -> AVSpeechSynthesisVoice? {
        if let voice = options(language: language).first { return voice }
        guard let voice = AVSpeechSynthesisVoice(language: SpeechRegion.preferred(language)),
              SpeechRegion.matches(voice.language, language: language),
              !voice.voiceTraits.contains(.isPersonalVoice) else { return nil }
        return voice
    }

    static func resolve(identifier: String?, language: String) -> AVSpeechSynthesisVoice? {
        if let identifier, !identifier.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: identifier),
           !voice.voiceTraits.contains(.isPersonalVoice) || AVSpeechSynthesizer.personalVoiceAuthorizationStatus == .authorized {
            return voice
        }
        return preferred(language: language)
    }

    static func forReply(_ voice: AVSpeechSynthesisVoice?, language: String?) -> AVSpeechSynthesisVoice? {
        guard let language else { return voice }
        if let voice, SpeechRegion.matches(voice.language, language: language) {
            return voice
        }
        return preferred(language: language)
    }

    static func detectedReplyLanguage(_ text: String) -> String? {
        guard text.split(whereSeparator: \.isWhitespace).count >= 4 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1000)))
        let probabilities = recognizer.languageHypotheses(withMaximum: 1)
        if probabilities[.danish, default: 0] >= 0.8 { return "da-DK" }
        if probabilities[.english, default: 0] >= 0.8 { return "en-US" }
        return nil
    }

    static func utterance(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Double) -> AVSpeechUtterance {
        let result = AVSpeechUtterance(string: text)
        result.voice = voice
        result.rate = AVSpeechUtteranceDefaultSpeechRate * Float(rate.isFinite ? min(1.3, max(0.7, rate)) : 1)
        return result
    }

    static func replyText(_ text: String) -> String {
        let prose = text.components(separatedBy: "```").enumerated().compactMap { index, block in
            index.isMultiple(of: 2) ? block : nil
        }.joined(separator: "\n\n")
        let spoken = prose.replacingOccurrences(of: #"(?m)^[ \t]*(?:#{1,6}|[-*+>])[ \t]+"#,
                                               with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return text }
        let markdown = try? AttributedString(markdown: spoken, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        let readable = markdown.map { String($0.characters) } ?? spoken
        return PCSpeechPassages.spokenProse(readable)
    }

    static func label(_ voice: AVSpeechSynthesisVoice) -> String {
        "\(voice.name) · \(qualityLabel(voice)) · \(voice.language)"
    }

    static func qualityLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        if voice.voiceTraits.contains(.isPersonalVoice) { return "Personlig" }
        return switch voice.quality {
        case .premium: "Premium"
        case .enhanced: "Forbedret"
        default: "Standard"
        }
    }

    /// Samme prøvetekst på dansk og amerikansk engelsk (03B): samme indhold,
    /// samme tidspunkt og samme spørgsmål, så stemmerne kan sammenlignes
    /// direkte på tværs af sprog. Alle prøver i appen bruger denne tekst.
    static func previewSentence(language: String) -> String {
        switch language.split(separator: "-").first.map(String.init) ?? "" {
        case "en": "Hello! The train leaves at four thirty. Should I remind you?"
        case "es": "Hola. Así suena mi voz en FadedAI."
        case "zh": "你好！这是我在 FadedAI 里的声音。"
        default: "Hej! Toget kører klokken halv fem. Skal jeg minde dig om det?"
        }
    }
}
