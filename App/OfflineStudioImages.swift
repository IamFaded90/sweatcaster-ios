// OfflineStudioImages.swift
// Viser billedfanen og styrer modeller, prompts og billedkø.

import MediaGenerationKit
import ImageIO
import PhotosUI
import SwiftUI
import UIKit

extension OfflineStudio {
    // Keep the editor reachable when a dock would take up the entire viewport.
    private var scrollsImageComposer: Bool {
        studioHeightClass == .compact || studioTypeSize.isAccessibilitySize
    }

    @ViewBuilder var studioImagesPage: some View {
        if scrollsImageComposer {
            studioImageScroll
        } else if privateSession {
            VStack(spacing: 0) {
                studioImageScroll
                AnyView(studioImageComposer)
            }
        } else {
            studioImageScroll.safeAreaInset(edge: .bottom, spacing: 0) { AnyView(studioImageComposer) }
        }
    }

    private var studioImageScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if showsImageAttempt || (imageURL == nil && (privateSession || palette.theme != .faded)) {
                    imageProjectCard
                }
                if privateSession {
                    studioOperationStatus
                    privateImageControls
                }
                imageThermalWarning
                if let style = agentImageStyle {
                    Toggle("Brug min billedstil · " + style.title, isOn: $useAgentImageStyle).disabled(task != nil)
                }
                if idleAsleep {
                    FadedSecondaryButton("Vis resultat igen", icon: "photo") { resetIdleTimer() }
                } else {
                    if let imageURL, showsImageAttempt, !currentImageResults.contains(imageURL) {
                        Label("Tidligere billede", systemImage: "clock.arrow.circlepath")
                            .font(.subheadline.weight(.medium)).foregroundStyle(palette.secondary)
                    }
                    if palette.theme == .faded, !privateSession, !showsImageAttempt,
                       sessionUnlocked, studioPhase == .active, let source = studioImageRequest.sourceImage,
                       let reference = imageProjectThumbnail(source, limit: 768) {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Dit udgangspunkt", systemImage: "photo.on.rectangle").font(.headline)
                            Image(uiImage: reference).resizable().scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 260)
                                .clipShape(.rect(cornerRadius: 16)).accessibilityLabel("Valgt referencebillede")
                            if studioImageRequest.secondReference != nil { imageReferences(studioImageRequest) }
                            if imageURL != nil {
                                Label("Seneste resultat", systemImage: "clock.arrow.circlepath")
                                    .font(.subheadline).foregroundStyle(palette.secondary)
                            }
                        }
                    }
                    imageResults
                    if let imageURL, !showsImageAttempt {
                        savedImageInfo(imageURL)
                    }
                    if imageURL == nil && task == nil {
                        imageStartingPoints
                    }
                }
                if batchTurnID != nil && !imageOnly {
                    Button("Se billedet i chatten", systemImage: "bubble.left") { studioPage = .chat }
                        .frame(minHeight: 44)
                }
                DisclosureGroup {
                    AnyView(imageInlineOptions).padding(.top, 12)
                } label: {
                    LumiStudioTile(title: "Billedindstillinger", symbol: "slider.horizontal.3",
                                   picture: palette.isDark ? MusePlace.studio.darkArtwork : MusePlace.studio.artwork,
                                   height: 84)
                }
            }.padding(FadedSpacing.edge)
            if scrollsImageComposer { AnyView(studioImageComposer) }
        }
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase in if phase == .interacting { resetIdleTimer() } }
    }

    @ViewBuilder private var imageStartingPoints: some View {
        let showPrivateGallery = privateSession && canShowStudio && !history.isEmpty && !imagePromptFocused
        if showPrivateGallery {
            Button { studioPage = .gallery } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Private billeder", systemImage: "lock.shield").font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(palette.cyan)
                    }
                    HStack(spacing: 8) {
                        ForEach(Array(history.prefix(3)), id: \.self) { file in
                            Color.clear.frame(height: 124).overlay {
                                if let sample = studioThumbnail(file, maxPixelSize: 480) {
                                    Image(uiImage: sample).resizable().scaledToFill()
                                } else {
                                    Image(systemName: "photo").foregroundStyle(palette.secondary)
                                }
                            }.clipShape(.rect(cornerRadius: 16))
                        }
                    }
                }
            }
            .buttonStyle(MusePress()).accessibilityLabel("Åbn dit private galleri")
        }
        if palette.theme == .faded {
            let style = StudioImageDraft(imagePrompt).style
            if baseImage == nil && !showsImageAttempt && !imagePromptFocused && !showPrivateGallery {
                studioStyleExample(style)
            }
            studioStyleChoices
        }
        if !privateSession && sessionUnlocked && studioPhase == .active && !galleryIndex.files.isEmpty {
            Button { studioPage = .gallery } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Dine billeder", systemImage: "photo.stack").font(.headline)
                    HStack(spacing: 8) {
                        ForEach(Array(galleryIndex.files.prefix(3)), id: \.self) { file in
                            Color.clear.frame(height: 106)
                                .overlay {
                                    StudioGalleryThumbnail(file: file, modified: galleryIndex.modified[file], fallback: .secondary)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
            }.buttonStyle(MusePress()).accessibilityLabel("Åbn dit galleri")
        }
        if palette.theme != .faded {
            Text("Stileksempler").font(.headline)
            studioStyleChoices
        }
    }

    // Bundled art is a style sample only. Never put it in the gallery, attach it
    // to the request or use it as a preview of a job running on a device.
    @ViewBuilder private func studioStyleExample(_ style: String?) -> some View {
        let art: MuseTool = style == "Akvarel" ? .watercolor : style == "Tegning" ? .sketch : .photo
        if let picture = palette.theme == .faded ? MuseBoardPhoto.style(art) : art.artwork {
            let animate = !reduceMotion && !calmMotion && studioPhase == .active
            let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
            let label = "Stileksempel · " + (style ?? "Foto")
            Color.clear.aspectRatio(palette.theme == .faded ? 1.18 : 1.24, contentMode: .fit)
                .overlay {
                    picture.resizable().scaledToFill()
                        .id(art.rawValue).transition(.opacity)
                }
                .clipShape(shape)
                .overlay { shape.strokeBorder(FadedBoardTheme.rim) }
                .overlay(alignment: .topLeading) {
                    Text(label).font(.caption.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(10)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label + ". Hus ved en sø i solnedgang.")
                .animation(animate ? .easeInOut(duration: 0.22) : nil, value: art.rawValue)
        }
    }

    private var studioStyleChoices: some View {
        let count = studioTypeSize.isAccessibilitySize ? 1 : 3
        let columns = palette.theme == .faded
            ? Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
            : [GridItem(.adaptive(minimum: studioTypeSize.isAccessibilitySize ? 152 : 88), spacing: 9)]
        return LazyVGrid(columns: columns, spacing: 9) {
            styleTile("Foto", .photo)
            styleTile("Akvarel", .watercolor)
            styleTile("Tegning", .sketch)
        }
    }

    private func styleTile(_ title: String, _ tool: MuseTool) -> some View {
        let draft = StudioImageDraft(imagePrompt)
        let selected = draft.style == title
        let updated = draft.toggling(title)
        return Button {
            imagePrompt = updated
            if palette.theme != .faded { imagePromptFocused = true }
        } label: {
            VStack(spacing: 5) {
                if palette.theme == .faded, let picture = MuseBoardPhoto.style(tool) {
                    let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                    Color.clear.aspectRatio(studioTypeSize.isAccessibilitySize ? 2.5 : 1, contentMode: .fit)
                        .overlay { picture.resizable().scaledToFill() }
                        .clipShape(shape)
                        .overlay {
                            shape.strokeBorder(selected ? palette.cyan : palette.border, lineWidth: selected ? 3 : 1)
                        }
                        .overlay(alignment: .topTrailing) {
                            if selected {
                                Image(systemName: "checkmark.circle.fill").font(.title3)
                                    .foregroundStyle(palette.onIris, palette.cyan)
                                    .padding(6).accessibilityHidden(true)
                            }
                        }
                        .shadow(color: palette.cyan.opacity(selected ? 0.26 : 0), radius: 7)
                        .animation(reduceMotion || calmMotion || studioPhase != .active ? nil : .easeOut(duration: 0.15),
                                   value: selected)
                } else if let picture = tool.artwork {
                    MuseThumbnail(image: picture, height: 88)
                        .overlay(alignment: .topTrailing) {
                            if selected {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.onIris, palette.iris)
                                    .padding(5).accessibilityHidden(true)
                            }
                        }
                }
                Text(title).font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? palette.iris : palette.text)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(MusePress()).disabled(updated.count > 2000)
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(selected ? "Fjern stilen" : "Brug denne stil til dit motiv")
    }

    private var showsImageAttempt: Bool {
        generatingImages || imagePhase == .failed || imagePhase == .stopped
    }

    @ViewBuilder private func savedImageInfo(_ file: URL) -> some View {
        let details = imageDetails(file)
        if details.model != nil || details.prompt != nil {
            DisclosureGroup("Billedoplysninger") {
                VStack(alignment: .leading, spacing: 6) {
                    if let model = details.model {
                        Text(StudioImageModel(rawValue: model)?.title ?? model).font(.subheadline.weight(.semibold))
                    }
                    if let prompt = details.prompt { Text(prompt).font(.subheadline) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.id(file)
        }
    }

    private var imageProjectCard: some View {
        let showsAttempt = showsImageAttempt
        let request = showsAttempt ? activeImageRequest ?? studioImageRequest : studioImageRequest
        let usesPC = showsAttempt && !imageActualRoute.isEmpty ? imageActualRoute == "PC" : request.route == .pc
        let modelTitle = if request.route == .nvidia { NvidiaCloud.imageTitle }
            else if usesPC { request.isPrivate ? request.pcModel.title : StudioImageModel.stableDiffusion.title }
            else { StudioImageModel(rawValue: request.model)?.title ?? request.model }
        let title = (showsAttempt && !imageActualRoute.isEmpty ? imageActualRoute : request.route.title) + " · " + modelTitle
        return FadedCard(size: .compact) {
            VStack(alignment: .leading, spacing: 10) {
                if showsAttempt {
                    imagePhaseHeading
                    Text(title).font(.caption).foregroundStyle(palette.secondary)
                    if !request.prompt.isEmpty { Text(request.prompt).font(.subheadline).lineLimit(3) }
                } else {
                    Label(title, systemImage: "photo").font(.subheadline.weight(.medium))
                }
                imageReferences(request)
                if generatingImages {
                    if !status.isEmpty && status != imagePhase.title { Text(status).font(.subheadline).foregroundStyle(palette.secondary) }
                    if !pendingImages.isEmpty { Text("Yderligere \(pendingImages.count) i kø").font(.caption) }
                } else if imagePhase == .failed || imagePhase == .stopped {
                    if let activeImageRequest {
                        FadedSecondaryButton("Prøv igen med samme valg", icon: "arrow.clockwise") { generateImage(activeImageRequest) }
                            .disabled(task != nil || imageBlocker(for: activeImageRequest) != nil)
                    }
                }
            }
        }
    }

    private var imagePhaseHeading: some View {
        HStack(spacing: 10) {
            if generatingImages && !reduceMotion && !calmMotion && studioPhase == .active && imagePhase != .stopped {
                ProgressView().tint(palette.iris).accessibilityHidden(true)
            } else {
                Image(systemName: imagePhase == .failed ? "exclamationmark.triangle" :
                        imagePhase == .stopped ? "stop.circle" : "circle.dotted").accessibilityHidden(true)
            }
            Text(imagePhase.title).font(.headline).accessibilityAddTraits(.updatesFrequently)
        }
    }

    @ViewBuilder private func imageReferences(_ request: StudioImageRequest) -> some View {
        if request.sourceImage != nil || request.secondReference != nil {
            HStack(spacing: 12) {
                ForEach(Array([request.sourceImage, request.secondReference].enumerated()), id: \.offset) { index, data in
                    if let data, let image = imageProjectThumbnail(data) {
                        VStack(spacing: 4) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(.rect(cornerRadius: 12))
                            Text("Foto \(index + 1)").font(.caption)
                        }.accessibilityLabel("Referencebillede \(index + 1)")
                    }
                }
            }
        }
    }

    private func imageProjectThumbnail(_ data: Data, limit: Int = 168) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: limit
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private var studioImageComposer: some View {
        let request = studioImageRequest
        let blocker = imageBlocker(for: request)
        let draft = StudioImageDraft(imagePrompt)
        return VStack(alignment: .leading, spacing: 8) {
            if !privateSession {
                if palette.theme == .faded {
                    studioRouteMenu(request)
                } else if studioTypeSize >= .xxLarge {
                    imageRoutePicker.pickerStyle(.menu).frame(minHeight: 44)
                } else {
                    imageRoutePicker.pickerStyle(.segmented)
                }
                if palette.theme != .faded || request.route != .phone {
                    FadedDetailText(imageRouteDetail(for: request))
                }
            }
            if imagePromptFocused && !privateSession && draft.hasSubject && studioHeightClass != .compact {
                imagePromptSuggestions
            }
            HStack(alignment: .bottom, spacing: 8) {
                if palette.theme == .faded, !studioTypeSize.isAccessibilitySize {
                    Image(systemName: "pencil").foregroundStyle(palette.cyan)
                        .frame(height: 44).padding(.leading, 10).accessibilityHidden(true)
                }
                TextField(privateSession && baseImage != nil ? "Hvad vil du ændre?" : "Beskriv dit billede…", text: $imagePrompt, axis: .vertical)
                    .lineLimit(1...(privateSession && imagePromptFocused ? 3 : 5))
                    .frame(minHeight: 44).focused($imagePromptFocused)
                    .dropDestination(for: StudioEditingPhoto.self) { items, _ in
                        guard request.isPrivate || request.route != .pc, let first = items.first else { return false }
                        return acceptStudioImageDrop(first.preview, editingPhoto: request.isPrivate ? first : nil)
                    }
                studioEditorButton(forImage: true)
                if imagePromptFocused {
                    Button { imagePromptFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44)
                    }.accessibilityLabel("Skjul tastatur")
                }
            }
            .padding(.horizontal, palette.theme == .faded ? 5 : 0)
            .background {
                if palette.theme == .faded {
                    RoundedRectangle(cornerRadius: 13).fill(FadedBoardTheme.reflection)
                        .overlay {
                            RoundedRectangle(cornerRadius: 13)
                                .strokeBorder(imagePromptFocused ? palette.cyan : palette.border)
                        }
                        .allowsHitTesting(false)
                }
            }
            if draft.style != nil && !draft.hasSubject {
                FadedDetailText("Skriv, hvad der skal være på billedet.")
            }
            imageGenerationButton(request, blocked: blocker != nil || !draft.hasSubject)
            if !privateSession, let blocker { FadedDetailText(blocker).accessibilityAddTraits(.updatesFrequently) }
            if generatingImages {
                FadedSecondaryButton(pendingImages.isEmpty ? "Stop billedet" : "Stop hele billedkøen", icon: "stop.fill") {
                    stopStudioImageQueue()
                }.disabled(task?.isCancelled == true)
            }
        }
        .padding(12).background(palette.card, in: RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(privateSession ? palette.purple : palette.border).allowsHitTesting(false) }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    // This is the selected route for the next request, not a PC heartbeat.
    // During generation the project card above shows the actual route.
    private func studioRouteMenu(_ request: StudioImageRequest) -> some View {
        let icon: String
        let title: String
        switch request.route {
        case .pc:
            icon = "desktopcomputer"
            title = StudioImageModel.stableDiffusion.title + " · PC"
        case .nvidia:
            icon = "cloud"
            title = NvidiaCloud.imageTitle + " · NVIDIA"
        case .automatic, .phone:
            let installed = isImageModelReady(request.model)
            icon = installed ? "iphone" : "arrow.down.circle"
            let model = StudioImageModel(rawValue: request.model)?.title ?? request.model
            if installed {
                title = model + (request.route == .automatic ? " · Auto" : " · iPhone")
            } else if request.route == .automatic && request.allowPCFallback && request.supportsPC && api != nil {
                title = "Auto · PC som reserve"
            } else {
                title = model + " · Ikke klar på iPhone"
            }
        }
        return Menu {
            imageRoutePicker.pickerStyle(.inline)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(palette.cyan)
                Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(palette.cyan)
            }
            .foregroundStyle(palette.text).padding(.horizontal, 12).frame(minHeight: 44)
            .background(FadedBoardTheme.reflection, in: RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityLabel("Lav billedet på")
        .accessibilityValue(title)
    }

    private var imageRoutePicker: some View {
        Picker("Lav billedet på", selection: $studioImageRoute) {
            ForEach(StudioImageRoute.allCases) { route in Text(route.title).tag(route) }
        }
    }

    func imageBlocker(for request: StudioImageRequest) -> String? {
        if request.route == .nvidia {
            guard !request.isPrivate else { return "Brug en iPhone- eller PC-model i Privat chat." }
            guard studioNvidiaAccount.enabled else { return "Forbind NVIDIA under Cloud → Forbindelser." }
            guard request.sourceImage == nil, request.secondReference == nil, request.referenceMask == nil else {
                return "NVIDIAs prøve-endpoint bruger kun tekst her. Fjern referencebilledet, eller vælg Telefon."
            }
            return nil
        }
        if let reason = request.referencePairBlocker { return reason }
        if request.route == .phone, request.referenceMask != nil {
            guard let photo = request.maskPhoto, let original = photo.original, let size = photo.geometry,
                  photo.preview == request.sourceImage else {
                return "Vælg et enkelt foto igen under Billeder. Markering kræver højst 16 megapixel og 8.192 px på hver led."
            }
            if let model = StudioImageModel(rawValue: request.model) {
                let canvas = StudioReferenceMode.dimensions(width: size.width, height: size.height, edge: model.renderSize)
                if size.frame(inWidth: canvas.width, height: canvas.height) == nil {
                    return "Fotoet er for smalt til en præcis markering. Vælg et mindre aflangt foto."
                }
            }
            let running = generatingImages ? activeImageRequest?.maskPhoto?.original?.count ?? 0 : 0
            let held = pendingImages.reduce(running) {
                $0 + ($1.maskPhoto?.original?.count ?? 0)
            }
            if held + original.count > StudioMaskGeometry.maximumEncodedBytes {
                return "Vent til en redigering er færdig, før du lægger flere originaler i kø."
            }
        }
        let modelReady = isImageModelReady(request.model)
        if request.isPrivate && request.route == .pc {
            if privateImagePC == nil { return "Forbind PC’en, eller vælg en iPhone-model." }
            if let blocker = pcImageCatalog.blocker(for: request.pcModel) { return blocker }
            if request.prompt.count > 1_000 { return "Forkort billedbeskrivelsen til højst 1.000 tegn." }
        } else if request.isPrivate {
            if !modelReady { return "Hent en billedmodel i modelmenuen, og vælg den, når den er klar." }
        } else if request.route == .pc {
            if api == nil { return "Forbind til PC’en, eller vælg Telefon." }
            if request.prompt.count > 1_000 { return "PC’en tager højst 1.000 tegn. Forkort teksten, eller vælg Telefon." }
            if !request.supportsPC { return "Vælg Telefon for de valgte billedindstillinger." }
        } else if !modelReady && (request.route == .phone || api == nil || !request.allowPCFallback || !request.supportsPC) {
            return "Åbn Billedindstillinger og hent en telefonmodel, eller vælg PC."
        }
        return nil
    }

    private func imageRouteDetail(for request: StudioImageRequest) -> String {
        switch request.route {
        case .nvidia:
            NvidiaCloud.imageTitle + " · " + NvidiaCloud.imageDetail
        case .pc:
            "Kun din billedbeskrivelse sendes til PC’en."
        case .phone:
            if let model = StudioImageModel(rawValue: request.model), isImageModelReady(model.id) {
                "Telefonen bruger \(model.title)."
            } else {
                "Telefonen bruger en hentet billedmodel."
            }
        case .automatic:
            request.allowPCFallback && api != nil
                ? "iPhone først. PC’en kan overtage en tekstbeskrivelse."
                : "Bruger din iPhone. Du kan selv vælge PC."
        }
    }

    var imageReady: Bool {
        isImageModelReady(imageModel)
    }

    func isImageModelReady(_ id: String) -> Bool {
        guard let model = StudioImageModel(rawValue: id) else { return false }
        let downloads = StudioImageDownloads.shared
        return downloads.activeModel != model && downloads.isInstalled(model)
    }

    private var installedLoRA: String? {
        let selected = privateSession ? sessionPreferences.lora : loraName
        guard selected.hasPrefix("fadedai-"), selected.hasSuffix("_lora_f16.ckpt"),
              !selected.contains("/"), !selected.contains("\\"),
              MediaGenerationEnvironment.default.externalUrls.contains(where: { root in
                  let file = root.appendingPathComponent(selected)
                  guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
                  return values.isRegularFile == true && values.isSymbolicLink != true
              }) else { return nil }
        return selected
    }

    var imageFavorites: [String] {
        (try? JSONDecoder().decode([String].self, from: imageFavoritesData)) ?? []
    }

    private var importedLoRAs: [String] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        return Array(Set(MediaGenerationEnvironment.default.externalUrls.flatMap { root in
            let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
            return files.compactMap { file -> String? in
                let name = file.lastPathComponent
                guard name.hasPrefix("fadedai-"), name.hasSuffix("_lora_f16.ckpt"),
                      let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                      values.isSymbolicLink != true else { return nil }
                return name
            }
        })).sorted()
    }

    @ViewBuilder private var imageDeviceSettings: some View {
        let routes: [StudioImageRoute] = privateSession ? [.phone, .pc] : StudioImageRoute.allCases
        let selected = privateSession ? sessionPreferences.imageRoute : studioImageRoute
        Text("Lav billedet på").font(.headline)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: studioTypeSize.isAccessibilitySize ? 210 : 120), spacing: 10)], spacing: 10) {
            ForEach(routes) { route in
                let offline = route == .pc && (privateSession ? privateImagePC : api) == nil
                Button {
                    if privateSession { sessionPreferences.imageRoute = route }
                    else { studioImageRoute = route }
                } label: {
                    imageDeviceTile(route, selected: selected == route, offline: offline)
                }.buttonStyle(MusePress())
                .disabled(task != nil || (privateSession && offline))
            }
        }
    }

    private func imageDeviceTile(_ route: StudioImageRoute, selected: Bool, offline: Bool) -> some View {
        let picture: Image?
        let symbol: String
        switch route {
        case .automatic: picture = MuseTool.lofi.artwork; symbol = "sparkles"
        case .phone: picture = MuseTool.photo.artwork; symbol = "iphone"
        case .pc: picture = palette.isDark ? MusePlace.pc.darkArtwork : MusePlace.pc.artwork; symbol = "desktopcomputer"
        case .nvidia: picture = palette.isDark ? MusePlace.network.darkArtwork : MusePlace.network.artwork; symbol = "cloud"
        }
        return LumiStudioTile(title: route == .phone ? "iPhone" : route.title, symbol: symbol,
                              picture: picture, subtitle: offline ? "Ikke forbundet" : nil,
                              height: 94, selected: selected)
    }

    @ViewBuilder var privateImageSettings: some View {
        imageDeviceSettings
        if !privateSession && studioImageRoute == .nvidia {
            VStack(alignment: .leading, spacing: 6) {
                Label(NvidiaCloud.imageTitle, systemImage: "cloud")
                FadedDetailText(NvidiaCloud.imageDetail)
            }
        } else if privateSession && sessionPreferences.imageRoute == .pc {
            if showStudioSettings {
                privatePCModelPicker.disabled(task != nil)
                if let blocker = pcImageCatalog.blocker(for: sessionPreferences.pcImageModel) { FadedDetailText(blocker) }
            } else {
                Label(sessionPreferences.pcImageModel.title + " på din PC", systemImage: "desktopcomputer")
            }
        } else if !privateSession && studioImageRoute == .pc {
            Label(StudioImageModel.stableDiffusion.title + " · PC", systemImage: "desktopcomputer")
            FadedDetailText(imageRouteDetail(for: studioImageRequest))
        } else {
            phoneImageSettings
        }
    }

    private var phoneImageSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Billedmodel på iPhone").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: studioTypeSize.isAccessibilitySize ? 220 : 128), spacing: 10)]) {
                ForEach(StudioImageModel.allCases) { model in
                    Button {
                        if privateSession { sessionPreferences.imageModel = model.id }
                        else { savedImageModel = model.id }
                    } label: {
                        LumiStudioTile(title: model.title, symbol: "cpu",
                                       picture: model == .stableDiffusion ? MuseTool.watercolor.artwork : MuseTool.camera.artwork,
                                       subtitle: isImageModelReady(model.id) ? "Hentet" : "Ikke hentet",
                                       height: 116, selected: model.id == imageModel)
                    }.buttonStyle(MusePress())
                }
            }.disabled(task != nil)
            if studioImageRequest.model != imageModel, let actual = StudioImageModel(rawValue: studioImageRequest.model) {
                FadedDetailText("Indtil modellen er hentet, bruger iPhone " + actual.title + ".")
            }
            if let model = StudioImageModel(rawValue: imageModel) {
                StudioImageModelDeleteButton(model: model, canChange: task == nil)
            }
            if privateSession {
                Button("Hent billedmodeller", systemImage: "arrow.down.circle") {
                    imagePromptFocused = false
                    showImageDownloads = true
                }.frame(minHeight: 44).disabled(task != nil)
                let names = importedLoRAs
                if !names.isEmpty {
                    DisclosureGroup("Installeret LoRA") {
                        loraRows(names, selection: $sessionPreferences.lora)
                    }.disabled(task != nil)
                }
                Text("Private billeder kan gemmes i Fotos med din godkendelse.")
                    .font(.caption).foregroundStyle(palette.secondary)
            } else {
                regularImageModelActions
            }
            if let model = StudioImageModel(rawValue: imageModel), imageReady {
                StudioImageTestButton(model: model).disabled(task != nil)
            }
        }
    }

    @ViewBuilder private var regularImageModelActions: some View {
        let downloads = StudioImageDownloads.shared
        if downloads.activeModel?.id == imageModel {
            StudioImageDownloadProgress()
        } else if imageReady {
            Label("Billedmodellen er gemt på telefonen", systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Button("Hent billedmodel") { downloadImageModel() }.frame(minHeight: 44)
                .disabled(task != nil || downloads.activeModel != nil)
            FadedDetailText("Download fortsætter i baggrunden.")
        }
        if let notice = downloads.notice { FadedDetailText(notice).accessibilityAddTraits(.updatesFrequently) }
        Button("Importér LoRA fra Filer") { importLoRA = true }.frame(minHeight: 44).disabled(task != nil)
        let names = importedLoRAs
        if !names.isEmpty {
            DisclosureGroup("LoRA-forhåndsvisninger") {
                loraRows(names, selection: $loraName, enabled: $useLoRA)
                if installedLoRA != nil {
                    PhotosPicker("Vælg forhåndsvisning til valgt LoRA", selection: $loraPreviewSelection, matching: .images)
                        .frame(minHeight: 44)
                        .task(id: loraPreviewSelection) { await saveLoRAPreview() }
                }
            }.disabled(task != nil)
        }
        Toggle("Beskyt batteriet under billedgenerering", isOn: $imageBatteryProtection).disabled(task != nil)
    }

    private func loraRows(_ names: [String], selection: Binding<String>, enabled: Binding<Bool>? = nil) -> some View {
        let labels = loraLabels
        return ForEach(names, id: \.self) { name in
            let previewURL = loraPreviews.appendingPathComponent(name + ".jpg")
            HStack {
                if let image = studioThumbnail(previewURL, maxPixelSize: 160) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 52, height: 52).clipped()
                        .accessibilityLabel("LoRA-forhåndsvisning")
                } else {
                    Image(systemName: "photo").frame(width: 52, height: 52).foregroundStyle(.secondary)
                        .accessibilityLabel("Ingen forhåndsvisning")
                }
                Toggle(labels[name] ?? name, isOn: Binding(get: {
                    (enabled?.wrappedValue ?? true) && selection.wrappedValue == name
                }, set: { selected in
                    if selected {
                        selection.wrappedValue = name
                        enabled?.wrappedValue = true
                    } else if selection.wrappedValue == name {
                        if let enabled { enabled.wrappedValue = false }
                        else { selection.wrappedValue = "" }
                    }
                })).frame(minHeight: 44)
                if !privateSession {
                    Button("Slet LoRA", systemImage: "trash", role: .destructive) { pendingLoRADeletion = name }
                        .buttonStyle(.borderless).frame(minHeight: 44)
                }
            }.id("\(name)-\(loraPreviewRefresh)")
        }
    }

    private func saveLoRAPreview() async {
        guard !privateSession, let item = loraPreviewSelection, let name = installedLoRA else { return }
        do {
            guard let photo = try await item.loadTransferable(type: StudioPhotoInput.self) else { return }
            try Task.checkCancellation()
            guard loraPreviewSelection == item, installedLoRA == name else { return }
            try FileManager.default.createDirectory(at: loraPreviews, withIntermediateDirectories: true)
            try LocalFileStore.writeBytes(photo.data, to: loraPreviews.appendingPathComponent(name + ".jpg"), within: loraPreviews)
            loraPreviewRefresh += 1
        } catch is CancellationError {} catch { AppDiagnostics.record(error); status = "Forhåndsvisningen kunne ikke gemmes." }
    }

    private var imageInlineOptions: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.section) {
            AnyView(VStack(alignment: .leading, spacing: 12) { privateImageSettings })
            if api != nil && !privateSession && studioImageRoute == .automatic { Toggle("Tillad PC som reserve", isOn: $allowPCFallback) }
            let supportsSeed = privateSession || (studioImageRoute != .pc && studioImageRoute != .nvidia)
            if supportsSeed && !(privateSession && sessionPreferences.imageRoute == .pc && sessionPreferences.pcImageModel.isFlux) {
                FadedFieldLabel("Undgå i billedet")
                TextField("Hvad skal udelades?", text: $negativeImagePrompt, axis: .vertical)
                    .textFieldStyle(.fadedTask).lineLimit(1...3).frame(minHeight: 44)
                    .accessibilityHint("Motiver og detaljer, der skal undgås")
            }
            HStack(spacing: 10) {
                if supportsSeed {
                    Button {
                        studioSeed = studioSeed == nil ? UInt32.random(in: 1...(UInt32.max - 4)) : nil
                    } label: {
                        Label(studioSeed == nil ? "Lås variation" : "Lås op", systemImage: studioSeed == nil ? "lock.open" : "lock.fill")
                            .frame(minWidth: 44, minHeight: 44)
                    }.accessibilityHint("Genbrug samme tilfældige udgangspunkt til næste billede.")
                }
                if !privateSession {
                    Button { saveImageFavorite() } label: {
                        Image(systemName: "star").frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel("Gem billedprompt som favorit")
                        .disabled(imagePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || imagePrompt.count > 2_000)
                    if !imageFavorites.isEmpty {
                        Menu {
                            ForEach(imageFavorites, id: \.self) { favorite in
                                Button(String(favorite.prefix(80))) { imagePrompt = favorite }
                            }
                        } label: {
                            Image(systemName: "star.square.on.square").frame(minWidth: 44, minHeight: 44)
                        }.accessibilityLabel("Brug gemt billedprompt")
                    }
                }
                Spacer(minLength: 0)
            }.disabled(task != nil && !generatingImages)
            if !privateSession && studioImageRoute != .pc { imageReferencePicker }
            if supportsSeed && studioSeed != nil {
                HStack(spacing: 10) {
                    if let studioSeed { Text("Seed: \(String(studioSeed)) låst") }
                    Spacer(minLength: 0)
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func imageGenerationButton(_ request: StudioImageRequest, blocked: Bool) -> some View {
        let action = switch request.route {
        case .pc: "Lav billede på PC"
        case .nvidia: "Lav billede med NVIDIA"
        default: "Lav billede"
        }
        let label = generatingImages ? "Læg i kø" : action
        let waitingForBase = (request.isPrivate || request.route != .pc) && (loadingBaseImage || loadingSecondBase)
        let layout = studioTypeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            FadedPrimaryButton(label, icon: "photo.badge.plus") { generateImage(request) }
            if request.route != .nvidia {
                Button("4 forslag", systemImage: "square.grid.2x2") {
                    var batch = request
                    batch.count = 4
                    generateImage(batch)
                }.frame(minHeight: 44).accessibilityLabel(generatingImages ? "Læg fire billedforslag i kø" : "Lav fire billedforslag")
            }
        }
        .disabled(blocked || !canEnqueueImage || waitingForBase || pendingImages.count >= 5
            || request.prompt.isEmpty || request.prompt.count > 2_000 || request.negative.count > 1_000)
    }

    private var canEnqueueImage: Bool {
        if generatingImages { return task?.isCancelled == false }
        return task == nil
    }

    func acceptStudioImageDrop(_ preview: Data, editingPhoto: StudioEditingPhoto?) -> Bool {
        guard sessionUnlocked, task == nil || generatingImages, !preview.isEmpty else { return false }
        basePhoto = nil
        setReferenceImage(preview, editingPhoto: editingPhoto)
        status = "Bruger dit billede som base…"
        return true
    }

    @ViewBuilder private var imageThermalWarning: some View {
        if imageCooling || isImageThermallyConstrained {
            Label(imageCooling
                  ? "Telefonen er varm. Generering er sat på pause i 30 sekunder."
                  : "Telefonen er varm.", systemImage: "thermometer.sun.fill")
                .foregroundStyle(palette.coralText).font(.callout)
        }
        if let upscaleProgress {
            ProgressView(value: upscaleProgress) {
                Text("Opgraderer… \(upscaleProgress.formatted(.percent))")
            }
        }
    }

    @ViewBuilder private var imageResults: some View {
        if batchImageURLs.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Vælg dit bedste forslag").font(.headline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(batchImageURLs, id: \.self) { file in
                        Button { selectBatchImage(file) } label: {
                            if let thumbnail = studioThumbnail(file, maxPixelSize: 384) {
                                Image(uiImage: thumbnail).resizable().scaledToFit()
                                    .frame(maxWidth: .infinity)
                                    .overlay(alignment: .topTrailing) {
                                        if imageURL == file {
                                            Image(systemName: "checkmark.circle.fill").padding(6)
                                                .foregroundStyle(palette.onIris, palette.iris)
                                        }
                                    }
                            }
                        }.buttonStyle(.plain).accessibilityLabel("Vælg forslag \((batchImageURLs.firstIndex(of: file) ?? 0) + 1)")
                            .accessibilityAddTraits(imageURL == file ? .isSelected : [])
                    }
                }
            }
        }
        if let imageURL, let thumbnail = studioThumbnail(imageURL, maxPixelSize: 1024) {
            if !generatingImages, let comparison = imageComparisonSource, comparison.results.contains(imageURL),
               let base = imageProjectThumbnail(comparison.bytes, limit: 1024) {
                if palette.theme == .faded {
                    Label("Før og efter", systemImage: "rectangle.split.2x1")
                        .font(.headline).foregroundStyle(palette.cyan).accessibilityAddTraits(.isHeader)
                }
                StudioImageComparisonCanvas(base: base, result: thumbnail, mask: comparison.mask).id(imageURL)
                Button("Åbn resultat", systemImage: "arrow.up.left.and.arrow.down.right") {
                    imageViewer = StudioImageSheet(url: imageURL)
                }.frame(minHeight: 44)
            } else {
                Button { imageViewer = StudioImageSheet(url: imageURL) } label: {
                    Image(uiImage: thumbnail).resizable().scaledToFit()
                        .clipShape(.rect(cornerRadius: 20)).accessibilityLabel("Valgt billede")
                }.buttonStyle(.plain)
            }
            if privateSession, privateImagePC != nil {
                FadedSecondaryButton("Lav video af billedet", icon: "film") { openPrivateVideo(from: imageURL) }
                    .disabled(task != nil)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { resultImageActions(imageURL) }
                VStack(alignment: .leading, spacing: 4) { resultImageActions(imageURL) }
            }.frame(minHeight: 44)
        }
    }

    @ViewBuilder private func resultImageActions(_ file: URL) -> some View {
        if privateSession && privateImages[file] != nil {
            privatePhotoButton(file)
        } else if file.deletingLastPathComponent() == historyFolder && !privateSession {
            publicImageActions(file)
            Button("Kopiér billede", systemImage: "doc.on.doc") { copyStudioImage(file) }.frame(minHeight: 44)
        }
        imageTurnActions(file)
        Button("Slet billede", systemImage: "trash", role: .destructive) { pendingImageDeletion = file }
            .frame(minHeight: 44).disabled(task != nil)
    }
    func imageTurnActions(_ file: URL) -> some View {
        imageActionMenu(file)
    }
    private func saveImageFavorite() {
        let value = imagePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !privateSession, !value.isEmpty, value.count <= 2_000 else { return }
        let values = [value] + imageFavorites.filter { $0 != value }
        if let data = try? JSONEncoder().encode(Array(values.prefix(20))) {
            imageFavoritesData = data
            status = "Prompt gemt i favoritter."
        }
    }
    func selectBatchImage(_ file: URL) {
        imageURL = file
        if let batchTurnID, let index = turns.firstIndex(where: { $0.id == batchTurnID }) {
            turns[index].imageName = file.lastPathComponent
            savePrivateConversation()
        }
    }
    var studioImageRequest: StudioImageRequest {
        studioImageRequest(prompt: agentImagePrompt, reference: baseImage, second: secondBaseImage)
    }

    func generateImageFromChat(_ chatImage: LumiChatImageRequest, first: Data? = nil, second: Data? = nil) {
        let description = chatImage.prompt
        guard !description.isEmpty else {
            status = "Hvad skal der være på billedet? Skriv fx »Lav et billede af en solnedgang ved havet«."
            return
        }
        let text = useAgentImageStyle ? agentImageStyle?.applying(to: description) ?? description : description
        let reference = first ?? (chatImage.isSelfPortrait ? LumiChatImageRequest.referencePortrait() : nil)
        if chatImage.isSelfPortrait && reference == nil {
            status = "Lumis portræt kunne ikke åbnes. Prøv at lukke og åbne chatten igen."
            return
        }
        let pcPair = second != nil && sessionPreferences.imageRoute == .pc
            ? pcImageCatalog.pairModel(preferred: sessionPreferences.pcImageModel) : nil
        // Only the chat action that actually supplied the selected original
        // owns the edit. Switching to Billeder must leave that draft intact.
        let revision = imageRevision.flatMap { first == $0.bytes && second == nil ? $0 : nil }
        var request = studioImageRequest(prompt: text, reference: reference, second: second,
                                         pairModel: pcPair, useReferenceMask: false, isChatRevision: revision != nil)
        request.chatDraft = prompt
        request.imageParentName = revision?.name
        guard request.prompt.count <= 2_000 else {
            status = "Forkort billedbeskrivelsen til højst 2.000 tegn."
            return
        }
        generateImage(request)
    }

    private func studioImageRequest(prompt: String, reference: Data?, second: Data? = nil,
                                    pairModel: StudioPCImageModel? = nil, useReferenceMask: Bool = true,
                                    isChatRevision: Bool = false) -> StudioImageRequest {
        let route = privateSession ? sessionPreferences.imageRoute : studioImageRoute
        let pcModel = pairModel ?? sessionPreferences.pcImageModel
        let usesPhoneOptions = route != .pc && route != .nvidia
        let model = route == .nvidia ? NvidiaCloud.imageModel : isChatRevision ? StudioImageModel.fluxKlein.id : usesPhoneOptions && !imageReady
            ? StudioImageModel.allCases.first(where: { isImageModelReady($0.id) })?.id ?? imageModel
            : imageModel
        let usesNegative = (usesPhoneOptions || privateSession) && !(privateSession && route == .pc && pcModel.isFlux)
        let negative = usesNegative ? negativeImagePrompt.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let lora = usesPhoneOptions && (privateSession || useLoRA) ? installedLoRA ?? "" : ""
        let mask = privateSession && reference != nil && useReferenceMask ? referenceMask : nil
        return StudioImageRequest(
            model: model, route: route, pcModel: pcModel, prompt: prompt,
            negative: negative, lora: lora, count: 1,
            seed: usesPhoneOptions || privateSession ? studioSeed : nil, sourceImage: usesPhoneOptions || privateSession || route == .nvidia ? reference : nil,
            secondReference: second,
            referenceMode: isChatRevision ? .edit : privateSession && reference != nil ? sessionPreferences.referenceMode : nil,
            referenceMask: mask, maskPhoto: route == .phone && mask != nil ? baseEditingPhoto : nil,
            isPrivate: privateSession, autoSave: autoSaveStudioPhotos && !privateSession,
            botID: selectedPrivateBot?.id, allowPCFallback: !privateSession && allowPCFallback
        )
    }
    private func generateImage(_ request: StudioImageRequest) {
        guard studioEnabled, canShowStudio, canEnqueueImage, pendingImages.count < 5,
              !request.prompt.isEmpty, request.prompt.count <= 2_000, request.negative.count <= 1_000,
              (request.route == .pc && !request.isPrivate) || (!loadingBaseImage && !loadingSecondBase) else { return }
        if let blocker = imageBlocker(for: request) {
            status = blocker
            return
        }
        imagePromptFocused = false
        pendingImages.append(request)
        guard !generatingImages else { return }
        currentImageResults.removeAll()
        activeImageRequest = request
        imageActualRoute = ""
        imagePhase = .queued
        generatingImages = true
        run("Starter billedopgaven…") {
            defer {
                imageCooling = false
                generatingImages = false
                pendingImages.removeAll()
            }
            while !pendingImages.isEmpty {
                try Task.checkCancellation()
                let next = pendingImages.removeFirst()
                // The lock screen only learns that public work exists, never the request.
                let ticket = !privateSession && !next.isPrivate && next.botID != VillageBot.lumiID
                    ? PublicImageWork.shared.begin() : nil
                defer { if let ticket { PublicImageWork.shared.end(ticket) } }
                activeImageRequest = next
                currentImageResults.removeAll()
                imagePhase = .preparing
                imageActualRoute = ""
                let previousResults = batchImageURLs
                do {
                    try await generateQueuedImages(next)
                    activeImageRequest = nil
                    continue
                }
                catch StudioImageInterruption.battery {
                    AppDiagnostics.record(StudioImageInterruption.battery)
                    status = "Batteriet er lavt. Sæt telefonen til opladning for at fortsætte."
                    imagePhase = .stopped
                    return
                } catch is CancellationError { imagePhase = .stopped; throw CancellationError() }
                catch LocalComputeError.lowMemory {
                    imagePhase = .failed
                    AppDiagnostics.record(LocalComputeError.lowMemory)
                    status = next.model == StudioImageModel.fluxKlein.id
                        ? "Telefonen har for lidt ledig hukommelse. Prøv Stable Diffusion 1.5 under Billedindstillinger."
                        : "Telefonen har for lidt ledig hukommelse. Luk andre tunge opgaver, og prøv igen."
                }
                catch {
                    imagePhase = .failed
                    AppDiagnostics.record(error)
                    status = next.route == .nvidia
                        ? (error as? ComposioCloudError)?.errorDescription ?? "Billedet kunne ikke hentes fra NVIDIA. Tjek internet og NVIDIA-forbindelsen."
                        : studioImageErrorMessage(error, model: next.model)
                }
                if next.count > 1 && !batchImageURLs.isEmpty && batchImageURLs != previousResults {
                    status += " Du kan vælge mellem de \(batchImageURLs.count) færdige forslag."
                }
            }
        }
    }
    func loadLoRA(_ source: URL) {
        guard !privateSession, source.pathExtension.lowercased() == "safetensors",
              let directory = MediaGenerationEnvironment.default.externalUrls.first else {
            status = "Vælg en LoRA-fil i .safetensors-format."
            return
        }
        let name = "fadedai-\(UUID().uuidString)_lora_f16.ckpt"
        let destination = directory.appendingPathComponent(name)
        run("Importerer LoRA…") {
            var finished = false
            defer { if !finished { try? FileManager.default.removeItem(at: destination) } }
            try await Task.detached(priority: .userInitiated) {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                let size = try LocalFileStore.checkedFileSize(source, maximumBytes: 8_000_000_000)
                guard size > 0 else { throw LocalFileStore.Failure.invalidFile }
                let target = try LocalFileStore.safeWriteURL(destination, within: directory)
                var importer = LoRAImporter(file: source)
                try importer.import(to: target)
                let appModels = PhoneModels.downloadedRoot.resolvingSymlinksInPath().path
                if target.deletingLastPathComponent().path == appModels { try LocalFileStore.protectFile(target) }
            }.value
            try Task.checkCancellation()
            var labels = loraLabels
            labels[name] = String(source.deletingPathExtension().lastPathComponent.prefix(80))
            loraLabelsData = try JSONEncoder().encode(labels)
            loraName = name
            useLoRA = true
            finished = true
            status = "LoRA importeret."
        }
    }
}
