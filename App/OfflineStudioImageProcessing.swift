// OfflineStudioImageProcessing.swift
// Kører modelhentning, lokal billedgenerering, ressourcekontrol og opskalering.

import CoreImage
import ImageIO
import MediaGenerationKit
import CryptoKit
import Observation
import SwiftUI
import UIKit
import AVFoundation

/// Local camera motion, separate from generative video. A single downsampled,
/// orientation-corrected image is reused across the entire streaming export.
enum StudioPhotoMotion: String, CaseIterable, Sendable {
    case closer = "Zoom ind", wider = "Zoom ud", pan = "Panorér"

    func rect(in size: CGSize, fraction: CGFloat) -> CGRect {
        let t = min(1, max(0, fraction))
        let eased = t * t * (3 - 2 * t)
        let scale: CGFloat = switch self {
        case .closer: 1 + 0.16 * eased
        case .wider: 1.16 - 0.16 * eased
        case .pan: 1.18
        }
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (size.width - w) * (self == .pan ? eased : 0.5),
                      y: (size.height - h) / 2, width: w, height: h)
    }

    func movie(_ image: CGImage, seconds: Int) async throws -> URL {
        let w = image.width & ~1, h = image.height & ~1
        guard min(w, h) >= 64, max(w, h) <= 1440, [3, 5, 8].contains(seconds) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let count = seconds * 24
        let size = CGSize(width: w, height: h)
        return try await PhoneVideoExport.write(width: w, height: h, frameCount: count, frameRate: 24,
            root: FileManager.default.temporaryDirectory.appendingPathComponent("StudioMotion", isDirectory: true),
            acceptsDuration: { abs($0 - Double(seconds)) < 0.01 }) { index, output, stride in
            guard let address = output.baseAddress, output.count >= stride * h,
                  let context = CGContext(data: address, width: w, height: h, bitsPerComponent: 8,
                      bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            else { return false }
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(origin: .zero, size: size))
            context.interpolationQuality = .high
            context.draw(image, in: rect(in: size, fraction: CGFloat(index) / CGFloat(count - 1)))
            return true
        }
    }
}

private enum StudioMotionSource: Sendable {
    case file(URL), bytes(Data)

    func read() async -> CGImage? {
        let source: CGImageSource?
        switch self {
        case .file(let url):
            guard url.isFileURL,
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
            source = CGImageSourceCreateWithURL(url as CFURL, nil)
        case .bytes(let data):
            source = CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let source else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1440
        ] as CFDictionary)
    }
}

struct StudioPhotoMotionButton: View {
    private let source: StudioMotionSource
    private let api: LiveAPI?
    @State private var show = false
    init(file: URL, api: LiveAPI?) { source = .file(file); self.api = api }
    init(data: Data, api: LiveAPI?) { source = .bytes(data); self.api = api }

    var body: some View {
        Button("Giv liv", systemImage: "play.circle") { show = true }
            .accessibilityHint("Vælg kamerabevægelse på iPhone eller AI-video på din parrede PC.")
            .sheet(isPresented: $show) { StudioPhotoMotionSheet(source: source, api: api) }
    }
}

/// Thumbnails reuse the photo already decoded for export. The preview follows
/// the same camera path as the local renderer without rendering video frames.
struct StudioMotionChoice: View {
    let image: CGImage
    let motion: StudioPhotoMotion
    let selected: Bool
    let select: () -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @State private var advanced = false

    private var symbol: String {
        switch motion {
        case .closer: "plus.magnifyingglass"
        case .wider: "minus.magnifyingglass"
        case .pan: "arrow.left.and.right"
        }
    }

    var body: some View {
        let highlight = palette.theme == .faded ? StudioMuseBoard.accent : palette.cyan
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: select) {
            VStack(spacing: 5) {
                GeometryReader { area in
                    let frame = motion.rect(in: area.size, fraction: advanced ? 1 : 0)
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                        .frame(width: frame.width, height: frame.height).clipped()
                        .offset(x: frame.minX, y: frame.minY)
                }
                .frame(height: 94)
                .overlay(alignment: .bottom) {
                    Image(systemName: symbol).font(.body.bold()).foregroundStyle(.white)
                        .shadow(color: .black, radius: 3).padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.title3)
                            .symbolRenderingMode(.palette).foregroundStyle(palette.onIris, highlight).padding(7)
                    }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(selected ? highlight : palette.secondary.opacity(0.35), lineWidth: selected ? 2 : 1))
                Text(motion.rawValue).font(.subheadline.weight(.medium)).foregroundStyle(palette.text)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(motion.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onChange(of: selected && !reduced && !calm, initial: true) { _, play in
            advanced = false
            if play { withAnimation(.easeInOut(duration: 1.6)) { advanced = true } }
        }
    }
}

struct StudioMotionAction: View {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.isEnabled) private var enabled
    let action: () -> Void

    var body: some View {
        if palette.theme == .faded {
            Button(action: action) {
                Label("Lav video", systemImage: "play").font(.headline.bold())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(StudioMuseBoard.primary, in: .rect(cornerRadius: 18))
            }.buttonStyle(.plain).opacity(enabled ? 1 : 0.48)
        } else {
            FadedPrimaryButton("Lav video", icon: "play", action: action)
        }
    }
}

private struct StudioPhotoMotionSheet: View {
    let source: StudioMotionSource
    let api: LiveAPI?
    @State private var usePC = false
    @State private var submittingToPC = false
    @State private var motionPrompt = ""
    @Environment(\.pcBotTools) private var scope
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @State private var image: CGImage?
    @State private var move = StudioPhotoMotion.closer
    @State private var seconds = 5
    @State private var job: UUID?
    @State private var clip: URL?
    @State private var player: AVPlayer?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let player, let clip {
                        StudioFittedVideo(player: player).clipShape(.rect(cornerRadius: 18))
                        ShareLink(item: clip) { Label("Del eller gem MP4", systemImage: "square.and.arrow.up") }
                            .buttonStyle(FadedButtonStyle(kind: .primary))
                        Button("Skift bevægelse", systemImage: "arrow.uturn.backward") { discard() }
                    } else if let image {
                        photoPreview(image)
                        motionPanel(image)
                    } else if errorText == nil { ProgressView("Åbner foto…") }
                    if let errorText { Text(errorText).foregroundStyle(palette.warning) }
                }.padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .background {
                if palette.theme == .faded { StudioMuseBoard.background.ignoresSafeArea() }
                else { FadedBackground(variant: .studio) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Billedstudie").font(.title.bold()).foregroundStyle(palette.text)
                        Text("FadedAI").font(.subheadline).foregroundStyle(palette.secondary)
                    }.accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline)
                            .frame(width: 44, height: 44)
                            .foregroundStyle(palette.cyan)
                            .background(palette.raised, in: Circle())
                    }.accessibilityLabel("Luk Giv liv").disabled(submittingToPC)
                }
                .padding(.horizontal, 18).padding(.vertical, 8)
                .background(.ultraThinMaterial)
            }
        }
        .interactiveDismissDisabled(submittingToPC)
        .onChange(of: usePC) { _, _ in errorText = nil }
        .onChange(of: scope?.owner) { _, _ in motionPrompt = "" }
        .onChange(of: api?.queueTargetID) { _, _ in
            motionPrompt = ""
            submittingToPC = false
            usePC = false
        }
        .task {
            let loaded = await source.read()
            guard !Task.isCancelled else { return }
            if let loaded, min(loaded.width, loaded.height) >= 64 { image = loaded }
            else { errorText = "Vælg et læsbart foto med mindst 64 pixels på hver led." }
        }
        .task(id: job) {
            guard !usePC, let id = job, let image else { return }
            defer { if job == id { job = nil } }
            do {
                let url = try await move.movie(image, seconds: seconds)
                guard !Task.isCancelled, job == id else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                clip = url
                player = AVPlayer(url: url)
            } catch {
                if !Task.isCancelled && job == id {
                    errorText = (error as? PhoneVideoFrameCheck.Problem)?.errorDescription
                        ?? "Videoen kunne ikke gemmes. Kontrollér pladsen, og prøv igen."
                }
            }
        }
        .onDisappear { job = nil; discard() }
    }

    private func photoPreview(_ photo: CGImage) -> some View {
        Color.clear.aspectRatio(1.38, contentMode: .fit)
            .overlay {
                if expanded {
                    Image(decorative: photo, scale: 1).resizable().scaledToFit()
                } else {
                    Image(decorative: photo, scale: 1).resizable().scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: 22))
            .overlay(alignment: .topTrailing) {
                Button {
                    withAnimation(reduced || calm ? nil : .easeInOut(duration: 0.22)) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .foregroundStyle(.white).frame(width: 44, height: 44)
                        .background(.black.opacity(0.54), in: Circle())
                }.accessibilityLabel(expanded ? "Udfyld rammen" : "Vis hele billedet").padding(8)
            }
    }

    private func motionPanel(_ photo: CGImage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Giv liv", systemImage: "play.circle").font(.title2.bold())
                .foregroundStyle(palette.text).accessibilityAddTraits(.isHeader)
            Group {
                if palette.theme == .faded { StudioMuseBoard.device(onPC: $usePC) }
                else { MuseStudioDevice(onPC: $usePC) }
            }.disabled(job != nil || submittingToPC)
            if usePC {
                if let api {
                    StudioPCMotionPanel(api: api, image: photo, busy: $submittingToPC, prompt: $motionPrompt)
                        .id(api.queueTargetID)
                } else {
                    ContentUnavailableView("Ingen PC-forbindelse", systemImage: "desktopcomputer.trianglebadge.exclamationmark",
                        description: Text("Forbind PC’en under Forbindelser, eller vælg iPhone."))
                }
            } else {
                phoneControls(photo)
            }
        }
        .padding(14)
        .background(palette.card.opacity(0.42), in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(palette.secondary.opacity(0.24)))
    }

    @ViewBuilder private func phoneControls(_ photo: CGImage) -> some View {
        Text("Kamerabevægelse").font(.subheadline.weight(.medium))
        HStack(alignment: .top, spacing: 8) {
            ForEach(StudioPhotoMotion.allCases, id: \.self) { option in
                StudioMotionChoice(image: photo, motion: option, selected: move == option) { move = option }
            }
        }.disabled(job != nil)
        Group {
            if palette.theme == .faded {
                StudioMuseBoard.Pill(values: [3, 5, 8], selection: $seconds) { "\($0) sek." }
            } else {
                Picker("Varighed", selection: $seconds) {
                    ForEach([3, 5, 8], id: \.self) { Text("\($0) sek.").tag($0) }
                }.pickerStyle(.segmented)
            }
        }.disabled(job != nil)
        if job != nil {
            ProgressView("Laver video…")
            FadedSecondaryButton("Stop", icon: "stop.fill") { job = nil }
        } else {
            StudioMotionAction {
                errorText = nil
                job = UUID()
            }
        }
    }

    private func discard() {
        player?.pause()
        player = nil
        if let clip { try? FileManager.default.removeItem(at: clip) }
        clip = nil
    }
}

/// A mask is bound to the exact preview used by the editor and to one
/// original. Only the fitted model image and the class mask enter inference.
struct StudioMaskEdit: Sendable {
    enum Failure: Error { case input, unusable, outputSize }

    let photo: StudioEditingPhoto
    let mask: StudioReferenceMask
    let geometry: StudioMaskGeometry
    let canvas: (width: Int, height: Int)
    let frame: CGRect
    let fittedInput: Data

    init(photo: StudioEditingPhoto, mask: StudioReferenceMask, model: StudioImageModel) throws {
        guard let geometry = photo.geometry, photo.original != nil, !mask.isEmpty,
              mask.strokes.count <= 128, mask.strokes.allSatisfy({ stroke in
                  (1...512).contains(stroke.count) && stroke.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }
              }) else { throw Failure.input }
        let canvas = StudioReferenceMode.dimensions(width: geometry.width, height: geometry.height, edge: model.renderSize)
        guard let frame = geometry.frame(inWidth: canvas.width, height: canvas.height) else { throw Failure.input }
        self.photo = photo
        self.mask = mask
        self.geometry = geometry
        self.canvas = canvas
        self.frame = frame
        self.fittedInput = try Self.modelImage(photo: photo, frame: frame, canvas: canvas)
    }

    /// The SDK otherwise centre-crops to a multiple of 64. Clamp the outer
    /// pixels into the padding so a stroke on an edge remains editable.
    private static func modelImage(photo: StudioEditingPhoto, frame: CGRect,
                                   canvas: (width: Int, height: Int)) throws -> Data {
        guard let preview = CIImage(data: photo.preview), !preview.extent.isEmpty,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure.input }
        let target = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
        let scaled = preview.transformed(by: CGAffineTransform(scaleX: frame.width / preview.extent.width,
                                                              y: frame.height / preview.extent.height))
        let placed = scaled.transformed(by: CGAffineTransform(translationX: frame.minX - scaled.extent.minX,
                                                             y: target.height - frame.maxY - scaled.extent.minY))
        let context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true])
        defer { context.clearCaches() }
        guard let png = context.pngRepresentation(of: placed.clampedToExtent().cropped(to: target),
                                                  format: .RGBA8, colorSpace: space) else { throw Failure.input }
        return png
    }

    func finish(_ bytes: Data) async throws -> Data {
        let worker = Task.detached(priority: .userInitiated) {
            try autoreleasepool { try compose(bytes) }
        }
        return try await withTaskCancellationHandler {
            let result = try await worker.value
            try Task.checkCancellation()
            return result
        } onCancel: { worker.cancel() }
    }

    private func compose(_ bytes: Data) throws -> Data {
        try Task.checkCancellation()
        guard LocalCompute.headroom >= geometry.requiredBytes else { throw LocalComputeError.lowMemory }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let output = CGImageSourceCreateWithData(bytes as CFData, options),
              CGImageSourceGetCount(output) == 1, CGImageSourceGetStatus(output) == .statusComplete,
              let result = CGImageSourceCreateImageAtIndex(output, 0, nil),
              result.width == canvas.width, result.height == canvas.height,
              let crop = result.cropping(to: frame), crop.width == Int(frame.width), crop.height == Int(frame.height)
        else { throw Failure.unusable }
        // Compare in model coordinates first. Comparing a scaled copy with
        // the full-resolution photo alone would count resampling as an edit.
        try autoreleasepool {
            guard let input = CGImageSourceCreateWithData(fittedInput as CFData, options),
                  let preview = CGImageSourceCreateImageAtIndex(input, 0, nil),
                  let modelSize = StudioMaskGeometry(width: canvas.width, height: canvas.height, orientation: 1)
            else { throw Failure.input }
            _ = try replacingPixels(in: preview, with: result, size: modelSize, selection: frame, checkBlank: true)
        }
        let w = geometry.width, h = geometry.height
        guard let data = photo.original, let source = CGImageSourceCreateWithData(data as CFData, options),
              let original = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete, original.width == w, original.height == h
        else { throw Failure.input }
        try Task.checkCancellation()
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let base = try replacingPixels(in: original, with: crop, size: geometry, selection: bounds, checkBlank: false)
        try Task.checkCancellation()
        guard let image = base.makeImage(), let png = UIImage(cgImage: image).pngData() else { throw Failure.unusable }
        guard (1...StudioMaskGeometry.maximumEncodedBytes).contains(png.count) else { throw Failure.outputSize }
        guard let verified = CGImageSourceCreateWithData(png as CFData, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(verified, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == w, properties[kCGImagePropertyPixelHeight] as? Int == h
        else { throw Failure.unusable }
        try AssistantMediaCheck.image(bytes: png)
        return png
    }

    private func replacingPixels(in original: CGImage, with generated: CGImage, size: StudioMaskGeometry,
                                 selection: CGRect, checkBlank: Bool) throws -> CGContext {
        let w = size.width, h = size.height
        guard let space = original.colorSpace?.model == .rgb ? original.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)
        else { throw Failure.input }
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let pixels = try mask.raster(frame: selection, width: w, height: h)
        func bitmap(_ image: CGImage) throws -> CGContext {
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: space, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                            CGImageAlphaInfo.premultipliedFirst.rawValue) else { throw LocalComputeError.lowMemory }
            context.interpolationQuality = .high
            context.setBlendMode(.copy)
            context.draw(image, in: bounds)
            context.flush()
            return context
        }
        let base = try bitmap(original), edit = try bitmap(generated)
        guard let destination = base.data, let replacement = edit.data else { throw Failure.unusable }
        let changed = try withExtendedLifetime(edit) { () throws -> Bool in
            let words = UnsafeBufferPointer(start: replacement.assumingMemoryBound(to: UInt32.self), count: w * h)
            if checkBlank, (words[0] == 0xFF00_0000 || words[0] == 0xFFFF_FFFF),
               words.allSatisfy({ $0 == words[0] }) { return false }
            return try size.compose(original: .init(start: destination.assumingMemoryBound(to: UInt32.self), count: w * h),
                                    edit: words, mask: pixels)
        }
        guard changed else { throw Failure.unusable }
        return base
    }
}

enum StudioStepMeter {
    static func fraction(_ step: Int, of total: Int) -> Double? {
        guard total > 0, step >= 0, step <= total else { return nil }
        return Double(step) / Double(total)
    }
}

@MainActor enum StudioImageGeneration {
    static var isHot: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }

    static func checkBattery(protect: Bool) throws {
        guard protect else { return }
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let level = device.batteryLevel
        if level >= 0, level < 0.15, device.batteryState == .unplugged {
            throw StudioImageInterruption.battery
        }
    }

    static func whileDeviceReady(model: StudioImageModel, protectBattery: Bool,
                                 generate: @escaping @MainActor @Sendable () async throws -> Data?) async throws -> Data? {
        return try await LocalCompute.run(minimumMiB: model.minimumWorkingMemoryMiB, label: "Billede · " + model.title,
                                          prepare: LocalCompute.prepareForHeavyModel) {
            try checkBattery(protect: protectBattery)
            guard !isHot else { throw StudioImageInterruption.heat }
            return try await withThrowingTaskGroup(of: Optional<Data>.self) { group in
                group.addTask { try await generate() }
                group.addTask { try await monitorDevice(protectBattery: protectBattery) }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw PhoneModelError.emptyResponse }
                return result
            }
        }
    }

    private static func monitorDevice(protectBattery: Bool) async throws -> Data? {
        while true {
            try await Task.sleep(for: .seconds(1))
            try checkBattery(protect: protectBattery)
            if isHot { throw StudioImageInterruption.heat }
        }
    }

    static func render(model: StudioImageModel, prompt: String, negative: String = "", lora: String = "",
                       seed: UInt32, source: Data? = nil, variation: Bool = false, destination: URL? = nil,
                       referenceMode: StudioReferenceMode? = nil, maskEdit: StudioMaskEdit? = nil,
                       secondReference: Data? = nil,
                       canvas: StudioCanvas = .square,
                       enhance: Bool = false,
                       steps: (@Sendable (Double) -> Void)? = nil,
                       onLoaded: () throws -> Void = {}) async throws -> Data? {
        try Task.checkCancellation()
        guard model.isInstalled else { throw PhoneModelError.unavailable }
        if secondReference != nil && (model != .fluxKlein || source == nil || maskEdit != nil) {
            throw V2Failure.invalidInput
        }
        if let maskEdit {
            guard referenceMode != nil, source == maskEdit.photo.preview, !variation, destination == nil,
                  max(maskEdit.canvas.width, maskEdit.canvas.height) == model.renderSize else { throw StudioMaskEdit.Failure.input }
        }
        LocalCompute.beginModelLoad()
        // An explicit directory creates a new SDK environment per run, rather
        // than retaining the process-wide generator and its caches after edits
        // or cancellation. Model files remain on disk and are never re-downloaded.
        let roots = MediaGenerationEnvironment.default.externalUrls
        defer { MediaGenerationEnvironment.default.externalUrls = roots }
        let directory = roots.first { root in
            model.downloadFiles.allSatisfy { $0.matchesSize(at: root.appendingPathComponent($0.name)) } &&
                (lora.isEmpty || FileManager.default.fileExists(atPath: root.appendingPathComponent(lora).path))
        }
        var pipeline = try await MediaGenerationPipeline.fromPretrained(model.id,
            backend: directory.map { .local(directory: $0.path) } ?? .local)
        LocalCompute.didLoadModel()
        try Task.checkCancellation()
        try onLoaded()
        model.applyRenderProfile(to: &pipeline.configuration)
        if source == nil || variation {
            let frame = canvas.dimensions(edge: model.renderSize)
            pipeline.configuration.width = frame.width
            pipeline.configuration.height = frame.height
        }
        if enhance {
            guard maskEdit == nil, let directory, StudioEnhancer.installed(in: directory) else {
                throw PhoneModelError.unavailable
            }
            pipeline.configuration.upscaler = StudioEnhancer.file
            pipeline.configuration.upscalerScaleFactor = 2
        }
        pipeline.configuration.batchCount = 1
        pipeline.configuration.batchSize = 1
        pipeline.configuration.seed = seed
        pipeline.configuration.loras = lora.isEmpty ? [] : [.init(file: lora, weight: 1, mode: .base)]
        var inputs: [MediaGenerationPipeline.Input] = []
        if let source {
            let prepared = maskEdit?.fittedInput ?? source
            inputs = [MediaGenerationPipeline.data(prepared)]
            pipeline.configuration.strength = model.referenceStrength(mode: referenceMode, masked: false, variation: variation)
            let photo = referenceSize(source)
            if !variation {
                let frame = maskEdit?.canvas ?? StudioReferenceMode.dimensions(width: Int(photo.width), height: Int(photo.height), edge: model.renderSize)
                pipeline.configuration.width = frame.width
                pipeline.configuration.height = frame.height
            }
            if referenceMode != nil {
                pipeline.configuration.steps = model.referenceRenderSteps(masked: maskEdit != nil)
            }
            if let maskEdit {
                let mask = try maskEdit.mask.encoded(source: photo, width: pipeline.configuration.width,
                                                   height: pipeline.configuration.height, fittedFrame: maskEdit.frame)
                inputs.append(MediaGenerationPipeline.data(mask).mask())
                pipeline.configuration.strength = model.referenceStrength(mode: referenceMode, masked: true, variation: variation)
                pipeline.configuration.preserveOriginalAfterInpaint = true
                pipeline.configuration.maskBlur = 0
                pipeline.configuration.maskBlurOutset = 0
                pipeline.configuration.faceRestoration = nil
                pipeline.configuration.upscaler = nil
            }
            if let secondReference {
                inputs.append(MediaGenerationPipeline.data(secondReference).moodboard())
                pipeline.configuration.strength = 1
            }
        }
        let results = try await pipeline.generate(prompt: prompt, negativePrompt: negative, inputs: inputs) { state in
            if case let .generating(step, total) = state, let fraction = StudioStepMeter.fraction(step, of: total) {
                steps?(fraction)
            }
        }
        try Task.checkCancellation()
        guard let result = results.first else { throw PhoneModelError.emptyResponse }
        if let maskEdit, result.width != maskEdit.canvas.width || result.height != maskEdit.canvas.height {
            throw StudioMaskEdit.Failure.unusable
        }
        return try autoreleasepool { () -> Data? in
            if let destination {
                try result.write(to: destination, type: .png, options: [.atomic, .completeFileProtection])
                return nil
            }
            guard result.width > 0, result.height > 0, let png = UIImage(result).pngData() else {
                throw PhoneModelError.emptyResponse
            }
            return png
        }
    }

    // Picker JPEGs have already been rotated to the displayed orientation.
    static func referenceSize(_ data: Data) -> CGSize {
        guard let image = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any],
              let width = props[kCGImagePropertyPixelWidth as String] as? Int, width > 0,
              let height = props[kCGImagePropertyPixelHeight as String] as? Int, height > 0 else { return .zero }
        return CGSize(width: width, height: height)
    }
}

@MainActor enum StudioEnhancer {
    static let file = "realesrgan_x2plus_f16.ckpt"
    static let bytes = 33_710_080
    static func folder(_ model: StudioImageModel) -> URL? {
        MediaGenerationEnvironment.default.externalUrls.first { root in
            model.downloadFiles.allSatisfy { $0.matchesSize(at: root.appendingPathComponent($0.name)) }
        }
    }
    static func installed(in folder: URL) -> Bool {
        (try? LocalFileStore.checkedFileSize(folder.appendingPathComponent(file), maximumBytes: bytes)) == bytes
    }
    static func install(_ folder: URL) async throws {
        guard let url = URL(string: "https://static.libnnc.org/" + file) else { throw APIError.input }
        let (temp, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              try LocalFileStore.checkedFileSize(temp, maximumBytes: bytes) == bytes else { throw APIError.input }
        let data = try Data(contentsOf: temp, options: .mappedIfSafe)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == "98ce77870b5ca059ec004fe8572182dc67ac8d6a2bba8a938df0ba44fbaccc66" else { throw APIError.input }
        try Task.checkCancellation()
        try LocalFileStore.writeBytes(data, to: folder.appendingPathComponent(file), within: folder)
    }
}

enum StudioImageFiles {
    static let didDelete = Notification.Name("FadedAI.StudioImageFiles.didDelete")
    static var library: URL { URL.applicationSupportDirectory.appending(path: "StudioImages", directoryHint: .isDirectory) }

    static func prepare(_ url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var folder = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    static func destination(in folder: URL) -> URL {
        let timestamp = Int(Date().timeIntervalSince1970 * 1_000)
        return folder.appendingPathComponent("\(timestamp)-\(UUID()).png")
    }

    static func savedImage(_ name: String) -> URL? {
        guard name.utf8.count < 80,
              name.range(of: #"^[0-9]{1,20}-[0-9a-fA-F-]{36}\.png$"#, options: .regularExpression) != nil else { return nil }
        return try? LocalFileStore.safeWriteURL(library.appendingPathComponent(name), within: library)
    }

    static func hasSavedPNG(_ name: String) -> Bool {
        guard let file = savedImage(name),
              let header = try? LocalFileStore.readPrefix(from: file, count: 8, maximumBytes: 15_000_000)
        else { return false }
        return header.elementsEqual([137, 80, 78, 71, 13, 10, 26, 10])
    }

    @MainActor static func deleteSavedImage(_ file: URL) throws {
        let folder = library
        guard file.isFileURL,
              file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                  == folder.resolvingSymlinksInPath().standardizedFileURL.path,
              file.pathExtension.lowercased() == "png" else { throw LocalFileStore.Failure.invalidPath }
        let store = LocalFileStore(root: folder)
        try store.delete(file)
        StudioGalleryThumbnailCache.shared.remove(file)
        try? store.delete(file.appendingPathExtension("json"))
        let name = file.lastPathComponent
        var history = MigratedAppData.shared.regularStudioTurns()
        if history.detachImage(named: name) {
            do { try MigratedAppData.shared.saveRegularStudioTurns(history) }
            catch { AppDiagnostics.record(error) }
        }
        NotificationCenter.default.post(name: didDelete, object: name)
    }
}

extension OfflineStudio {
    func cancelChatImage() {
        guard let id = chatImageTurn else { return }
        chatImageTask?.cancel()
        turns.removeAll { $0.id == id && $0.imageName == nil }
        chatImageTurn = nil
        chatImageTask = nil
        activeImageRequest = nil
        generatingImages = false
        imageCooling = false
        imagePhase = .stopped
    }

    func startChatImage(_ request: StudioImageRequest, draft: String) {
        let session = temporaryImagesID
        guard isCurrentPrivateSession(session), chatImageTask == nil else { return }
        let pc = request.route == .pc
        let target = privateImagePC?.queueTargetID
        guard !pc || target != nil else { status = "PC’en er offline. Intet sendt."; return }
        let turn = PrivateChatTurn(prompt: draft, reply: "", source: pc ? "PC" : "iPhone",
                                   botID: request.botID, imageParentName: request.imageParentName)
        turns.append(turn)
        chatImageTurn = turn.id
        activeImageRequest = request
        generatingImages = true
        imagePhase = .queued
        imageActualRoute = ""
        currentImageResults.removeAll()
        prompt = ""
        attachedChatPhoto = nil
        secondChatPhoto = nil
        imageRevision = nil
        chatImageTask = Task { @MainActor in
            defer {
                if chatImageTurn == turn.id {
                    chatImageTurn = nil
                    chatImageTask = nil
                    activeImageRequest = nil
                    generatingImages = false
                    imageCooling = false
                    if isCurrentPrivateSession(session) { savePrivateConversation() }
                }
            }
            do {
                try Task.checkCancellation()
                guard isCurrentPrivateSession(session), chatImageTurn == turn.id,
                      !pc || target == privateImagePC?.queueTargetID else { throw CancellationError() }
                try await generateQueuedImages(request, chatID: turn.id, pcTarget: target)
            } catch {
                guard isCurrentPrivateSession(session), chatImageTurn == turn.id,
                      let index = turns.firstIndex(where: { $0.id == turn.id && $0.imageName == nil }) else { return }
                let message = pc ? "Intet billede modtaget. Tjek forbindelsen til din PC." :
                    studioImageErrorMessage(error, model: request.model)
                privateReplyIssues[turn.id] = message
                turns[index].reply = message
                imagePhase = .failed
                if task == nil { status = message }
            }
        }
    }

    func stopStudioImageQueue() {
        if chatImageTask != nil { cancelChatImage(); return }
        pendingImages.removeAll()
        if generatingImages { imagePhase = .stopped }
        if generatingImages { task?.cancel() }
    }

    var privatePCModelPicker: some View {
        StudioPCImageModelPicker(selection: $sessionPreferences.pcImageModel, catalog: pcImageCatalog) {
            pcImageRefresh += 1
        }
        .task(id: "\(privateImagePC?.queueTargetID ?? ""):\(pcImageRefresh)") {
            guard let api = privateImagePC else { return }
            pcImageCatalog = .checking
            let catalog = await StudioPCImageCatalog.inspect(api)
            if !Task.isCancelled { pcImageCatalog = catalog }
        }
    }

    var loraPreviews: URL { URL.applicationSupportDirectory.appending(path: "StudioLoRAPreviews", directoryHint: .isDirectory) }
    var loraLabels: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: loraLabelsData)) ?? [:]
    }

    func removeImportedLoRA(_ name: String) {
        let prefix = "fadedai-"
        let suffix = "_lora_f16.ckpt"
        guard !privateSession, task == nil, name.hasPrefix(prefix), name.hasSuffix(suffix),
              UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(suffix.count))) != nil else { return }
        let roots = ModelDiskStorage.allowedImageRoots(MediaGenerationEnvironment.default.externalUrls)
        guard let file = roots.lazy.map({ $0.appendingPathComponent(name) }).first(where: {
            (try? LocalFileStore.checkedFileSize($0, maximumBytes: Int.max)) != nil
        }) else { return }
        loraPreviewSelection = nil
        run("Sletter LoRA…") {
            try await LocalCompute.run(minimumMiB: 0) {
                try ModelDiskStorage.delete(.init(url: file, name: name, kind: "LoRA", bytes: 0), within: roots)
            }
            try? LocalFileStore(root: loraPreviews).delete(loraPreviews.appendingPathComponent(name + ".jpg"))
            var labels = loraLabels
            labels.removeValue(forKey: name)
            loraLabelsData = try JSONEncoder().encode(labels)
            if loraName == name { loraName = ""; useLoRA = false }
            loraPreviewRefresh += 1
            status = "LoRA er slettet."
        }
    }

    func downloadImageModel() {
        guard !privateSession, task == nil, let selected = StudioImageModel(rawValue: imageModel) else { return }
        StudioImageDownloads.shared.start(selected)
    }

    func prepareImageFolder(_ url: URL) throws {
        try StudioImageFiles.prepare(url)
    }

    func imageDestination(in folder: URL) -> URL {
        StudioImageFiles.destination(in: folder)
    }

    var isImageThermallyConstrained: Bool { StudioImageGeneration.isHot }

    func checkImageBattery() throws { try StudioImageGeneration.checkBattery(protect: imageBatteryProtection) }

    func studioImageFailureMessage(_ error: Error, model: String) -> String? {
        let downloadHelp = "Hent billedmodellen under Lokale modeller → Billeder, og prøv igen."
        if let storageError = error as? CocoaError, storageError.code == .fileWriteOutOfSpace {
            return "Der er ikke plads til billedet. Frigør plads på telefonen, og prøv igen."
        }
        switch error {
        case StudioMaskEdit.Failure.input:
            return "Markeringen og originalen passer ikke sammen. Vælg fotoet igen, og markér området."
        case StudioMaskEdit.Failure.unusable:
            return "Modellen gav ingen brugbar ændring i markeringen. Prøv en tydeligere beskrivelse eller en større markering."
        case StudioMaskEdit.Failure.outputSize:
            return "Det færdige billede fylder over 48 MB. Prøv en mindre original."
        case LocalComputeError.busy:
            return "Telefonen kører allerede en lokal AI-opgave. Vent på den, og prøv igen."
        case PhoneModelError.unavailable:
            return downloadHelp
        case PhoneModelError.emptyResponse:
            return "Billedmodellen gav intet resultat. Prøv igen med en enkel prompt, fx En rød stol."
        default:
            break
        }
        guard let failure = error as? MediaGenerationKitError else { return nil }
        switch failure {
        case .unresolvedModelReference, .modelNotFoundInCatalog, .hashMismatch:
            return downloadHelp
        case .insufficientStorage:
            return "Der er for lidt ledig plads. Frigør plads på telefonen, og prøv igen."
        case .invalidModelsDirectory:
            return "Telefonen kunne ikke åbne billedmodellerne. Genåbn FadedAI, og prøv igen."
        case .generationFailed:
            return model == StudioImageModel.fluxKlein.id
                ? "FLUX.2 stoppede under genereringen. Vælg Stable Diffusion 1.5 i billedindstillingerne, og prøv igen."
                : "Billedmodellen stoppede under genereringen. Luk andre tunge opgaver, og prøv igen med en enkel prompt."
        default:
            return nil
        }
    }

    func generateQueuedImages(_ request: StudioImageRequest, chatID: UUID? = nil, pcTarget: String? = nil) async throws {
        guard request.isPrivate == privateSession else { throw CancellationError() }
        let sessionID = temporaryImagesID
        let folder = request.isPrivate ? privateImageFolder : historyFolder
        if request.isPrivate {
            guard request.route == .phone || request.route == .pc,
                  isCurrentPrivateSession(sessionID) else { throw CancellationError() }
        }
        let pcAllowed = request.supportsPC && !privateSession && api != nil
        let canFallBack = request.route == .automatic && request.allowPCFallback && pcAllowed
        try Task.checkCancellation()
        var created: [URL] = []
        var photosDenied = false
        if !request.isPrivate { try prepareImageFolder(folder) }
        for (index, seed) in request.suggestionSeeds.enumerated() {
            try Task.checkCancellation()
            let destination = imageDestination(in: folder)
            let variation = request.sourceImage == nil && request.seed != nil && index > 0 ? created.first : nil
            let source: String
            let metadata: StudioImageDetails
            let startedAt = ProcessInfo.processInfo.systemUptime
            let pcProgress = request.count > 1 ? "Forslag \(index + 1) af \(request.count) · " : ""
            if request.route == .nvidia {
                guard !request.isPrivate, request.count == 1, request.sourceImage == nil,
                      request.secondReference == nil, request.referenceMask == nil else { throw APIError.input }
                imagePhase = .creating; imageActualRoute = "NVIDIA"
                status = "NVIDIA laver dit billede…"
                let jpeg = try await NvidiaCloud.generateImage(prompt: request.prompt)
                guard let image = UIImage(data: jpeg), let png = image.pngData() else {
                    throw ComposioCloudError.unavailable("NVIDIAs billede kunne ikke åbnes.")
                }
                try Task.checkCancellation()
                try LocalFileStore.writeBytes(png, to: destination, within: folder)
                metadata = StudioImageDetails(prompt: request.prompt, model: NvidiaCloud.imageModel)
                source = "NVIDIA"
            } else if request.isPrivate && request.route == .pc {
                imagePhase = .creating; imageActualRoute = "PC"
                status = pcProgress + "\(request.pcModel.title) laver billede på PC’en…"
                metadata = try await renderPrivateStudioImageOnPC(request, seed: seed, sessionID: sessionID, destination: destination)
                source = "PC"
            } else if request.route == .pc {
                imagePhase = .creating; imageActualRoute = "PC"
                status = pcProgress + "PC’en laver billede…"
                metadata = try await renderStudioImageOnPC(request, to: destination, in: folder)
                source = "PC"
            } else {
                do {
                    guard let model = StudioImageModel(rawValue: request.model) else { throw PhoneModelError.unavailable }
                    try await renderStudioImageOnPhone(request, model: model, seed: seed, index: index,
                                                      variation: variation, sessionID: sessionID,
                                                      destination: destination, folder: folder)
                    source = "Telefon"
                    metadata = StudioImageDetails(prompt: request.prompt, negativePrompt: request.negative,
                                                  seed: seed, model: model.id,
                                                  steps: request.referenceMode == nil ? model.renderSteps :
                                                    model.referenceRenderSteps(masked: request.referenceMask != nil))
                } catch {
                    try Task.checkCancellation()
                    guard canFallBack else { throw error }
                    AppDiagnostics.record(error)
                    status = pcProgress + "PC’en overtager billedet…"
                    imagePhase = .creating; imageActualRoute = "PC"
                    metadata = try await renderStudioImageOnPC(request, to: destination, in: folder)
                    source = "PC"
                }
            }
            if Task.isCancelled, chatID != nil { privateImages[destination] = nil }
            try Task.checkCancellation()
            // A private generation never has a backing file. Check the bytes
            // in memory and publish only after decoding the actual result.
            if request.isPrivate {
                guard isCurrentPrivateSession(sessionID), let data = privateImages[destination] else { throw CancellationError() }
                do { try AssistantMediaCheck.image(bytes: data) }
                catch { privateImages[destination] = nil; throw error }
            } else {
                do { try AssistantMediaCheck.image(at: destination) }
                catch {
                    if destination.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
                        try? FileManager.default.removeItem(at: destination)
                    }
                    throw error
                }
            }
            if !request.isPrivate, source == "Telefon" {
                let seconds = ProcessInfo.processInfo.systemUptime - startedAt
                if seconds > 0 && seconds.isFinite {
                    UserDefaults.standard.set(seconds, forKey: "studio.lastImageSeconds." + request.model)
                }
            }
            if let chatID {
                guard !Task.isCancelled, isCurrentPrivateSession(sessionID), chatImageTurn == chatID,
                      request.route != .pc || pcTarget == privateImagePC?.queueTargetID,
                      let row = turns.firstIndex(where: { $0.id == chatID && $0.botID == request.botID && $0.imageName == nil })
                else { privateImages[destination] = nil; throw CancellationError() }
                turns[row].imageName = destination.lastPathComponent
                turns[row].reply = "Billede klar."
            }
            storeImageDetails(metadata, for: destination)
            imagePhase = .saving
            created.append(destination)
            if request.isPrivate { created.removeAll { privateImages[$0] == nil } }
            if index == 0 {
                if let chatID {
                    batchTurnID = chatID
                } else if !imageOnly {
                    let turn = PrivateChatTurn(prompt: request.chatDraft ?? request.prompt, reply: "Billede klar.",
                                               imageName: destination.lastPathComponent, source: source, botID: request.botID, imageParentName: request.imageParentName)
                    batchTurnID = turn.id
                    turns.append(turn)
                }
                imageURL = destination
                imageComparisonSource = StudioImageComparisonSource(result: destination, bytes: request.sourceImage,
                                                                   mask: request.referenceMask)
            } else {
                imageComparisonSource?.results.insert(destination)
            }
            batchImageURLs = created
            currentImageResults = Set(created)
            if imageURL == nil, let first = created.first { selectBatchImage(first) }
            if chatID == nil { savePrivateConversation() }
            if request.autoSave && !request.isPrivate && autoSaveStudioPhotos && !privateSession {
                if !(await saveStudioPhoto(destination)) { photosDenied = true }
            }
        }
        if chatID != nil {
            imagePhase = .completed
            if task == nil { status = "Billede klar." }
            return
        }
        if let original = request.chatDraft, !created.isEmpty, prompt == original { prompt = "" }
        if !created.isEmpty, let parent = request.imageParentName, imageRevision?.name == parent { imageRevision = nil }
        if request.chatDraft != nil, !created.isEmpty, request.sourceImage != nil,
           attachedChatPhoto == request.sourceImage, secondChatPhoto == request.secondReference {
            attachedChatPhoto = nil
            secondChatPhoto = nil
        }
        if let size = request.maskPhoto?.geometry, request.count == 1 {
            status = "Redigering klar · \(size.width) × \(size.height) px. Området uden for markeringen er bevaret."
        }
        else if request.count == 1 { status = "Billede klar." }
        else if created.count == request.count { status = "4 forslag klar. Vælg dit bedste billede." }
        else { status = "\(created.count) af \(request.count) forslag tilbage i den private session." }
        if photosDenied { status += " Billedet er gemt i studiet. Tjek tilladelsen til Fotos." }
        offlineSuccessHaptic()
        imagePhase = .completed
        // Færdig-notifikation med samme mønster som billedmodel-downloads
        // (StudioImageDownloads). Kun ikke-private sessioner: et privat job
        // må aldrig notificere, og titlen indeholder aldrig prompt eller
        // andet indhold fra billedet.
        if !created.isEmpty, !request.isPrivate, !privateSession {
            await JobNotifications.shared.completed(kind: "image", server: "studio",
                                                    id: created[0].lastPathComponent,
                                                    title: "Billedet er klar")
        }
    }

    private func renderStudioImageOnPhone(_ request: StudioImageRequest, model: StudioImageModel, seed: UInt32,
                                          index: Int, variation: URL?, sessionID: UUID, destination: URL,
                                          folder: URL) async throws {
        guard model.isInstalled else { throw PhoneModelError.unavailable }
        try checkImageBattery()
        let part = request.count > 1 ? "Genererer \(index + 1) af \(request.count)…" : "Genererer billede på telefonen…"
        let label = request.sourceImage != nil || variation != nil ? part + " Bruger dit billede som base…" : part
        let data = try await renderStudioImage(model: model, prompt: StudioImageDraft.localPrompt(request.prompt), lora: request.lora, seed: seed,
                                               sourceImage: request.sourceImage, variation: variation,
                                               destination: request.isPrivate ? nil : destination, within: folder,
                                               label: label, negativePrompt: request.negative,
                                               privateOutput: request.isPrivate, referenceMode: request.referenceMode,
                                               referenceMask: request.referenceMask, secondReference: request.secondReference,
                                               maskPhoto: request.maskPhoto, canvas: request.canvas, enhance: request.enhance)
        try Task.checkCancellation()
        if request.isPrivate {
            guard privateSession, sessionUnlocked, !sessionExpired, sessionID == temporaryImagesID else { throw CancellationError() }
            guard let data else { throw PhoneModelError.emptyResponse }
            try storePrivateImage(data, for: destination)
        }
    }

    private func renderPrivateStudioImageOnPC(_ request: StudioImageRequest, seed: UInt32,
                                               sessionID: UUID, destination: URL) async throws -> StudioImageDetails {
        guard privateSession, request.isPrivate, request.route == .pc,
              let api = privateImagePC else { throw V2Failure.invalidInput }
        var mask: Data?
        if let reference = request.sourceImage, let selection = request.referenceMask {
            let size = StudioImageGeneration.referenceSize(reference)
            mask = try selection.encoded(source: size, width: Int(size.width), height: Int(size.height), repaintValue: 255)
        }
        let mode = request.referenceMode
        let bytes = try await api.privateStudioImage(prompt: request.prompt, negative: request.negative,
                                                      reference: request.sourceImage, mask: mask,
                                                      strength: mask == nil ? mode?.strength : mode?.maskedStrength, seed: seed,
                                                      engine: request.pcModel == .realvis ? nil : request.pcModel.rawValue,
                                                      secondReference: request.secondReference)
        try Task.checkCancellation()
        guard isCurrentPrivateSession(sessionID) else { throw CancellationError() }
        try storePrivateImage(bytes, for: destination)
        return StudioImageDetails(prompt: request.prompt, negativePrompt: request.negative, seed: seed, model: request.pcModel.title)
    }

    private func renderStudioImageOnPC(_ request: StudioImageRequest, to destination: URL,
                                       in folder: URL) async throws -> StudioImageDetails {
        guard !privateSession, request.supportsPC, let api else { throw V2Failure.invalidInput }
        let png = try await api.v2GenerateImage(prompt: request.prompt)
        try Task.checkCancellation()
        try LocalFileStore.writeBytes(png, to: destination, within: folder)
        // Den generiske PC-vej (v2) oplyser ikke, hvilken model PC'en brugte.
        // Tidligere blev resultatet stemplet "Stable Diffusion 1.5", selv om
        // det ikke var dokumenteret — metadata skal være ærlig.
        return StudioImageDetails(prompt: request.prompt, model: "PC · generisk")
    }

    func studioImageErrorMessage(_ error: Error, model: String) -> String {
        if case APIError.http(_, let problem) = error, let message = problem?.message { return message }
        if let failure = error as? V2Failure, case .http(let status, let code, let message) = failure {
            if status == 401 { return "PC’en afviste forbindelsen. Forbind til PC’en igen fra Hjem." }
            if status == 404 { return "Denne PC-installation mangler billedgenerering. Vælg Telefon, eller opdatér FadedAI på PC’en." }
            if code == "DEPENDENCY_MISSING" {
                if message?.contains("Stable Diffusion") == true {
                    return "PC’en mangler sin Stable Diffusion-billedmodel. Tjek modellen i ComfyUI."
                }
                if message?.contains("lang tid") == true {
                    return "PC’en nåede ikke at lave billedet. Vent på den, og prøv igen."
                }
                return message ?? "Tjek, at ComfyUI kører på PC’en, og prøv igen."
            }
        }
        if error is APIError || error is URLError {
            return "Forbindelsen til PC’en blev afbrudt. Tjek forbindelsen, og prøv igen."
        }
        return studioImageFailureMessage(error, model: model) ?? pcBusyMessage(error)
            ?? "Billedet kunne ikke laves. Tjek billedmodel og ledig plads, og prøv igen."
    }

    func renderStudioImage(model: StudioImageModel, prompt: String, lora: String, seed: UInt32,
                                   sourceImage: Data?, variation: URL?, destination: URL?, within outputDirectory: URL,
                                   label: String, negativePrompt: String = "",
                                   privateOutput: Bool = false, referenceMode: StudioReferenceMode? = nil,
                                   referenceMask: StudioReferenceMask? = nil, secondReference: Data? = nil,
                                   maskPhoto: StudioEditingPhoto? = nil, canvas: StudioCanvas = .square, enhance: Bool = false) async throws -> Data? {
        if privateOutput, destination != nil { throw CocoaError(.fileWriteUnsupportedScheme) }
        let destination = try destination.map { try LocalFileStore.safeWriteURL($0, within: outputDirectory) }
        defer { imageCooling = false }
        var mustCool = isImageThermallyConstrained
        while true {
            try Task.checkCancellation()
            try checkImageBattery()
            if mustCool || isImageThermallyConstrained {
                imageCooling = true
                status = "Telefonen er varm. Generering genoptages tidligst om 30 sekunder."
                try await Task.sleep(for: .seconds(30))
                mustCool = false
                continue
            }
            imageCooling = false
            status = label
            do {
                let data = try await StudioImageGeneration.whileDeviceReady(model: model, protectBattery: imageBatteryProtection) {
                    try Task.checkCancellation()
                    let edit: StudioMaskEdit?
                    if let referenceMask {
                        guard privateOutput, secondReference == nil, variation == nil, let maskPhoto,
                              sourceImage == maskPhoto.preview, referenceMode != nil else { throw StudioMaskEdit.Failure.input }
                        edit = try StudioMaskEdit(photo: maskPhoto, mask: referenceMask, model: model)
                    } else {
                        guard maskPhoto == nil else { throw StudioMaskEdit.Failure.input }
                        edit = nil
                    }
                    status = "Indlæser \(model.title) på telefonen…"
                    imagePhase = .preparing; imageActualRoute = "iPhone"
                    let input: Data?
                    let isVariation: Bool
                    if let variation, let bytes = privateImages[variation] {
                        input = bytes
                        isVariation = true
                    } else if let variation, variation.isFileURL, !privateOutput {
                        input = try LocalFileStore.readBytes(from: variation, maximumBytes: 80_000_000)
                        isVariation = true
                    } else {
                        input = sourceImage
                        isVariation = false
                    }
                    let renderID = UUID()
                    imageStepID = renderID
                    imageStepProgress = nil
                    defer {
                        if imageStepID == renderID { imageStepID = nil; imageStepProgress = nil }
                    }
                    let generated = try await StudioImageGeneration.render(model: model, prompt: prompt, negative: negativePrompt,
                                                                  lora: lora, seed: seed, source: input,
                                                                  variation: isVariation, destination: destination,
                                                                  referenceMode: referenceMode, maskEdit: edit,
                                                                  secondReference: secondReference, canvas: canvas,
                                                                  enhance: enhance, steps: { fraction in
                        Task { @MainActor in
                            guard imageStepID == renderID, imagePhase == .creating else { return }
                            imageStepProgress = max(imageStepProgress ?? 0, fraction)
                        }
                    }) {
                        status = label
                        imagePhase = .creating
                    }
                    guard let edit else { return generated }
                    try Task.checkCancellation()
                    guard let generated else { throw StudioMaskEdit.Failure.unusable }
                    status = "Lægger ændringen ind i originalen…"
                    imagePhase = .saving
                    return try await edit.finish(generated)
                }
                try Task.checkCancellation()
                return data
            } catch StudioImageInterruption.heat {
                AppDiagnostics.record(StudioImageInterruption.heat)
                if let destination { try? FileManager.default.removeItem(at: destination) }
                mustCool = true
            } catch {
                AppDiagnostics.record(error)
                if let destination { try? FileManager.default.removeItem(at: destination) }
                throw error
            }
        }
    }

    func upscaleImage(_ source: URL) {
        let isPrivate = privateSession
        let sessionID = temporaryImagesID
        let input = isPrivate ? privateImages[source] : nil
        guard !isPrivate || input != nil else { return }
        let folder = isPrivate ? privateImageFolder : historyFolder
        let destination = imageDestination(in: folder)
        let details = imageDetails(source)
        studioPage = .images
        run("Opgraderer billede til 4K…") {
            let output: URL?
            if isPrivate {
                output = nil
            } else {
                try prepareImageFolder(folder)
                output = try LocalFileStore.safeWriteURL(destination, within: folder)
            }
            upscaleProgress = 0.05
            var finished = false
            defer {
                upscaleProgress = nil
                if !finished, let output { try? FileManager.default.removeItem(at: output) }
            }
            let result: Data? = try await LocalCompute.run(minimumMiB: 512) {
                let worker = Task.detached(priority: .userInitiated) {
                    try await Self.renderUpscale(from: source, data: input, to: output) { progress in
                        await MainActor.run { upscaleProgress = progress }
                    }
                }
                return try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
            }
            try Task.checkCancellation()
            if isPrivate {
                guard isCurrentPrivateSession(sessionID), let result else { throw CancellationError() }
                try storePrivateImage(result, for: destination)
            }
            finished = true
            storeImageDetails(details.derived(from: source, operation: "Forstørret til 4K"), for: destination)
            selectHistoryImage(destination)
            status = isPrivate ? "4K-billede klar i sessionen." : "4K-billede klar og gemt."
            offlineSuccessHaptic()
        }
    }

    /// Plan 11 (Billede F#27): ét-tryk auto-forbedring med Core Images egne
    /// autoAdjustmentFilters. Resultatet gemmes som et NYT billede med
    /// afledte metadata — originalen ændres aldrig, samme mønster som
    /// baggrundsfjernelse og 4K-forstørrelse.
    func autoEnhanceImage(_ source: URL) {
        let isPrivate = privateSession
        let sessionID = temporaryImagesID
        let input = isPrivate ? privateImages[source] : nil
        guard !isPrivate || input != nil else { return }
        let folder = isPrivate ? privateImageFolder : historyFolder
        let destination = imageDestination(in: folder)
        let details = imageDetails(source)
        run("Forbedrer billede…") {
            let data: Data
            if let input { data = input }
            else { data = try LocalFileStore.readBytes(from: source, maximumBytes: 80_000_000) }
            let result = try await Task.detached(priority: .userInitiated) {
                try Self.renderAutoEnhanced(data: data)
            }.value
            try Task.checkCancellation()
            if isPrivate {
                guard isCurrentPrivateSession(sessionID) else { throw CancellationError() }
                try storePrivateImage(result, for: destination)
            } else {
                try prepareImageFolder(folder)
                try LocalFileStore.writeBytes(result, to: destination, within: folder)
            }
            storeImageDetails(details.derived(from: source, operation: "Auto-forbedret"), for: destination)
            selectHistoryImage(destination)
            status = isPrivate ? "Forbedret billede klar i sessionen." : "Forbedret billede klar og gemt som nyt billede."
            offlineSuccessHaptic()
        }
    }

    nonisolated private static func renderAutoEnhanced(data: Data) throws -> Data {
        guard let input = CIImage(data: data, options: [.applyOrientationProperty: true]),
              !input.extent.isEmpty,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var output = input
        for filter in input.autoAdjustmentFilters() {
            filter.setValue(output, forKey: kCIInputImageKey)
            guard let next = filter.outputImage else { throw CocoaError(.fileWriteUnknown) }
            output = next
        }
        return try autoreleasepool {
            let context = CIContext(options: [.cacheIntermediates: false])
            defer { context.clearCaches() }
            guard let data = context.pngRepresentation(of: output, format: .RGBA8, colorSpace: colorSpace) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return data
        }
    }

    nonisolated private static func renderUpscale(from source: URL, data: Data?, to destination: URL?,
                                                  progress: @Sendable (Double) async -> Void) async throws -> Data? {
        try Task.checkCancellation()
        let input: CIImage?
        if let data { input = CIImage(data: data, options: [.applyOrientationProperty: true]) }
        else if source.isFileURL { input = CIImage(contentsOf: source, options: [.applyOrientationProperty: true]) }
        else { input = nil }
        guard let input,
              input.extent.width > 0, input.extent.height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let scale = 3_840 / max(input.extent.width, input.extent.height)
        guard let filter = CIFilter(name: "CILanczosScaleTransform", parameters: [
            kCIInputImageKey: input,
            kCIInputScaleKey: scale,
            kCIInputAspectRatioKey: 1.0
        ]), let output = filter.outputImage else { throw CocoaError(.fileWriteUnknown) }
        await progress(0.40)
        try Task.checkCancellation()
        let encoded: Data? = try autoreleasepool {
            let context = CIContext(options: [.cacheIntermediates: false])
            defer { context.clearCaches() }
            if let destination {
                try context.writePNGRepresentation(of: output, to: destination, format: .RGBA8, colorSpace: colorSpace)
                return nil
            }
            guard let data = context.pngRepresentation(of: output, format: .RGBA8, colorSpace: colorSpace) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return data
        }
        try Task.checkCancellation()
        await progress(1)
        return encoded
    }
}

extension StudioImageModel {
    func referenceRenderSteps(masked: Bool) -> Int {
        self == .stableDiffusion ? (masked ? 28 : 24) : renderSteps
    }

    func applyRenderProfile(to configuration: inout MediaGenerationPipeline.Configuration) {
        // The SDK may fall back to a generic preset when its catalog cannot be loaded offline.
        configuration.width = renderSize
        configuration.height = renderSize
        configuration.steps = renderSteps
        configuration.strength = 1
        configuration.seedMode = .scaleAlike
        configuration.resolutionDependentShift = false
        configuration.hiresFix = false
        configuration.teaCache = false
        configuration.controls = []
        switch self {
        case .stableDiffusion:
            configuration.sampler = .DPMPP2MAYS
            configuration.guidanceScale = 5
            configuration.clipSkip = 1
            configuration.shift = 1
            configuration.speedUpWithGuidanceEmbed = false
        case .fluxKlein:
            configuration.sampler = .dDIMTrailing
            configuration.guidanceScale = 1
            configuration.clipSkip = 2
            configuration.shift = 3
            configuration.speedUpWithGuidanceEmbed = true
            configuration.t5TextEncoder = true
        }
    }
}
