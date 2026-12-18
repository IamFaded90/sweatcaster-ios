import Foundation
import PhoneAgentCore

enum LabImageLimits {
    static let side = 2_304

    static func check(width: Int, height: Int, fileBytes: Int? = nil) throws {
        guard width > 0, height > 0, width <= 16_000, height <= 16_000,
              width * height <= 50_000_000, fileBytes.map({ (1...32 * 1_048_576).contains($0) }) ?? true else {
            throw PhoneAgentError.invalid("Vælg et mindre billede på højst 32 MB og 50 megapixel.")
        }
    }

    static func text(_ lines: [String]) throws -> String {
        var result = ""
        for line in lines {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            guard text.utf8.count + result.utf8.count + (result.isEmpty ? 0 : 1) <= 32_000 else {
                throw PhoneAgentError.invalid("For meget tekst i billedet. Vælg et mindre udsnit.")
            }
            if !result.isEmpty { result += "\n" }
            result += text
        }
        guard !result.isEmpty else {
            throw PhoneAgentError.invalid("Jeg fandt ingen læsbar tekst. Prøv et skarpere foto af teksten.")
        }
        return result
    }
}

#if canImport(UIKit)
import AVFoundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

// Reuse CameraGuideImage's orientation-corrected ImageIO and local Vision path.
// Neither an original image nor a thumbnail is written to app storage.
private enum LabOCR {
    enum Source {
        case camera(UIImage)
        case photo(NSItemProvider)
    }

    static func recognize(_ source: Source) async throws -> String {
        let image: CGImage
        switch source {
        case .camera(let original):
            guard let cg = original.cgImage, original.size.width > 0, original.size.height > 0 else {
                throw PhoneAgentError.invalid("Kamerabilledet kunne ikke åbnes.")
            }
            try LabImageLimits.check(width: cg.width, height: cg.height)
            let scale = min(1, CGFloat(LabImageLimits.side) / max(original.size.width, original.size.height))
            let size = CGSize(width: max(1, original.size.width * scale), height: max(1, original.size.height * scale))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.preferredRange = .standard
            let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                original.draw(in: CGRect(origin: .zero, size: size))
            }
            guard let normalized = rendered.cgImage else { throw PhoneAgentError.invalid("Prøv et andet foto.") }
            image = normalized
        case .photo(let provider):
            image = try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                    continuation.resume(with: Result { try thumbnail(url) })
                }
            }
        }
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        // Preserve names, amounts and identifiers rather than spell-correcting them.
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        try Task.checkCancellation()
        return try LabImageLimits.text((request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }

    private static func thumbnail(_ url: URL?) throws -> CGImage {
        guard let url, url.isFileURL,
              let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let bytes = info.fileSize,
              (1...32 * 1_048_576).contains(bytes),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let w = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let h = properties[kCGImagePropertyPixelHeight as String] as? Int else {
            throw PhoneAgentError.invalid("Fotoet kunne ikke åbnes. Vælg et tilgængeligt billede på højst 32 MB.")
        }
        try LabImageLimits.check(width: w, height: h, fileBytes: bytes)
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: LabImageLimits.side
        ] as CFDictionary) else { throw PhoneAgentError.invalid("Billedformatet kunne ikke åbnes.") }
        return image
    }
}

struct LabImageInput: View {
    let camera: Bool
    let result: (Result<String, Error>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var ready = false
    @State private var source: LabOCR.Source?
    @State private var done = false

    var body: some View {
        Group {
            if let source {
                VStack(spacing: 20) {
                    ProgressView("Læser tekst på iPhone…")
                    Button("Annuller", role: .cancel) { finish(nil) }
                }
                .task {
                    do {
                        let text = try await LabOCR.recognize(source)
                        if !Task.isCancelled { finish(.success(text)) }
                    } catch {
                        guard !Task.isCancelled else { return }
                        finish(.failure((error as? PhoneAgentError) ?? .invalid("Teksten kunne ikke læses. Prøv et andet foto.")))
                    }
                }
            } else if ready {
                LabImagePicker(camera: camera) { selection in
                    if let selection { source = selection } else { finish(nil) }
                }.ignoresSafeArea()
            } else {
                ProgressView()
            }
        }
        .task {
            guard !ready else { return }
            guard camera else { ready = true; return }
            guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                finish(.failure(PhoneAgentError.invalid("Kameraet er ikke tilgængeligt. Vælg et billede fra Fotos.")))
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            if allowed { ready = true }
            else { finish(.failure(PhoneAgentError.invalid("Giv FadedAI Test kameraadgang i Indstillinger, eller vælg et billede fra Fotos."))) }
        }
    }

    private func finish(_ outcome: Result<String, Error>?) {
        guard !done else { return }
        done = true
        dismiss()
        if let outcome { result(outcome) }
    }
}

private struct LabImagePicker: UIViewControllerRepresentable {
    let camera: Bool
    let selected: (LabOCR.Source?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(selected) }
    func makeUIViewController(context: Context) -> UIViewController {
        if camera {
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.mediaTypes = [UTType.image.identifier]
            picker.delegate = context.coordinator
            return picker
        }
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
        let selected: (LabOCR.Source?) -> Void
        init(_ selected: @escaping (LabOCR.Source?) -> Void) { self.selected = selected }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            selected(results.first.map { .photo($0.itemProvider) })
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { selected(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            selected((info[.originalImage] as? UIImage).map { .camera($0) })
        }
    }
}
#endif
