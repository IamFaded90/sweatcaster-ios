// OfflineStudioGallery.swift
// Viser billedhistorik, metadata og eksplicit eksport til Fotos.

import ImageIO
import LocalAuthentication
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor private struct StudioPhotoSaveButton: View {
    let file: URL
    let saving: Bool
    let unlocked: Bool
    let confirm: (Data) throws -> Void
    private struct Preview: Identifiable {
        let id = UUID()
        let data: Data
        let image: UIImage
    }
    @State private var preview: Preview?
    @State private var failed = false

    var body: some View {
        Button(saving ? "Gemmer…" : "Gem", systemImage: "square.and.arrow.down") {
            guard unlocked, file.deletingLastPathComponent() == StudioImageFiles.library,
                  let data = try? LocalFileStore.readBytes(from: file, maximumBytes: 64_000_000),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1_800
                  ] as CFDictionary) else { failed = true; return }
            preview = Preview(data: data, image: UIImage(cgImage: image))
        }
        .frame(minHeight: 44)
        .accessibilityLabel("Se billede før du gemmer i Fotos")
        .disabled(saving || !unlocked)
        .alert("Billedet kunne ikke åbnes", isPresented: $failed) { Button("OK") {} }
        .onChange(of: unlocked) { _, available in if !available { preview = nil } }
        .sheet(item: $preview) { item in
            LocalSavePreview(title: "Gennemgå billede", scope: "Gemmer en kopi i Fotos. Originalen bevares i FadedAI.",
                             action: "Gem i Fotos", approve: { try confirm(item.data) }) {
                Image(uiImage: item.image).resizable().scaledToFit()
                    .accessibilityLabel("Billedet der gemmes i Fotos")
            }
        }
    }
}

/// Plan 11 Runde 04 (B): sorteringsvalg i galleriet. Lagerformatet er
/// uændret — sorteringen sker kun på den cachede, filtrerede liste.
enum StudioGallerySort: String, CaseIterable, Identifiable {
    case newest = "Nyeste"
    case oldest = "Ældste"
    case model = "Model (A-Å)"
    var id: Self { self }
}

/// Plan 11 Runde 04 (B): søge- og sorteringstilstand for galleriet.
/// OfflineStudios @State-variabler bor i OfflineStudio.swift (et andet
/// holds fil), så tilstanden ejes her i Gallery-filen af denne lille boks;
/// `rebuildGalleryCache()` læser den direkte, og bindings nedenfor kalder
/// den efter hver ændring. Det er kun UI-tilstand — ingen ny datamodel
/// for billeder eller metadata.
final class StudioGalleryQuery {
    static let shared = StudioGalleryQuery()
    var searchText = ""
    var sort: StudioGallerySort = .newest
    private init() {}
}

struct StudioGalleryIndex: Sendable {
    var files: [URL] = []
    var dates: [URL: Date] = [:]
    var modified: [URL: Date] = [:]
    var details: [URL: StudioImageDetails] = [:]
}

struct StudioGalleryThumbnail: View {
    let file: URL
    let modified: Date?
    let fallback: Color
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(fallback)
            }
        }
        .task(id: modified) {
            let thumbnail = await StudioGalleryThumbnailCache.shared.image(for: file, in: StudioImageFiles.library)
            guard !Task.isCancelled else { return }
            image = thumbnail.map { UIImage(cgImage: $0) }
        }
    }
}

extension OfflineStudio {
    @ViewBuilder
    var studioGalleryPage: some View {
        let gallery = ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    studioImageHistory
                }.padding(16)
            }
            .onChange(of: imageViewer?.url) { opened, current in
                if current == nil, let opened, filteredImageHistory.contains(opened) { scroll.scrollTo(opened) }
            }
            .onScrollPhaseChange { _, phase in if phase == .interacting { resetIdleTimer() } }
            // Plan 11 Runde 04 (B): tekstsøgning i prompt, tags og model
            // fra sidecar-metadata (StudioImageDetails). De eksisterende
            // filtre (Alle/Favoritter/I dag/Denne uge + tag) gælder stadig
            // ved siden af søgningen.
            .searchable(text: gallerySearchBinding, prompt: "Søg i prompt, tags og model")
        }
        if privateSession { gallery } else { gallery.refreshable { await refreshPublicGallery() } }
    }

    private var retentionSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { privateAutoClear }, set: { enabled in
                if enabled { confirmAutoClear = true } else { confirmKeepPrivate = true }
            })) {
                Label("Ryd automatisk ved lukning", systemImage: privateAutoClear ? "eraser" : "lock.shield")
                    .font(.headline)
            }
            .frame(minHeight: 44)
            Text(privateRetentionHint).font(.subheadline).foregroundStyle(palette.secondary)
            if let privateArchiveIssue {
                Label(privateArchiveIssue, systemImage: "exclamationmark.triangle").font(.callout)
            }
        }
        .confirmationDialog("Behold indhold på denne iPhone?", isPresented: $confirmKeepPrivate, titleVisibility: .visible) {
            Button("Behold og lås") {
                guard canShowStudio, loaded else { return }
                if savePrivateContinuation(enabling: true) { privateAutoClear = false }
                resetIdleTimer()
            }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text("Chat, kladder, scene, note, sendte fotos og private billeder gemmes lokalt, indtil du rydder dem. Du skal låse op igen. Midlertidige PC-job gemmes ikke.")
        }
        .confirmationDialog("Slå automatisk rydning til?", isPresented: $confirmAutoClear, titleVisibility: .visible) {
            Button("Slet gemt kopi og slå til", role: .destructive) {
                guard canShowStudio, loaded else { return }
                if discardPrivateContinuation() { privateAutoClear = true }
                resetIdleTimer()
            }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text("Kopien på iPhone slettes nu. Den åbne samtale ryddes, når du lukker studiet eller tiden løber ud. Modeller og kopier i Fotos bevares.")
        }
    }

    private func studioPanelTile(_ panel: StudioPanel, _ title: String, _ symbol: String, _ picture: Image?) -> some View {
        let opened = panel == studioPanel
        return Button {
            if isStudioReading(.preview) { stopStudioSpeech() }
            withAnimation(calmPanelMotion || reducePanelMotion ? nil : .easeInOut(duration: 0.18)) {
                studioPanel = opened ? nil : panel
            }
        } label: {
            LumiStudioTile(title: title, symbol: symbol, picture: picture, height: 106, selected: opened)
        }.buttonStyle(MusePress()).accessibilityValue(opened ? "Åben" : "Lukket")
    }

    private var studioSettingsTiles: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: studioTypeSize.isAccessibilitySize ? 1 : 2)
        return VStack(alignment: .leading, spacing: 12) {
            if !imageOnly {
                LazyVGrid(columns: columns, spacing: 10) {
                    studioPanelTile(.conversation, "Samtale", "bubble.left.and.bubble.right",
                                    palette.isDark ? MusePlace.models.darkArtwork : MusePlace.models.artwork)
                    studioPanelTile(.voice, "Stemme", "mic", MuseTool.mic.artwork)
                }
                if studioPanel == .conversation {
                    FadedCard {
                        if privateSession { sessionChatSettings } else { privateSettings }
                    }
                } else if studioPanel == .voice {
                    FadedCard { studioVoiceSettings }
                }
            }
            LazyVGrid(columns: columns, spacing: 10) {
                studioPanelTile(.pictures, "Billeder", "photo",
                                palette.isDark ? MusePlace.studio.darkArtwork : MusePlace.studio.artwork)
                studioPanelTile(.storage, "Oprydning", "internaldrive", MuseTool.office.artwork)
            }
            if studioPanel == .pictures {
                FadedCard { VStack(alignment: .leading, spacing: 14) { privateImageSettings } }
            } else if studioPanel == .storage {
                FadedCard { studioStorageSettings }
            }
        }
    }

    private var studioStorageSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioRAMStatus()
            if privateSession {
                FadedSecondaryButton("Ryd kun denne session", icon: "lock", role: .destructive) {
                    panicDeletesDownloads = false
                    confirmStudioPanic = true
                }.disabled(task != nil)
                FadedDetailText("Dine hentede modeller bliver på telefonen.")
            } else if !imageOnly {
                FadedSecondaryButton("Slet studiets indhold og modeller", icon: "trash", role: .destructive) {
                    panicDeletesDownloads = true
                    confirmStudioPanic = true
                }.disabled(task != nil)
            }
        }
    }

    var studioSettingsPage: some View {
        Group {
            if canShowStudio {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 8) {
                                if privateSession && !imageOnly {
                                    retentionSettings
                                } else {
                                    Label(privateSession ? "Kun denne session" : "Dit studio", systemImage: "lock.shield").font(.title2.bold())
                                    Text(privateSession ? "Midlertidige billeder ryddes ved lukning. Kopier i Fotos bevares."
                                        : "Tilpas din lokale samtale, stemme og baggrund ét sted.")
                                        .font(.subheadline).foregroundStyle(palette.secondary)
                                }
                            }
                        }
                        studioSettingsTiles
                    }.padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
                .textFieldStyle(.fadedTask)
                .simultaneousGesture(TapGesture().onEnded { resetIdleTimer() })
                .onScrollPhaseChange { _, phase in if phase == .interacting { resetIdleTimer() } }
            } else { Color.clear }
        }
        .background { FadedBackground(variant: privateSession ? .privateChat : .studio) }
        .navigationTitle("Indstillinger").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(false)
        .privacySensitive()
    }

    func refreshPublicGallery() async {
        guard !privateSession, sessionUnlocked else { return }
        let ticket = UUID()
        galleryLoadID = ticket
        galleryError = nil
        defer { if galleryLoadID == ticket { galleryLoadID = nil } }
        let directory = historyFolder
        while !Task.isCancelled, galleryLoadID == ticket, sessionUnlocked {
            let revision = galleryMutation
            let reader = Task.detached(priority: .utility) { try Self.readGalleryIndex(at: directory) }
            do {
                let snapshot = try await withTaskCancellationHandler {
                    try await reader.value
                } onCancel: {
                    reader.cancel()
                }
                guard !Task.isCancelled, galleryLoadID == ticket, sessionUnlocked else { return }
                guard revision == galleryMutation else { continue }
                galleryIndex = snapshot
                galleryHasLoaded = true
                selectedGalleryImages.formIntersection(snapshot.files)
                normalizeGalleryTag()
                rebuildGalleryCache()
            } catch {
                guard !Task.isCancelled, galleryLoadID == ticket, sessionUnlocked else { return }
                AppDiagnostics.record(error)
                galleryError = "Galleriet kunne ikke åbnes. Lås telefonen op, og prøv igen."
            }
            return
        }
    }

    func resetPublicGallery() {
        StudioGalleryThumbnailCache.shared.clear()
        galleryLoadID = nil
        galleryHasLoaded = false
        galleryError = nil
        galleryMutation &+= 1
        galleryIndex = StudioGalleryIndex()
        selectedGalleryImages.removeAll()
        galleryTag = ""
        StudioGalleryQuery.shared.searchText = ""
        StudioGalleryQuery.shared.sort = .newest
        rebuildGalleryCache()
    }

    nonisolated private static func readGalleryIndex(at directory: URL) throws -> StudioGalleryIndex {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        let candidates: [URL]
        do {
            candidates = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        } catch where LocalFileStore.isMissing(error) {
            return StudioGalleryIndex()
        }
        var index = StudioGalleryIndex()
        for file in candidates where file.pathExtension == "png" {
            if Task.isCancelled { break }
            guard let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            index.files.append(file)
            index.dates[file] = values.creationDate
            index.modified[file] = values.contentModificationDate
            if let bytes = try? LocalFileStore.readBytes(from: metadataURL(file), maximumBytes: 32_768),
               let details = try? JSONDecoder().decode(StudioImageDetails.self, from: bytes) {
                index.details[file] = details
            }
        }
        index.files.sort { $0.lastPathComponent > $1.lastPathComponent }
        return index
    }

    private func normalizeGalleryTag() {
        let details = privateSession ? transientDetails : galleryIndex.details
        if !galleryTag.isEmpty, !details.values.contains(where: { $0.tags.contains(galleryTag) }) {
            galleryTag = ""
        }
    }

    func deleteImage(_ file: URL) {
        do {
            if privateSession {
                guard privateImages.removeValue(forKey: file) != nil else { return }
            } else {
                try StudioImageFiles.deleteSavedImage(file)
                galleryMutation &+= 1
                galleryIndex.files.removeAll { $0 == file }
                galleryIndex.dates.removeValue(forKey: file)
                galleryIndex.modified.removeValue(forKey: file)
                galleryIndex.details.removeValue(forKey: file)
            }
            transientDetails.removeValue(forKey: file)
            normalizeGalleryTag()
            rebuildGalleryCache()
            selectedGalleryImages.remove(file)
            batchImageURLs.removeAll { $0 == file }
            if imageComparisonSource?.results.remove(file) != nil, imageComparisonSource?.results.isEmpty == true { imageComparisonSource = nil }
            if imageURL == file {
                imageURL = nil
                if let first = batchImageURLs.first { selectBatchImage(first) }
            }
            pendingImageDeletion = nil
            if !keepsPrivateSession || savePrivateContinuation() { status = "Billedet er slettet." }
        } catch { AppDiagnostics.record(error); status = "Billedet kunne ikke slettes." }
    }

    nonisolated private static func metadataURL(_ file: URL) -> URL { file.appendingPathExtension("json") }

    func imageDetails(_ file: URL) -> StudioImageDetails {
        transientDetails[file] ?? galleryIndex.details[file] ?? StudioImageDetails()
    }

    func storeImageDetails(_ details: StudioImageDetails, for file: URL) {
        if privateImages[file] != nil {
            transientDetails[file] = details
            schedulePrivateSave()
            normalizeGalleryTag()
            rebuildGalleryCache()
            return
        }
        guard !privateSession, file.isFileURL, file.deletingLastPathComponent() == historyFolder,
              FileManager.default.fileExists(atPath: file.path) else { return }
        galleryMutation &+= 1
        if !galleryIndex.files.contains(file) {
            let index = galleryIndex.files.firstIndex { $0.lastPathComponent < file.lastPathComponent }
                ?? galleryIndex.files.endIndex
            galleryIndex.files.insert(file, at: index)
        }
        do {
            let bytes = try JSONEncoder().encode(details)
            guard bytes.count <= 32_768 else { throw LocalFileStore.Failure.tooLarge }
            try LocalFileStore.writeBytes(bytes, to: Self.metadataURL(file), within: historyFolder)
            galleryIndex.details[file] = details
            normalizeGalleryTag()
        } catch { AppDiagnostics.record(error); status = "Billedets oplysninger kunne ikke gemmes." }
        rebuildGalleryCache()
    }

    var filteredImageHistory: [URL] { cachedFilteredHistory }

    /// Plan 11 Runde 04 (B): binding til søgefeltet. Hver ændring bygger
    /// den filtrerede cache forfra med det samme, så listen følger teksten.
    var gallerySearchBinding: Binding<String> {
        Binding(get: { StudioGalleryQuery.shared.searchText },
                set: { StudioGalleryQuery.shared.searchText = $0
                       selectedGalleryImages.removeAll()
                       rebuildGalleryCache() })
    }

    /// Plan 11 Runde 04 (B): binding til sorteringsvalget.
    var gallerySortBinding: Binding<StudioGallerySort> {
        Binding(get: { StudioGalleryQuery.shared.sort },
                set: { StudioGalleryQuery.shared.sort = $0
                       selectedGalleryImages.removeAll()
                       rebuildGalleryCache() })
    }

    /// Plan 11 Runde 04 (B): de mest brugte tags som hurtigfilter-chips.
    /// Ægte mapper findes ikke i datamodellen — StudioImageDetails har kun
    /// `tags: [String]`, så "Samlinger" er bevidst bygget på tags i stedet
    /// for en parallel datamodel. Ægte mapper er en Codex-opgave, hvis de
    /// ønskes senere. Kun tags, der faktisk findes, vises.
    var mostUsedGalleryTags: [String] {
        let details = privateSession ? transientDetails : galleryIndex.details
        var counts: [String: Int] = [:]
        for detail in details.values { for tag in detail.tags { counts[tag, default: 0] += 1 } }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(8).map(\.key)
    }

    /// Plan 11 Runde 04 (B): "Fjern baggrund" i galleriet. Bruger den
    /// eksisterende LocalBackgroundRemoval (Vision på telefonen) og gemmer
    /// resultatet som et NYT billede i StudioImages-biblioteket med en kopi
    /// af kildens metadata plus tagget "baggrund fjernet". Originalen røres
    /// ikke. I en privat session kaldes funktionen aldrig: menuen deaktiverer
    /// handlingen der, fordi private billeder kun må leve i hukommelsen og
    /// intet må skrives til disk — se forklaringsteksten i imageActionMenu.
    func removeGalleryBackground(_ file: URL) {
        guard !privateSession, file.deletingLastPathComponent() == historyFolder else { return }
        let sourceDetails = imageDetails(file)
        run("Fjerner baggrund…") {
            do {
                let data = try LocalFileStore.readBytes(from: file, maximumBytes: 64_000_000)
                let result = try await LocalBackgroundRemoval.remove(data)
                guard !privateSession, sessionUnlocked else { return }
                try StudioImageFiles.prepare(historyFolder)
                let destination = try LocalFileStore.safeWriteURL(StudioImageFiles.destination(in: historyFolder),
                                                                  within: historyFolder)
                try LocalFileStore.writeBytes(result, to: destination, within: historyFolder)
                var details = sourceDetails
                if !details.tags.contains("baggrund fjernet") { details.tags.append("baggrund fjernet") }
                storeImageDetails(details, for: destination)
                status = "Ny version uden baggrund er gemt i galleriet. Originalen er uændret."
            } catch {
                AppDiagnostics.record(error)
                status = "Baggrunden kunne ikke fjernes fra dette billede. Originalen er uændret."
            }
        }
    }

    func rebuildGalleryCache() {
        let calendar = Calendar.current
        let now = Date()
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let details = privateSession ? transientDetails : galleryIndex.details
        cachedGalleryTags = Array(Set(details.values.flatMap(\.tags))).sorted()
        // Plan 11 Runde 04 (B): tekstsøgning mod prompt, tags og modelnavn
        // fra sidecar-metadata. Tom søgetekst filtrerer intet fra.
        let query = StudioGalleryQuery.shared.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        cachedFilteredHistory = history.filter { file in
            let metadata = imageDetails(file)
            guard galleryTag.isEmpty || metadata.tags.contains(galleryTag) else { return false }
            if !query.isEmpty {
                let fields = [metadata.prompt ?? "", metadata.model ?? ""] + metadata.tags
                guard fields.contains(where: { $0.localizedCaseInsensitiveContains(query) }) else { return false }
            }
            switch galleryFilter {
            case .all: return true
            case .favorites: return metadata.favorite
            case .today, .week:
                let date = file.lastPathComponent.split(separator: "-").first.flatMap { Double($0) }
                    .map { Date(timeIntervalSince1970: $0 / 1000) }
                    ?? galleryIndex.dates[file]
                guard let date else { return false }
                return galleryFilter == .today ? calendar.isDate(date, inSameDayAs: now) : date >= startOfWeek && date <= now
            }
        }
        // Plan 11 Runde 04 (B): sortering af den filtrerede liste.
        // `history` er allerede nyeste først (filnavn faldende).
        switch StudioGalleryQuery.shared.sort {
        case .newest:
            break
        case .oldest:
            cachedFilteredHistory.reverse()
        case .model:
            cachedFilteredHistory.sort { first, second in
                let firstModel = imageDetails(first).model ?? ""
                let secondModel = imageDetails(second).model ?? ""
                // Billeder uden registreret model lægges sidst.
                if firstModel.isEmpty != secondModel.isEmpty { return !firstModel.isEmpty }
                let order = firstModel.localizedCaseInsensitiveCompare(secondModel)
                if order != .orderedSame { return order == .orderedAscending }
                return first.lastPathComponent > second.lastPathComponent
            }
        }
    }

    private var studioImageHistory: some View {
        let files = filteredImageHistory
        let tags = cachedGalleryTags
        return LazyVStack(alignment: .leading, spacing: FadedSpacing.section) {
            if palette.theme == .faded {
                HStack(spacing: 10) {
                    Image(systemName: privateSession ? "lock.shield" : "photo.stack")
                        .foregroundStyle(palette.cyan)
                        .frame(width: 40, height: 40)
                        .background(FadedBoardTheme.reflection, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    Text(keepsPrivateSession ? "Private billeder" : privateSession ? "Denne session" : "Dine billeder")
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if privateSession || (galleryHasLoaded && galleryError == nil) {
                        Text("\(files.count)").font(.subheadline.bold().monospacedDigit())
                            .foregroundStyle(palette.cyan).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(palette.cyan.opacity(0.13), in: Capsule())
                            .accessibilityLabel("Antal viste billeder: \(files.count)")
                    }
                }
            } else {
                FadedSectionHeader("Billedgalleri")
            }
            if privateSession {
                Text("Op til 16 billeder. De ældste ryddes ved pladsmangel.")
                    .font(.caption).foregroundStyle(palette.secondary)
            }
            if studioTypeSize.isAccessibilitySize { galleryFilterPicker.pickerStyle(.menu).frame(minHeight: 44) }
            else { galleryFilterPicker.pickerStyle(.segmented) }
            if !tags.isEmpty {
                Picker("Tag", selection: $galleryTag) {
                    Text("Alle tags").tag("")
                    ForEach(tags, id: \.self) { Text($0).tag($0) }
                }
            }
            // Plan 11 Runde 04 (B): sorteringsvalg ved siden af filtrene.
            Picker("Sortering", selection: gallerySortBinding) {
                ForEach(StudioGallerySort.allCases) { sort in Text(sort.rawValue).tag(sort) }
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44)
            // Plan 11 Runde 04 (B): "Samlinger" som hurtigfiltre over de
            // mest brugte tags. Tags er samlingerne i den nuværende
            // datamodel; ægte mapper kræver en modelændring (Codex-opgave).
            if !mostUsedGalleryTags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Samlinger · dine mest brugte tags").font(.subheadline.bold())
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(mostUsedGalleryTags, id: \.self) { tag in
                                Button(tag) { galleryTag = galleryTag == tag ? "" : tag }
                                    .font(.subheadline.weight(galleryTag == tag ? .bold : .regular))
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 44)
                                    .background(galleryTag == tag ? palette.cyan.opacity(0.25) : palette.card, in: Capsule())
                                    .accessibilityLabel("Filtrér på tagget \(tag)")
                                    .accessibilityValue(galleryTag == tag ? "Valgt" : "")
                            }
                        }
                    }
                    Text("Tags fungerer som samlinger. Ægte mapper findes ikke i billeddataene endnu.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
            }
            if !files.isEmpty || selectingGalleryImages {
                Button(selectingGalleryImages ? "Afslut valg" : "Vælg flere billeder", systemImage: "checkmark.circle") {
                    selectingGalleryImages.toggle()
                    if !selectingGalleryImages { selectedGalleryImages.removeAll() }
                }.frame(minHeight: 44)
            }
            if selectingGalleryImages {
                ViewThatFits(in: .horizontal) {
                    HStack { gallerySelectionActions }
                    VStack(alignment: .leading) { gallerySelectionActions }
                }
            }
            if !privateSession, let galleryError {
                RetryNotice(message: galleryError) { Task { await refreshPublicGallery() } }
            } else if !privateSession && !galleryHasLoaded {
                LoadingSkeleton(label: "Åbner billedgalleriet…")
            } else if files.isEmpty {
                if galleryFilter != .all || !galleryTag.isEmpty || !StudioGalleryQuery.shared.searchText.isEmpty {
                    FadedEmptyState(icon: "photo.on.rectangle", title: "Ingen billeder matcher",
                                    detail: "Vis alle billeder for at se resten af galleriet.", actionTitle: "Ryd filtre") {
                        galleryFilter = .all
                        galleryTag = ""
                        StudioGalleryQuery.shared.searchText = ""
                        rebuildGalleryCache()
                    }
                } else if palette.theme == .faded {
                    Button { studioPage = .images } label: {
                        LumiStudioTile(title: "Lav dit første billede", symbol: "paintpalette",
                                       picture: MuseTool.watercolor.artwork, subtitle: "Galleriet er tomt", height: 165)
                    }.buttonStyle(MusePress())
                } else {
                    FadedEmptyState(icon: "photo.on.rectangle", title: "Ingen billeder endnu",
                                    detail: "Beskriv motivet, og tryk Lav billede.", actionTitle: "Åbn Billeder") { studioPage = .images }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: studioTypeSize.isAccessibilitySize || (palette.theme == .faded && files.count == 1) ? 1 : 2),
                      alignment: .leading, spacing: 12) {
                ForEach(files, id: \.self) { file in galleryImageCard(file).id(file) }
            }
        }
        .onChange(of: galleryFilter) { _, _ in selectedGalleryImages.removeAll() }
        .onChange(of: galleryTag) { _, _ in selectedGalleryImages.removeAll() }
    }

    private var galleryFilterPicker: some View {
        Picker("Filter", selection: $galleryFilter) {
            ForEach(StudioGalleryFilter.allCases) { filter in Text(filter.rawValue).tag(filter) }
        }
    }

    private func galleryImageCard(_ file: URL) -> some View {
        let details = imageDetails(file)
        let selected = selectedGalleryImages.contains(file)
        let shape = RoundedRectangle(cornerRadius: 14)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if selectingGalleryImages {
                    if selectedGalleryImages.remove(file) == nil { selectedGalleryImages.insert(file) }
                } else {
                    imageViewer = StudioImageSheet(url: file)
                }
            } label: {
                Rectangle().fill(palette.raised).aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if privateSession {
                            if let image = studioThumbnail(file, maxPixelSize: 384) {
                                Image(uiImage: image).resizable().scaledToFill()
                            } else {
                                Image(systemName: "photo").foregroundStyle(palette.secondary)
                            }
                        } else {
                            StudioGalleryThumbnail(file: file, modified: galleryIndex.modified[file], fallback: palette.secondary)
                        }
                    }
                    .clipShape(shape)
                    .overlay(alignment: .topLeading) {
                        if palette.theme == .faded && details.favorite {
                            Image(systemName: "star.fill").font(.caption.bold())
                                .foregroundStyle(.white).padding(8)
                                .background(.black.opacity(0.65), in: Circle()).padding(6)
                                .accessibilityHidden(true)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if selectingGalleryImages {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(palette.isDark ? palette.lime : palette.text)
                                .frame(width: 36, height: 36)
                                .fadedGlassSurface()
                                .padding(6)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(details.prompt.map { String($0.prefix(100)) } ?? "Gemt billede")
            .accessibilityValue(details.favorite ? "Favorit" : "")
            .accessibilityAddTraits(selected ? .isSelected : [])
            Text(details.prompt.map { String($0.prefix(72)) } ?? "Gemt billede")
                .font(.caption).foregroundStyle(palette.text).lineLimit(2)
            if !details.tags.isEmpty {
                Text(details.tags.joined(separator: " · ")).font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
            }
            if !selectingGalleryImages {
                if palette.theme == .faded {
                    Button { continueStudioImage(file) } label: {
                        Label("Redigér", systemImage: "wand.and.stars")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.cyan)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(FadedBoardTheme.reflection, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(MusePress())
                    .accessibilityHint("Brug som udgangspunkt for et nyt billede. Originalen bevares.")
                    .disabled(task != nil || (privateSession && privateImages[file] == nil))
                }
                if privateSession {
                    privatePhotoButton(file)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { publicImageActions(file) }
                        VStack(alignment: .leading, spacing: 2) { publicImageActions(file) }
                    }
                }
                imageActionMenu(file)
            }
        }
        .padding(8).background(palette.card, in: shape)
        .overlay {
            shape.strokeBorder(selected ? (palette.theme == .faded ? palette.cyan : palette.lime) : palette.border,
                               lineWidth: selected && palette.theme == .faded ? 2 : 1)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder func publicImageActions(_ file: URL) -> some View {
        StudioPhotoSaveButton(file: file, saving: photosSaving.contains(file), unlocked: sessionUnlocked && !privateSession) { data in
            try saveImageToPhotos(file, reviewed: data)
        }
        ShareLink(item: file) { Label("Del", systemImage: "square.and.arrow.up").frame(minHeight: 44) }
    }

    @ViewBuilder private var gallerySelectionActions: some View {
        if privateSession {
            Button("Gem valgte i Fotos", systemImage: "square.and.arrow.down") {
                let files = filteredImageHistory.filter { selectedGalleryImages.contains($0) }
                pendingPrivatePhoto = StudioMultiShare(files: files)
            }.frame(minHeight: 44).disabled(selectedGalleryImages.isEmpty || task != nil || photoAuthentication != nil)
        } else {
            Button("Del valgte (\(selectedGalleryImages.count))", systemImage: "square.and.arrow.up") {
                studioShareSheet = StudioMultiShare(files: filteredImageHistory.filter { selectedGalleryImages.contains($0) })
            }.frame(minHeight: 44).disabled(selectedGalleryImages.isEmpty)
        }
        Button("Slet valgte", systemImage: "trash", role: .destructive) { confirmGalleryDelete = true }
            .frame(minHeight: 44).disabled(selectedGalleryImages.isEmpty || task != nil)
    }

    func imageActionMenu(_ file: URL) -> some View {
        Menu("Billedhandlinger", systemImage: "ellipsis.circle") {
            if !privateSession, file.deletingLastPathComponent() == historyFolder {
                ShareLink(item: file) { Label("Del", systemImage: "square.and.arrow.up") }
                Button("Kopiér billede", systemImage: "doc.on.doc") { copyStudioImage(file) }
            }
            if !privateSession || privateImages[file] != nil {
                Button(imageDetails(file).favorite ? "Fjern favorit" : "Gem som favorit", systemImage: "star") {
                    var info = imageDetails(file)
                    info.favorite.toggle()
                    storeImageDetails(info, for: file)
                }
            }
            Button("Info og tags", systemImage: "info.circle") {
                tagsDraft = imageDetails(file).tags.joined(separator: ", ")
                imageDetailsSheet = StudioImageSheet(url: file)
            }
            Button("Viderebyg på billede", systemImage: "wand.and.stars") { continueStudioImage(file) }
                .disabled(task != nil || (privateSession && privateImages[file] == nil))
            // Plan 11 Runde 04 (B): baggrundsfjernelse direkte i galleriet.
            // Deaktiveret i privat session — se forklaringen nedenfor.
            Button("Fjern baggrund", systemImage: "person.crop.rectangle") { removeGalleryBackground(file) }
                .disabled(task != nil || privateSession)
            if privateSession {
                Text("Baggrund kan ikke fjernes i en privat session: den nye version gemmes på disk i galleriet, og private billeder må kun leve i hukommelsen.")
            }
            // Plan 11 Runde 04 (B): ærlig tekst — forstørrelsen er
            // CILanczos-interpolation, ikke AI-opskalering.
            Button("Forstør til 4K", systemImage: "arrow.up.left.and.arrow.down.right") { upscaleImage(file) }
                .disabled(task != nil)
            Text("Forstørrelse til 4K sker med interpolation — ikke AI-opskalering.")
            Button("Slet", systemImage: "trash", role: .destructive) { pendingImageDeletion = file }
                .disabled(task != nil)
        }.frame(minHeight: 44)
    }

    func copyStudioImage(_ file: URL) {
        guard !privateSession, file.isFileURL, file.deletingLastPathComponent() == historyFolder else { return }
        do {
            let image = try LocalFileStore.readBytes(from: file, maximumBytes: 64_000_000)
            UIPasteboard.general.setItems([[UTType.png.identifier: image]], options: [.localOnly: true])
            status = "Billedet er kopieret."
        } catch {
            AppDiagnostics.record(error)
            status = "Billedet kunne ikke kopieres."
        }
    }

    private func continueStudioImage(_ file: URL) {
        guard sessionUnlocked, studioPhase == .active, task == nil,
              privateSession ? privateImages[file] != nil : file.deletingLastPathComponent() == historyFolder else { return }
        guard let data = studioThumbnail(file, maxPixelSize: 768)?.jpegData(compressionQuality: 0.9) else {
            status = "Billedet kunne ikke åbnes til redigering."
            return
        }
        let photo = privateImages[file].map { StudioEditingPhoto(bytes: $0, preview: data) }
        guard acceptStudioImageDrop(data, editingPhoto: photo) else { return }
        if !privateSession { studioImageRoute = .phone }
        studioPage = .images
        Task { @MainActor in
            await Task.yield()
            imagePromptFocused = true
        }
    }

    func imageDetailsView(_ file: URL) -> some View {
        let details = imageDetails(file)
        return NavigationStack {
            Form {
                LabeledContent("Model", value: details.model ?? "Ikke registreret")
                LabeledContent("Seed", value: details.seed.map { String($0) } ?? "Ikke registreret")
                LabeledContent("Trin", value: details.steps.map { String($0) } ?? "Ikke registreret")
                if let prompt = details.prompt {
                    Section("Prompt") {
                        if privateSession { Text(prompt) } else { Text(prompt).textSelection(.enabled) }
                    }
                }
                if let negative = details.negativePrompt, !negative.isEmpty {
                    Section("Negativ prompt") {
                        if privateSession { Text(negative) } else { Text(negative).textSelection(.enabled) }
                    }
                }
                if file.deletingLastPathComponent() == historyFolder || privateImages[file] != nil {
                    TextField("Tags, adskilt med komma", text: $tagsDraft)
                    Button("Gem tags") {
                        var updated = details
                        updated.tags = Array(Set(tagsDraft.split(separator: ",").map {
                            String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
                        }.filter { !$0.isEmpty })).sorted().prefix(12).map { $0 }
                        storeImageDetails(updated, for: file)
                        imageDetailsSheet = nil
                    }
                }
            }.musePageSurface().navigationTitle("Billedinfo").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Luk") { imageDetailsSheet = nil } }
        }
    }

    func studioThumbnail(_ file: URL, maxPixelSize: Int) -> UIImage? {
        autoreleasepool {
            guard let source = studioImageSource(file, privateImages: privateImages),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
                  ] as CFDictionary) else { return nil }
            return UIImage(cgImage: thumbnail)
        }
    }

    func studioImageURL(_ name: String) -> URL {
        (privateSession ? privateImageFolder : historyFolder).appendingPathComponent(name)
    }

    func removeTemporaryStudioImages() {
        imageRevision = nil
        activeImageRequest = nil
        currentImageResults.removeAll()
        imageActualRoute = ""
        imagePhase = .ready
        let identifiers = Set(privateImages.keys)
        photoAuthentication?.invalidate()
        photoAuthentication = nil
        temporaryImagesID = UUID()
        privateImages.removeAll()
        imageComparisonSource = nil
        batchImageURLs.removeAll { !$0.isFileURL }
        transientDetails.removeAll()
        rebuildGalleryCache()
        if imageDetailsSheet?.url.isFileURL == false { imageDetailsSheet = nil }
        if imageViewer?.url.isFileURL == false { imageViewer = nil }
        if imageURL?.isFileURL == false { imageURL = nil }
        if pendingImageDeletion?.isFileURL == false { pendingImageDeletion = nil }
        selectedGalleryImages.subtract(identifiers)
        photosSaving.subtract(identifiers)
        selectingGalleryImages = false
        confirmGalleryDelete = false
        pendingPrivatePhoto = nil
        batchTurnID = nil
        negativeImagePrompt = ""
        studioSeed = nil
        tagsDraft = ""
        basePhoto = nil
        attachedEditingPhoto = nil
        setReferenceImage(nil)
    }
    func storePrivateImage(_ data: Data, for file: URL) throws {
        guard !file.isFileURL, !data.isEmpty, data.count <= 48_000_000 else { throw CocoaError(.fileWriteOutOfSpace) }
        while privateImages.values.reduce(data.count, { $0 + $1.count }) > 48_000_000 || privateImages.count >= 16 {
            guard let oldest = privateImages.keys.min(by: { $0.lastPathComponent < $1.lastPathComponent }) else { break }
            deleteImage(oldest)
        }
        privateImages[file] = data
    }

    private func saveImageToPhotos(_ file: URL, reviewed: Data) throws {
        guard sessionUnlocked, !privateSession, file.deletingLastPathComponent() == historyFolder,
              photosSaving.insert(file).inserted else { throw CreativeProject.ReviewError.changed }
        Task {
            defer { photosSaving.remove(file) }
            let saved = await saveStudioPhoto(file, requiresAutoSave: false, reviewed: reviewed)
            status = saved ? "Billedet er gemt i Fotos." : "Kunne ikke gemme. Tjek FadedAI’s adgang til Fotos."
        }
    }

    func privatePhotoButton(_ file: URL) -> some View {
        Button(photosSaving.contains(file) ? "Gemmer…" : "Gem i Fotos", systemImage: "square.and.arrow.down") {
            if canShowStudio, privateImages[file] != nil { pendingPrivatePhoto = StudioMultiShare(files: [file]) }
        }
        .frame(minHeight: 44)
        .disabled(photosSaving.contains(file) || task != nil)
    }

    func exportPrivatePhotos(_ files: [URL]) {
        let selection = Set(files)
        guard canShowStudio, privateSession, photoAuthentication == nil,
              !selection.isEmpty, selection.isDisjoint(with: photosSaving),
              selection.allSatisfy({ privateImages[$0] != nil }) else { return }
        photosSaving.formUnion(selection)
        let sessionID = temporaryImagesID
        let context = LAContext()
        photoAuthentication = context
        Task {
            defer {
                if photoAuthentication === context { photoAuthentication = nil }
                photosSaving.subtract(selection)
            }
            do {
                let accepted = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                                 localizedReason: "Godkend kopier af dine billeder i Fotos")
                guard accepted, isCurrentPrivateSession(sessionID) else { return }
                let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
                let access: PHAuthorizationStatus
                if current == .notDetermined { access = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
                else { access = current }
                guard isCurrentPrivateSession(sessionID) else { return }
                let images = selection.compactMap { privateImages[$0] }
                guard access == .authorized || access == .limited, images.count == selection.count else {
                    status = "Kunne ikke gemme. Tjek FadedAI’s adgang til Fotos."
                    return
                }
                try await PHPhotoLibrary.shared().performChanges {
                    for data in images {
                        PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                    }
                }
                if isCurrentPrivateSession(sessionID) { status = images.count == 1 ? "En kopi er gemt i Fotos." : "Kopier er gemt i Fotos." }
            } catch {
                AppDiagnostics.record(error)
                if isCurrentPrivateSession(sessionID) { status = "Kunne ikke gemme i Fotos." }
            }
        }
    }

    func isCurrentPrivateSession(_ id: UUID) -> Bool {
        privateSession && loaded && sessionUnlocked && !sessionExpired && id == temporaryImagesID
    }

    func saveStudioPhoto(_ file: URL, requiresAutoSave: Bool = true, reviewed: Data? = nil) async -> Bool {
        let existing = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let access: PHAuthorizationStatus
        if existing == .notDetermined {
            access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        } else {
            access = existing
        }
        guard (access == .authorized || access == .limited), !Task.isCancelled,
              sessionUnlocked, !privateSession, !requiresAutoSave || autoSaveStudioPhotos else { return false }
        if let reviewed {
            guard file.deletingLastPathComponent() == historyFolder,
                  (try? LocalFileStore.readBytes(from: file, maximumBytes: 64_000_000)) == reviewed else { return false }
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                if let reviewed { request.addResource(with: .photo, data: reviewed, options: nil) }
                else { request.addResource(with: .photo, fileURL: file, options: nil) }
            }
            return true
        } catch { AppDiagnostics.record(error); return false }
    }
}
