// Owns video selection, persistence, submission, and job status.
import Foundation

struct PCStudioVideoCatalog: Decodable {
    struct Mode: Decodable, Identifiable {
        let id, title: String
        let photos: Int
        let ready: Bool
        let missing: [String]
        let quickPreview: Bool?
        struct Sampling: Decodable {
            let steps: Int
            let cfg: Double
            let adjustable: Bool
        }
        var sampling: Sampling? = nil
    }
    let modes: [Mode]
    let lastJob, message: String?
    var customAspect: Bool? = nil
}

struct PCStudioVideoJob: Decodable {
    enum State: String, Decodable { case working, ready, failed }
    let id, mode: String
    let state: State
    let createdAt: Double?
    let phase, message: String?
    let seconds: Double?
    let stage: String?
    let step, steps: Int?
    var seed: UInt64? = nil
    var renderSteps: Int? = nil
    var cfg: Double? = nil

    var statusTitle: String {
        switch state {
        case .working:
            if phase == "rendering" {
                switch stage {
                case "loading": return "Indlæser videomodeller"
                case "conditioning": return "Forbereder tekst og billeder"
                case "sampling":
                    if let progress = samplingProgress { return "Genererer video · trin \(progress.step) af \(progress.total)" }
                    return "Genererer videobilleder"
                case "decoding": return "Fremkalder videobilleder"
                case "encoding": return "Gemmer videoen"
                default: break
                }
            }
            switch phase {
            case "stopping": return "Annullerer video…"
            case "queued": return "Venter på PC’en"
            case "preparing": return "Klargør videomodellen"
            case "rendering": return "Genererer video"
            case "validating": return "Kontrollerer videofilen"
            default: return "PC’en arbejder på videoen"
            }
        case .ready: return "Din video er klar"
        case .failed: return phase == "cancelled" ? "Videoen er annulleret" : "Videoen blev afbrudt"
        }
    }

    var samplingProgress: (step: Int, total: Int)? {
        guard state == .working, phase == "rendering", stage == "sampling",
              let step, let steps, (1...1_000).contains(steps), (0...steps).contains(step) else { return nil }
        return (step, steps)
    }

    var verifiedSeconds: Double? {
        seconds.flatMap { $0.isFinite && (0.25...60).contains($0) ? $0 : nil }
    }
}

struct PCStudioVideoInput: Encodable {
    let id, mode, prompt: String
    let photos: [Data]
    let preview: Bool?
    var aspect: String? = nil
    var seed: UInt64? = nil
    var steps: Int? = nil
    var cfg: Double? = nil
}

enum PCVideoPromptDraft {
    static let instructions = """
    Rewrite a short video brief for a text-to-video model. Return only JSON with a single "description" string.
    Write a clear English shot description, up to 700 characters. Preserve the subject, identity, object count,
    action, environment, style, text, camera constraints and exclusions the user actually gave. Do not invent
    names, objects, locations, actions, dialogue or camera moves. One continuous shot, when the user describes
    one action. If two photos are supplied, describe the requested motion between the references without
    inventing the contents of either photo. Keep explicit cuts if the user requests them. Do not include an
    explanation, headings, links, markdown, file paths or generation settings.
    """

    static func refinement(_ response: String) -> String? {
        guard response.utf8.count <= 4_096,
              let value = try? JSONSerialization.jsonObject(with: ModelJSON.payload(response)) as? [String: String],
              value.count == 1, let text = value["description"] else { return nil }
        let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...1_000).contains(draft.count), !draft.contains("://"), !draft.utf8.contains(0) else { return nil }
        return draft
    }
}

/// Camera choices for the video studio. A preset is only positive prompt
/// wording (the Runway pattern: one move, stated positively). It never
/// becomes an engine parameter, and the picker must say so. Selecting a
/// preset rewrites the prompt text itself, so what the user sees in the
/// field is exactly what is sent to the model.
enum StudioCameraPreset: String, CaseIterable, Identifiable, Sendable {
    case still, slowZoomIn, pan, followSubject, handheld

    var id: String { rawValue }

    var title: String {
        switch self {
        case .still: "Stille kamera"
        case .slowZoomIn: "Langsom zoom ind"
        case .pan: "Panorér"
        case .followSubject: "Følg motivet"
        case .handheld: "Håndholdt"
        }
    }

    var systemImage: String {
        switch self {
        case .still: "video"
        case .slowZoomIn: "plus.magnifyingglass"
        case .pan: "arrow.left.and.right"
        case .followSubject: "figure.walk"
        case .handheld: "hand.raised"
        }
    }

    /// The only thing a preset sends: one positive camera phrase.
    var promptPhrase: String {
        switch self {
        case .still: "static locked-off camera, no camera movement"
        case .slowZoomIn: "slow smooth zoom in"
        case .pan: "slow smooth camera pan from left to right"
        case .followSubject: "camera smoothly follows the subject"
        case .handheld: "natural handheld camera movement"
        }
    }

    /// The preset in the only form `applying(to:)` ever writes into a
    /// prompt: a standalone sentence (capitalised phrase + full stop).
    /// Detection and removal deliberately match ONLY this sentence form.
    /// Free prose that merely uses the same words mid-sentence is the
    /// user's own text: an earlier version matched the bare phrase
    /// anywhere, so tapping a camera chip could delete words out of a
    /// sentence the user wrote by hand (self-review, Runde 05).
    var sentence: String {
        promptPhrase.prefix(1).uppercased() + promptPhrase.dropFirst() + "."
    }

    /// The range of this preset's standalone sentence in `text`, if any:
    /// bounded by the start/end of the prompt or by spaces on both sides.
    func sentenceRange(in text: String) -> Range<String.Index>? {
        var searchRange = text.startIndex..<text.endIndex
        while let range = text.range(of: sentence, options: .caseInsensitive, range: searchRange) {
            let beforeOK = range.lowerBound == text.startIndex
                || text[text.index(before: range.lowerBound)] == " "
            let afterOK = range.upperBound == text.endIndex || text[range.upperBound] == " "
            if beforeOK && afterOK { return range }
            searchRange = range.upperBound..<text.endIndex
        }
        return nil
    }

    static func detected(in prompt: String) -> StudioCameraPreset? {
        allCases.first { $0.sentenceRange(in: prompt) != nil }
    }

    /// Removes every preset sentence, whichever preset added it, so
    /// switching presets never stacks two camera moves in one prompt.
    /// Only standalone preset sentences are removed; the user's own
    /// sentences are never rewritten.
    static func removingCameraPhrases(from prompt: String) -> String {
        var text = prompt
        for preset in allCases {
            while let range = preset.sentenceRange(in: text) {
                var removal = range
                if removal.lowerBound != text.startIndex,
                   text[text.index(before: removal.lowerBound)] == " " {
                    removal = text.index(before: removal.lowerBound)..<removal.upperBound
                } else if removal.upperBound != text.endIndex, text[removal.upperBound] == " " {
                    removal = removal.lowerBound..<text.index(after: removal.upperBound)
                }
                text.removeSubrange(removal)
            }
        }
        var cleaned = text
        while cleaned.contains("  ") { cleaned = cleaned.replacingOccurrences(of: "  ", with: " ") }
        cleaned = cleaned.replacingOccurrences(of: " .", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix(",") { cleaned.removeLast() }
        if cleaned == "." { cleaned = "" }
        if cleaned.hasPrefix(". ") { cleaned = String(cleaned.dropFirst(2)) }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The prompt with this preset as its single camera sentence. Any
    /// preset sentence already present is removed first.
    func applying(to prompt: String) -> String {
        let base = Self.removingCameraPhrases(from: prompt)
        guard !base.isEmpty else { return sentence }
        let core = base.hasSuffix(".") || base.hasSuffix("!") || base.hasSuffix("?")
            ? base : base + "."
        return core + " " + sentence
    }
}

struct PCStudioVideoReceipt: Codable, Equatable {
    let id: UUID
    let prompt: String
    let started: Date
    var preview: Bool? = nil
    var accepted = false

    var wireID: String { id.uuidString.lowercased() }

    struct Store {
        var root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FadedAI/StudioVideoReceipts", isDirectory: true)

        func read(for target: String) throws -> PCStudioVideoReceipt? {
            do {
                let result = try storage.read(PCStudioVideoReceipt.self, from: location(target))
                guard (1...1_000).contains(result.prompt.count), result.started.timeIntervalSince1970.isFinite else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return result
            } catch let error where LocalFileStore.isMissing(error) { return nil }
        }

        func begin(_ receipt: PCStudioVideoReceipt, for target: String) throws {
            if let prior = try read(for: target) {
                if prior.id == receipt.id {
                    guard prior.prompt == receipt.prompt, prior.started == receipt.started, prior.preview == receipt.preview else {
                        throw APIError.storage
                    }
                    return
                }
                guard prior.accepted else { throw APIError.storage }
            }
            try storage.write(receipt, to: location(target))
        }

        func confirm(_ receipt: PCStudioVideoReceipt, for target: String) throws {
            guard var updated = try read(for: target), updated.id == receipt.id else { return }
            updated.accepted = true
            try storage.write(updated, to: location(target))
        }

        func remove(_ receipt: PCStudioVideoReceipt, for target: String) throws {
            guard try read(for: target)?.id == receipt.id else { return }
            try storage.delete(location(target))
        }

        private var storage: LocalFileStore { .init(root: root, maximumBytes: 16_384) }
        private func location(_ target: String) throws -> URL {
            guard target.utf8.count == 64, target.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            return root.appending(path: target + ".json", directoryHint: .notDirectory)
        }
    }
}

struct SavedVideoClip: Codable, Sendable {
    let clip: Clip
    let folderID: String?
}

struct VideoStudioState: Codable {
    var folderID: String?
    var mood: Mood?
    var clips: [SavedVideoClip] = []
    var outbox: [VideoOutboxItem] = []
}

extension Model {
    var hasActive: Bool { jobs.contains { $0.status.active } }
    var blocked: Bool {
        let missing = capabilities?.missingRequired ?? []
        return missing.contains { options.commentary != false || $0.name == "ffmpeg" || $0.name == "ffprobe" }
    }
    var canSubmit: Bool {
        connected && !busy && !refreshing && !checkingVideoOutbox && !requiresVideoReview && !blocked && !selected.isEmpty && options.roi.valid &&
            selected.count <= (capabilities?.limit ?? 0)
    }

    var lastVideoFolder: String? { videoStudio.folderID }
    var lastVideoMood: Mood? { videoStudio.mood }
    private var videoStateFile: URL? {
        guard !isDemo, let server = try? Server(address) else { return nil }
        return videoStateDirectory.appending(path: server.address + ".json", directoryHint: .notDirectory)
    }

    var savedVideoClips: [SavedVideoClip] {
        clips.filter { selected.contains($0.id) }.map { SavedVideoClip(clip: $0, folderID: clipFolderIDs[$0.id]) }
    }

    func restoreVideoStudio() {
        videoStudio = VideoStudioState()
        clipFolderIDs = [:]
        videoStateReadable = true
        videoStorageNotice = nil
        videoOutboxNotice = nil
        guard let file = videoStateFile else { return }
        do {
            let store = LocalFileStore(root: videoStateDirectory, maximumBytes: 512_000)
            videoStudio = try store.read(VideoStudioState.self, from: file)
            var seen = Set<String>()
            let draft = videoStudio.clips.filter { validWireID($0.clip.id) && seen.insert($0.clip.id).inserted }.prefix(10)
            clips = draft.map(\.clip)
            selected = Set(clips.map(\.id))
            for clip in draft { clipFolderIDs[clip.clip.id] = clip.folderID }
            uncertain = uncertain || videoStudio.outbox.contains { $0.state == .attempted }
        } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            return
        } catch {
            AppDiagnostics.record(error)
            videoStateReadable = false
            videoStorageNotice = "Den lokale videokladde kunne ikke læses. Gemte køjobs sendes ikke."
        }
    }

    @discardableResult func saveVideoStudio(_ updated: VideoStudioState) -> Bool {
        guard let file = videoStateFile, videoStateReadable else { return false }
        do {
            let data = try JSONEncoder().encode(updated)
            guard data.count <= 512_000 else { throw APIError.storage }
            let resolved = try LocalFileStore.safeWriteURL(file, within: videoStateDirectory)
            try LocalFileStore.writeBytes(data, to: file, within: videoStateDirectory)
            var folder = resolved.deletingLastPathComponent()
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
            videoStudio = updated
            videoStorageNotice = nil
            return true
        } catch {
            AppDiagnostics.record(error)
            videoStorageNotice = "Videokladden kunne ikke gemmes på telefonen."
            return false
        }
    }

    private func saveVideoSelection() {
        var updated = videoStudio
        updated.clips = savedVideoClips
        saveVideoStudio(updated)
    }

    func rememberVideoFolder(_ folderID: String) {
        guard folderID != videoStudio.folderID else { return }
        var updated = videoStudio
        updated.folderID = folderID
        saveVideoStudio(updated)
    }

    func rememberVideoMood(_ mood: Mood) {
        guard mood != videoStudio.mood else { return }
        var updated = videoStudio
        updated.mood = mood
        saveVideoStudio(updated)
    }

    func toggle(_ clip: Clip) {
        guard !busy else { return }
        if selected.remove(clip.id) != nil { saveVideoSelection(); return }
        guard selected.count < (capabilities?.limit ?? 0) else { return }
        includeFolderClips([clip])
        selected.insert(clip.id)
        saveVideoSelection()
    }

    func select(_ clips: [Clip]) {
        guard !busy else { return }
        let limit = capabilities?.limit ?? 0
        var added: [Clip] = []
        for clip in clips where selected.count < limit {
            if selected.insert(clip.id).inserted { added.append(clip) }
        }
        includeFolderClips(added)
        if !added.isEmpty { saveVideoSelection() }
    }

    func clearSelection() {
        guard !busy else { return }
        selected.removeAll()
        saveVideoSelection()
    }

    func includeFolderClips(_ additional: [Clip], folderID: String? = nil) {
        var known = Set(clips.map(\.id))
        clips.append(contentsOf: additional.filter { known.insert($0.id).inserted })
        if let folderID {
            for clip in additional where !selected.contains(clip.id) || clipFolderIDs[clip.id] == nil {
                clipFolderIDs[clip.id] = folderID
            }
        }
    }

    @discardableResult func submit(_ mood: Mood) async -> Bool {
        guard canSubmit, let capabilities, capabilities.moods.contains(mood), cancelling.isEmpty else { return false }
        let batch = Batch(clip_ids: clips.filter { selected.contains($0.id) }.map(\.id), mood: mood, options: options)
        return await submit(batch, clearSelection: true, limit: capabilities.limit)
    }

    func canRetry(_ job: Job) -> Bool {
        job.status == .failed && connected && !busy && !refreshing && !checkingVideoOutbox && !requiresVideoReview && !blocked &&
            cancelling.isEmpty && options.roi.valid && validWireID(job.clip_id) &&
            capabilities?.moods.contains(job.mood) == true
    }

    func retry(_ job: Job) async {
        guard canRetry(job), let capabilities else { return }
        _ = await submit(Batch(clip_ids: [job.clip_id], mood: job.mood, options: options),
                         clearSelection: false, limit: capabilities.limit)
    }

    func submit(_ batch: Batch, clearSelection: Bool, limit: Int, queuedID: UUID? = nil) async -> Bool {
        busy = true
        revision += 1
        error = nil
        var startedPOST = false
        defer { busy = false }
        do {
            try Task.checkCancellation()
            try batch.validate(limit: limit)
            if let pendingKey { defaults.set(true, forKey: pendingKey) }
            startedPOST = true
            let received = try await api.submit(batch).jobs
            guard received.count == batch.clip_ids.count,
                  Set(received.map(\.id)).count == received.count,
                  received.map(\.clip_id) == batch.clip_ids,
                  received.allSatisfy({ $0.mood == batch.mood }) else { throw APIError.malformed }
            merge(received)
            if clearSelection { selected = []; saveVideoSelection() }
            if let queuedID, !updateQueuedVideo(queuedID, state: nil) { uncertain = true }
            else { clearPending() }
            return true
        } catch is CancellationError {
            // Leave a durable pending marker intact if an attempt had already started.
            if !isDemo && (startedPOST || queuedID != nil) { cancelledVideoAttempt = true }
            return false
        } catch {
            AppDiagnostics.record(error)
            if case .transport(let code)? = error as? APIError, code == URLError.cancelled.rawValue {
                // A started POST keeps its durable marker and is never automatically repeated.
                if !isDemo && startedPOST { cancelledVideoAttempt = true }
                return false
            }
            if (error as? APIError)?.ambiguous ?? true {
                uncertain = true
                // Never repeat POST. Load the authoritative list; user reviews before another submission.
                do { replaceJobs(try await api.jobs().jobs) } catch { AppDiagnostics.record(error); report(error) }
            } else if let queuedID, !updateQueuedVideo(queuedID, state: .rejected, message: (error as? APIError)?.title) {
                uncertain = true
            } else { clearPending() }
            report(error)
            return false
        }
    }

    func acknowledgeAfterReview() async {
        guard requiresVideoReview, !busy, !refreshing, cancelling.isEmpty else { return }
        busy = true
        revision += 1
        defer { busy = false }
        do {
            replaceJobs(try await api.jobs().jobs)
            let attempted = videoOutbox.filter { $0.state == .attempted }
            if attempted.isEmpty { selected = []; saveVideoSelection() }
            for item in attempted where !updateQueuedVideo(item.id, state: nil) { return }
            clearPending()
            error = nil
        } catch { AppDiagnostics.record(error); report(error) }
    }

    private func clearPending() {
        if let pendingKey { defaults.removeObject(forKey: pendingKey) }
        uncertain = false
        cancelledVideoAttempt = false
    }

    func poll() async {
        guard hasActive, !busy, !refreshing, cancelling.isEmpty else { return }
        let snapshot = revision
        do {
            let result = try await api.jobs()
            guard snapshot == revision, !busy, !refreshing, cancelling.isEmpty, !Task.isCancelled else { return }
            replaceJobs(result.jobs)
            if !connected {
                connected = true
                error = nil
            }
        } catch {
            AppDiagnostics.record(error)
            if snapshot == revision, !busy, !refreshing, !Task.isCancelled {
                connected = false
                latencyMs = nil
                report(error)
                if !isDemo { await tryAlternateProfile(after: activeProfile) }
            }
        }
    }

    func cancel(_ job: Job) async {
        guard !busy, !refreshing, job.status.active, capabilities?.features.cancel == true,
              !waitingForStop.contains(job.id),
              cancelling.insert(job.id).inserted else { return }
        revision += 1
        defer { cancelling.remove(job.id) }
        error = nil
        do {
            let updated = try await api.cancel(job.id)
            guard updated.id == job.id else { throw APIError.malformed }
            merge([updated])
            if updated.status.active { waitingForStop.insert(updated.id) }
        } catch { AppDiagnostics.record(error); report(error) }
    }

    func video(_ job: Job) async -> URL? {
        guard job.status == .completed, !mediaLoading else { return nil }
        mediaLoading = true
        defer { mediaLoading = false }
        error = nil
        do { return try await api.video(job) }
        catch APIError.http(404, _) {
            unavailableVideoIDs.insert(job.id)
            return nil
        }
        catch { AppDiagnostics.record(error); report(error); return nil }
    }

    func replaceJobs(_ current: [Job]) {
        jobs = current
        unavailableVideoIDs.formIntersection(current.map(\.id))
        waitingForStop.formIntersection(current.filter { $0.status.active }.map(\.id))
        observeVideos()
    }

    private func merge(_ incoming: [Job]) {
        for job in incoming {
            if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index] = job }
            else { jobs.append(job) }
        }
        observeVideos()
    }

    private func observeVideos() {
        jobsObservationWindow = hasActive ? Int(Date.now.timeIntervalSinceReferenceDate / 15) : 0
        observeCompletions(kind: "video", active: jobs.filter { $0.status.active }.map(\.id),
                           finished: jobs.filter { $0.status == .completed }.map(\.id), title: "Se resultatet i Video Studio")
        observeCompletions(kind: "video-failed", active: jobs.filter { $0.status.active }.map(\.id),
                           finished: jobs.filter { $0.status == .failed }.map(\.id), title: "Videoen blev ikke færdig")
    }
}
