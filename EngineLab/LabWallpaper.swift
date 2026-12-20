import SwiftUI
import PhotosUI
import ImageIO

@MainActor private final class LabBackdropPhoto: ObservableObject {
    static let shared = LabBackdropPhoto()
    private let store = LabWallpaperFile(directory: URL.applicationSupportDirectory.appending(path: "Appearance"))
    @Published private(set) var image: UIImage?
    @Published private(set) var hasPhoto = false

    private init() {
        hasPhoto = store.exists
        if hasPhoto { image = UIImage(contentsOfFile: store.file.path) }
    }

    nonisolated static func downsample(_ data: Data) throws -> Data {
        guard data.count <= 40_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400
              ] as CFDictionary),
              min(image.width, image.height) >= 64,
              let result = UIImage(cgImage: image).jpegData(compressionQuality: 0.88)
        else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }

    func replace(_ data: Data) throws {
        guard let next = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        try store.replace(with: data)
        image = next
        hasPhoto = true
    }

    func remove() throws {
        try store.remove()
        image = nil
        hasPhoto = false
    }
}

struct LabWallpaper: View {
    static let key = "lab.appearance.wallpaper"
    @AppStorage(LabWallpaper.key) private var selection = LabBackdrop.tint.rawValue
    @AppStorage(LabPalette.hueKey) private var hue = LabPalette.plum
    @AppStorage("lab.appearance.shade") private var shade = 0.46
    @ObservedObject private var photo = LabBackdropPhoto.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    var preview: LabBackdrop? = nil

    private var style: LabBackdrop {
        preview ?? LabBackdrop.resolved(selection, hasPhoto: photo.image != nil)
    }

    @ViewBuilder private var artwork: some View {
        if let asset = style.asset {
            Image(asset).resizable().scaledToFill()
        } else if style == .photo, let image = photo.image {
            Image(uiImage: image).resizable().scaledToFill()
        }
    }

    var body: some View {
        let tone = LabBackdrop.degrees(hue) / 360
        LinearGradient(colors: [
            Color(hue: tone, saturation: 0.54, brightness: 0.133),
            Color(hue: tone, saturation: 0.56, brightness: 0.089),
            Color(hue: tone, saturation: 0.48, brightness: 0.116)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
        .overlay {
            if style != .tint {
                GeometryReader { area in
                    artwork.frame(width: area.size.width, height: area.size.height)
                        .overlay(.black.opacity(preview != nil ? 0.12 : max(solid ? 0.78 : style == .photo ? 0.62 : 0.25, min(0.9, shade))))
                }.clipped()
            }
        }
        .animation(reduced ? nil : .easeInOut(duration: 0.28), value: style)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LabWallpaperControls: View {
    var compact = false
    @State private var allColors = false
    @Environment(\.layoutDirection) private var direction
    @AppStorage(LabWallpaper.key) private var selection = LabBackdrop.tint.rawValue
    @AppStorage(LabPalette.hueKey) private var hue = LabPalette.plum
    @AppStorage("lab.appearance.shade") private var shade = 0.46
    @ObservedObject private var photo = LabBackdropPhoto.shared
    @State private var picked: PhotosPickerItem?
    @State private var loading = false
    @State private var error: String?
    @State private var confirmRemoval = false
    @State private var confirmReplace = false
    @State private var showPhotos = false
    private var choice: LabBackdrop { LabBackdrop.resolved(selection, hasPhoto: photo.image != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Temafarve").font(.headline)
                Spacer()
                Button("Gendan blomme") {
                    hue = LabPalette.plum
                    selection = LabBackdrop.tint.rawValue
                }.font(.footnote).buttonStyle(.borderless)
            }
            colorStrip
            if compact {
                if LabBackdrop.warmPosition(hue) != nil {
                    Button(allColors ? "Vis de varme farver" : "Vis alle farver") {
                        allColors.toggle()
                    }.font(.subheadline).buttonStyle(.borderless)
                }
                DisclosureGroup("Baggrund · " + choice.title) { backgroundOptions.padding(.top, 12) }
            } else {
                Text("Baggrund").font(.headline)
                backgroundOptions
            }
        }
    }

    private var colorStrip: some View {
        let start = LabBackdrop.warmPosition(hue)
        let warm = compact && !allColors && start != nil
        let bounds = warm ? LabBackdrop.studioRange : 0.0...360.0
        let length = bounds.upperBound - bounds.lowerBound
        let value = warm ? (start ?? bounds.lowerBound) : LabBackdrop.degrees(hue)
        let fraction = CGFloat((value - bounds.lowerBound) / length)
        let stops = (0...24).map { index -> Color in
            let t = Double(index) / 24
            let angle = LabBackdrop.hue(at: bounds.lowerBound + t * length)
            return Color(hue: angle / 360, saturation: 0.76, brightness: warm ? 0.38 + 0.62 * t : 0.94)
        }
        return Slider(value: Binding(get: {
            warm ? (LabBackdrop.warmPosition(hue) ?? bounds.lowerBound) : LabBackdrop.degrees(hue)
        }, set: {
            hue = LabBackdrop.hue(at: $0)
            selection = LabBackdrop.tint.rawValue
        }), in: bounds, step: 1) { Text("Baggrundsfarve") }
        .frame(minHeight: 44)
        .tint(.clear)
        .accessibilityValue("\(Int(LabBackdrop.degrees(hue))) grader")
        .overlay {
            GeometryReader { area in
                let center = 16 + max(0, area.size.width - 32) * (direction == .rightToLeft ? (1 - fraction) : fraction)
                Capsule()
                    .fill(LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 24)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.34)) }
                    .frame(height: area.size.height)
                Circle()
                    .fill(Color(hue: LabBackdrop.degrees(hue) / 360, saturation: 0.68, brightness: warm ? 0.56 : 0.86))
                    .overlay { Circle().strokeBorder(.white, lineWidth: 4) }
                    .frame(width: 32, height: 32)
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                    .position(x: center, y: area.size.height / 2)
            }.accessibilityHidden(true).allowsHitTesting(false)
        }
    }

    private var backgroundOptions: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 9)], spacing: 12) {
                ForEach(LabBackdrop.allCases, id: \.self) { style in
                    if style != .photo || photo.image != nil {
                        Button { selection = style.rawValue } label: {
                            VStack(spacing: 5) {
                                LabWallpaper(preview: style).frame(height: 78)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14).strokeBorder(
                                            choice == style ? Color.mint : Color.white.opacity(0.3),
                                            lineWidth: choice == style ? 2 : 1)
                                    }
                                    .overlay(alignment: .bottomTrailing) {
                                        if choice == style {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(.black, .mint).padding(6)
                                        }
                                    }
                                Text(style.title).font(.caption)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                         .accessibilityLabel(style.title)
                         .accessibilityAddTraits(choice == style ? .isSelected : [])
                    }
                }
            }.disabled(loading)
            if choice != .tint {
                let minimum = choice == .photo ? 0.62 : 0.25
                Slider(value: Binding(get: { max(minimum, min(shade, 0.9)) }, set: { shade = $0 }),
                       in: minimum...0.9) { Text("Dæmp baggrund") }
                    minimumValueLabel: { Image(systemName: "sun.max") }
                    maximumValueLabel: { Image(systemName: "moon.fill") }
                    .tint(.mint).accessibilityLabel("Dæmp baggrund")
                    .accessibilityValue(max(minimum, shade).formatted(.percent.precision(.fractionLength(0))))
            }
            if loading { ProgressView("Klargør billedet…") }
            Button {
                if photo.hasPhoto { confirmReplace = true } else { showPhotos = true }
            } label: {
                Label(photo.hasPhoto ? "Skift eget foto" : "Vælg fra Fotos", systemImage: "photo.on.rectangle")
            }.buttonStyle(.borderless).disabled(loading)
            if photo.hasPhoto {
                Button("Slet appens kopi", systemImage: "trash", role: .destructive) {
                    confirmRemoval = true
                }.buttonStyle(.borderless).disabled(loading)
            }
            Text("Gælder alle bots på denne iPhone. Baggrunden gemmes med det samme.").font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
        }
        .photosPicker(isPresented: $showPhotos, selection: $picked, matching: .images)
        .confirmationDialog("Erstat appens kopi? Originalen i Fotos bevares.", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Vælg nyt foto") { showPhotos = true }
            Button("Annuller", role: .cancel) {}
        }
        .alert("Slet eget baggrundsfoto?", isPresented: $confirmRemoval) {
            Button("Slet appens kopi", role: .destructive) {
                do {
                    try photo.remove()
                    error = nil
                    if selection == LabBackdrop.photo.rawValue { selection = LabBackdrop.tint.rawValue }
                } catch { self.error = "Kopien kunne ikke slettes. Prøv igen." }
            }
            Button("Annuller", role: .cancel) {}
        } message: { Text("Kun baggrundskopien i FadedAI Test slettes. Originalen i Fotos bevares.") }
        .task(id: picked) {
            guard let item = picked else { return }
            loading = true
            error = nil
            defer { if picked == item { loading = false; picked = nil } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
                try Task.checkCancellation()
                let jpeg = try await Task.detached(priority: .userInitiated) { try LabBackdropPhoto.downsample(data) }.value
                try Task.checkCancellation()
                guard picked == item else { return }
                try photo.replace(jpeg)
                selection = LabBackdrop.photo.rawValue
            } catch {
                if !Task.isCancelled { self.error = "Vælg et gyldigt billede på højst 40 MB. Den tidligere baggrund er bevaret." }
            }
        }
    }
}
