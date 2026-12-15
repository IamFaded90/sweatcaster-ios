import AVFAudio
import Foundation

enum AssistantAudioAnalysis {
    static func read(_ url: URL, maximumSeconds: Double = 180, startSeconds: Double = 0,
                     detectCuts: Bool = false) async throws -> AssistantAudioMetrics {
        guard maximumSeconds.isFinite, (0.25...180).contains(maximumSeconds),
              startSeconds.isFinite, startSeconds >= 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let work = Task.detached(priority: .userInitiated) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let format = file.processingFormat
            guard format.sampleRate.isFinite, (8_000...192_000).contains(format.sampleRate),
                  (1...8).contains(format.channelCount) else { throw CocoaError(.fileReadCorruptFile) }
            let hop = AVAudioFrameCount(format.sampleRate / 100)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: hop) else { throw CocoaError(.fileReadCorruptFile) }
            guard startSeconds < Double(file.length) / format.sampleRate else { throw CocoaError(.fileReadCorruptFile) }
            let start = AVAudioFramePosition(startSeconds * format.sampleRate)
            if start > 0 { file.framePosition = start }
            let limit = start + min(file.length - start, AVAudioFramePosition(format.sampleRate * maximumSeconds))
            var envelope: [Double] = [], peak = 0.0, clipped = 0, samples = 0
            while file.framePosition < limit {
                try Task.checkCancellation()
                try file.read(into: buffer, frameCount: min(hop, AVAudioFrameCount(limit - file.framePosition)))
                guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
                var squared = 0.0
                for channel in 0..<Int(format.channelCount) {
                    for frame in 0..<Int(buffer.frameLength) {
                        let value = Double(channels[channel][frame])
                        guard value.isFinite else { throw CocoaError(.fileReadCorruptFile) }
                        peak = max(peak, abs(value)); if abs(value) >= 0.999 { clipped += 1 }
                        squared += value * value; samples += 1
                    }
                }
                envelope.append(sqrt(squared / Double(Int(buffer.frameLength) * Int(format.channelCount))))
            }
            let hopSeconds = Double(hop) / format.sampleRate
            var metrics = try AssistantAudioMetrics.measure(envelope: envelope, hopSeconds: hopSeconds,
                                                            peak: peak, clipped: clipped, samples: samples)
            if detectCuts { metrics.attacks = AssistantAudioMetrics.cutPoints(envelope: envelope, hop: hopSeconds) }
            return metrics
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
    @MainActor static func selected(_ context: AssistantWorkingContext?, api: LiveAPI?) async throws -> AssistantAudioMetrics {
        guard let context, !context.privateContent, context.kind == .song else { throw AssistantJobError.message("Vælg en sang eller lydreference først.") }
        if let id = UUID(uuidString: String(context.id.dropFirst(5))) {
            if let url = SongLibrary().localURL(SongLibrary.trackID(id)) { return try await read(url) }
            if context.id == SongStudioSession.shared.assistantContext.id, let url = SongStudioSession.shared.phoneMusicURL { return try await read(url) }
            if !SongStudioSession.shared.onPhone, let api { return try await api.analyzeSong(id) }
        }
        throw AssistantJobError.message("Selve lydfilen er ikke tilgængelig. Et favoritnavn er ikke nok til at måle lyd.")
    }
}

extension LiveAPI {
    func analyzeSong(_ id: UUID) async throws -> AssistantAudioMetrics {
        try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased() + "/analysis", timeout: 90)
    }
}

extension SongStudioSession {
    func compareAudio(original: SongJob, result: SongJob, api: LiveAPI?) {
        guard !busy else { return }
        let compareOnPhone = onPhone
        busy = true; notice = "Måler original og ny version…"
        task = Task {
            defer { busy = false; task = nil }
            do {
                func measure(_ job: SongJob) async throws -> AssistantAudioMetrics {
                    if let url = SongLibrary().localURL(SongLibrary.trackID(job.id)) { return try await AssistantAudioAnalysis.read(url) }
                    if !compareOnPhone, let api { return try await api.analyzeSong(job.id) }
                    throw AssistantJobError.message("Hent begge lydfiler først for at sammenligne på iPhone.")
                }
                let before = try await measure(original)
                let after = try await measure(result)
                try Task.checkCancellation()
                notice = after.compare(to: before) + "\nOriginal: " + before.summary + "\nNy: " + after.summary
            } catch { notice = Task.isCancelled ? "Målingen er stoppet." : error.localizedDescription }
        }
    }
}
