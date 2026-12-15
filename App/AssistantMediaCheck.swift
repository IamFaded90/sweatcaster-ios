import AVFoundation
import ImageIO
import UIKit

enum AssistantMediaCheck {
    static func image(at url: URL) throws {
        try inspect(CGImageSourceCreateWithURL(url as CFURL, nil))
    }
    static func image(bytes: Data) throws {
        try inspect(CGImageSourceCreateWithData(bytes as CFData, nil))
    }
    private static func inspect(_ input: CGImageSource?) throws {
        guard let source = input, CGImageSourceGetCount(source) > 0,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int
        else { throw PhoneModelError.emptyResponse }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let header = AssistantResultCheck.image(width: w, height: h, complete: CGImageSourceGetStatus(source) == .statusComplete, preview: true)
        guard header.accepted else { throw AssistantResultCheck.Failure(report: header) }
        let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        let report = AssistantResultCheck.image(width: w, height: h, complete: CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
                                                preview: preview != nil)
        guard report.accepted else { throw AssistantResultCheck.Failure(report: report) }
    }
    @discardableResult static func media(at url: URL, video: Bool = false, expectedDuration: Double? = nil) async throws -> AssistantResultCheck.Report {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: video ? .video : .audio)
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let report = AssistantResultCheck.media(bytes: bytes, duration: duration, expectedDuration: expectedDuration, hasTrack: !tracks.isEmpty)
        guard report.accepted else { throw AssistantResultCheck.Failure(report: report) }
        try Task.checkCancellation()
        guard !video else { return report }
        let levels = try await AssistantAudioAnalysis.read(url)
        try Task.checkCancellation()
        let issue = levels.deliveryIssue(expectedSeconds: duration)
        let checked = AssistantResultCheck.Report(findings: report.findings + [
            .init(title: "Målt lydsignal", passed: issue == nil, evidence: issue ?? levels.levelNote)
        ])
        guard checked.accepted else { throw AssistantResultCheck.Failure(report: checked) }
        return checked
    }
    static func saveSong(_ data: Data, job: SongJob) async throws -> MusicTrack {
        guard (45...70_000_000).contains(data.count), data.prefix(4) == Data("RIFF".utf8),
              data[8..<12] == Data("WAVE".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("checked-song-" + UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .atomic)
        try await media(at: temporary, expectedDuration: job.seconds)
        let library = SongLibrary()
        if let existing = library.localURL(SongLibrary.trackID(job.id)) {
            guard try Data(contentsOf: existing, options: .mappedIfSafe) == data else { throw CocoaError(.fileWriteFileExists) }
            return .init(id: SongLibrary.trackID(job.id), title: job.title, artist: "Skabt i FadedAI", duration: job.seconds)
        }
        return try library.save(data, job: job)
    }
}
