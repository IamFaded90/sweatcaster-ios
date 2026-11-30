import AVFoundation
import UIKit

enum AssistantMediaCheck {
    static func image(at url: URL) throws {
        guard let image = UIImage(contentsOfFile: url.path), image.size.width > 0, image.size.height > 0,
              image.cgImage != nil else { throw PhoneModelError.emptyResponse }
    }
    @discardableResult static func media(at url: URL, video: Bool = false, expectedDuration: Double? = nil) async throws -> AssistantResultCheck.Report {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: video ? .video : .audio)
        let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let report = AssistantResultCheck.media(bytes: bytes, duration: duration, expectedDuration: expectedDuration, hasTrack: !tracks.isEmpty)
        guard report.accepted else { throw AssistantResultCheck.Failure(report: report) }
        try Task.checkCancellation()
        return report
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
