import AVFoundation
import UIKit

@MainActor enum AssistantVisualReview {
    static func image(_ after: Data, before: Data? = nil, instruction: String, api: LiveAPI?) async -> String {
        do {
            var panels: [(String, UIImage)] = []
            if let before, let image = UIImage(data: before) { panels.append(("Før", image)) }
            guard let image = UIImage(data: after) else { throw CocoaError(.fileReadCorruptFile) }
            panels.append(("Efter", image))
            return try await inspect(panels, instruction: instruction, scope: before == nil ? "Ét resultatbillede" : "Før og efter", api: api)
        } catch { return Task.isCancelled ? "Visuel kontrol blev stoppet." : "Visuel kontrol ikke udført: en billedmodel var ikke klar eller kunne ikke levere en vurdering. Resultatet er bevaret." }
    }
    static func video(_ url: URL, instruction: String, api: LiveAPI?) async -> String {
        do {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 512, height: 512)
            defer { generator.cancelAllCGImageGeneration() }
            var panels: [(String, UIImage)] = []
            for fraction in [0.15, 0.5, 0.85] {
                try Task.checkCancellation()
                let result = try await generator.image(at: CMTime(seconds: duration * fraction, preferredTimescale: 600))
                panels.append((String(format: "%.1f sek.", result.actualTime.seconds), UIImage(cgImage: result.image)))
            }
            return try await inspect(panels, instruction: instruction, scope: "Tre stikprøver; lyd og sammenhængende bevægelse er ikke vurderet", api: api)
        } catch { return Task.isCancelled ? "Visuel kontrol blev stoppet." : "Videoens billedprøver kunne ikke vurderes. Det eksporterede klip er bevaret." }
    }
    private static func inspect(_ panels: [(String, UIImage)], instruction: String, scope: String, api: LiveAPI?) async throws -> String {
        try Task.checkCancellation()
        // Do not treat OCR labels as a successful image-model review.
        guard api != nil || PhoneModels.preferredVisionModel(preferred: nil) != nil else { throw PhoneModelError.unavailable }
        let columns = panels.count == 1 ? 1 : 2
        let rows = (panels.count + columns - 1) / columns
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let size = CGSize(width: CGFloat(columns * 420), height: CGFloat(rows * 448))
        let canvas = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(origin: .zero, size: size))
            for (index, panel) in panels.enumerated() {
                let x = CGFloat(index % columns * 420), y = CGFloat(index / columns * 448)
                (panel.0 as NSString).draw(at: CGPoint(x: x + 12, y: y + 4), withAttributes: [.font: UIFont.systemFont(ofSize: 18), .foregroundColor: UIColor.black])
                let scale = min(400 / panel.1.size.width, 400 / panel.1.size.height)
                let size = CGSize(width: panel.1.size.width * scale, height: panel.1.size.height * scale)
                panel.1.draw(in: CGRect(x: x + (420 - size.width) / 2, y: y + 32 + (400 - size.height) / 2, width: size.width, height: size.height))
            }
        }
        guard let data = canvas.jpegData(compressionQuality: 0.8), data.count <= 1_000_000 else { throw APIError.input }
        let request = AssistantVisualReport.rules + "\nKrav som JSON-streng: " +
            String(decoding: try JSONEncoder().encode(String(instruction.prefix(700))), as: UTF8.self)
        let result = try await AgentChatPhotoReply.answer(data, question: request, agent: "Resultatkontrol", language: "da-DK", pc: api)
        guard result.model != "Billedtekst" else { throw PhoneModelError.unavailable }
        try Task.checkCancellation()
        return try AssistantVisualReport.decode(result.text).receipt(model: result.model, scope: scope)
    }
    static func selected(_ context: AssistantWorkingContext?, instruction: String, api: LiveAPI?) async throws -> String {
        guard let context, !context.privateContent else { throw AssistantJobError.message("Vælg et almindeligt billede eller klip først.") }
        switch context.kind {
        case .image:
            let selected = try ChatImageSelection.saved(String(context.id.dropFirst(6)))
            return await image(selected.bytes, instruction: instruction, api: api)
        case .clip:
            guard let id = UUID(uuidString: String(context.id.dropFirst(5))),
                  let clip = try await GamingClipStorage.shared.load().first(where: { $0.id == id }) else { throw GamingClipError.selection }
            return await video(GamingClipStorage.shared.playback(clip), instruction: instruction, api: api)
        default: throw AssistantJobError.message("Vælg et billede eller klip til den visuelle kontrol.")
        }
    }
}
