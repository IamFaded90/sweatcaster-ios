import XCTest
@testable import SweatCaster

final class SongStudioTests: XCTestCase {
    func testSwitchingAllThreeLyricsChoicesAndImportingPreservesEdits() {
        var editor = SongLyricDrafts()
        var song = SongDraft()
        song.mode = .remix
        song.lyrics = "edited original"
        editor.receive(nil, in: &song)
        XCTAssertEqual(song.lyrics, "edited original")
        editor.change(&song, mode: .remix, choice: .backing)
        song.lyrics = "edited backing"
        editor.receive("another file", in: &song)
        editor.change(&song, mode: .remix, choice: .original)
        XCTAssertEqual(song.lyrics, "edited original")
        editor.change(&song, mode: .remix, choice: .new)
        song.lyrics = "edited new"
        editor.change(&song, mode: .remix, choice: .original)
        XCTAssertEqual(song.lyrics, "edited original")
        editor.change(&song, mode: .remix, choice: .backing)
        XCTAssertEqual(song.lyrics, "edited backing")
        editor.change(&song, mode: .remix, choice: .new)
        XCTAssertEqual(song.lyrics, "edited new")
    }

    func testImportedLyricsOnlyReplaceAnUneditedOriginal() {
        var editor = SongLyricDrafts()
        var song = SongDraft()
        song.mode = .remix
        editor.receive("first", in: &song)
        editor.receive("second", in: &song)
        XCTAssertEqual(song.lyrics, "second")
        song.lyrics = "manual edit"
        editor.receive("third", in: &song)
        XCTAssertEqual(song.lyrics, "manual edit")
    }

    func testPersonalMusicLinkHelpNeverWidensHostAccess() {
        let dropbox = "https://www.dropbox.com/scl/fi/abc/song.mp3?dl=1"
        let regional = "https://bucket.s3.eu-west-1.amazonaws.com/song.mp3"
        XCTAssertNil(SongOwnedAudio.directFile(dropbox))
        XCTAssertNil(SongOwnedAudio.directFile(regional))
        XCTAssertTrue(SongOwnedAudio.linkHelp(dropbox)?.contains("Dropbox-delingslink") == true)
        XCTAssertTrue(SongOwnedAudio.linkHelp(regional)?.contains("s3.amazonaws.com") == true)
        XCTAssertNil(SongOwnedAudio.linkHelp("https://bucket.s3.amazonaws.com/song.mp3"))
    }

    func testOwnBackingUsesNewVocalAndRequiresTextPreview() {
        var draft = SongDraft()
        draft.mode = .remix
        draft.lyricsChoice = .backing
        XCTAssertTrue(draft.keepsBacking)
        XCTAssertFalse(draft.keepsRecordedVocal)
        XCTAssertTrue(draft.shouldWriteLyrics)
        draft.lyrics = "test"
        XCTAssertFalse(draft.shouldWriteLyrics)
        draft.instrumental = true
        XCTAssertFalse(draft.keepsBacking)
        draft.instrumental = false
        draft.lyricsChoice = nil
        XCTAssertTrue(draft.keepsRecordedVocal)
    }

    func testPersonalMusicRequiresDirectSecureFileWithoutEmbeddedLogin() {
        XCTAssertNotNil(SongOwnedAudio.directFile("https://storage.googleapis.com/user/demo.MP3?token=short"))
        for address in ["http://storage.googleapis.com/song.mp3", "https://storage.googleapis.com.invalid/song.mp3",
                        "https://user:pass@storage.googleapis.com/song.mp3", "https://localhost/a.wav",
                        "https://storage.googleapis.com/page", "https://storage.googleapis.com:8080/a.mp3"] {
            XCTAssertNil(SongOwnedAudio.directFile(address))
        }
    }
    func testSongRemovalCannotSwitchOriginOrDeleteANewResult() {
        let id = UUID()
        func job(_ state: String) -> SongJob {
            .init(id: id, title: "Test", prompt: "Pop", lyrics: "", favorite: "", mode: .remix,
                  seconds: 30, instrumental: true, state: state, notice: "", created: 12)
        }
        let running = job("running"), done = job("completed")
        let pc = SongRemovalRequest(job: running, computer: "first")
        XCTAssertTrue(pc.stillMatches(local: [], remote: [running], connected: "first"))
        XCTAssertFalse(pc.stillMatches(local: [], remote: [running], connected: "second"))
        XCTAssertFalse(pc.stillMatches(local: [], remote: [done], connected: "first"))
        XCTAssertFalse(pc.stillMatches(local: [done], remote: [running], connected: "first"))
        let phone = SongRemovalRequest(job: done, computer: nil)
        XCTAssertTrue(phone.stillMatches(local: [done], remote: [], connected: nil))
        XCTAssertFalse(phone.stillMatches(local: [], remote: [done], connected: "first"))
        XCTAssertFalse(phone.stillMatches(local: [done, done], remote: [], connected: nil))
    }

    private func levels(_ voice: Float, _ music: Float) -> SongVocalBalance.Window {
        var window = SongVocalBalance.Window()
        // Opposite signs on left and right must not cancel the measured energy.
        window.add(vocal: voice, backing: music)
        window.add(vocal: -voice, backing: -music)
        return window
    }

    func testVocalBalanceUsesActiveStereoEnergyInsteadOfTheNumberOfPauses() throws {
        let line = levels(0.25, 0.5)
        let alone = try SongVocalBalance(windows: [line])
        let rests = Array(repeating: levels(0.001, 0.5), count: 40)
        let song = try SongVocalBalance(windows: [line] + rests)
        XCTAssertEqual(alone.vocal, song.vocal)
        XCTAssertEqual(alone.backing, song.backing)
        XCTAssertEqual(song.vocal, 1)
        XCTAssertEqual(song.backing, 0.397164, accuracy: 0.00001)
        let forward = try SongVocalBalance(windows: [levels(0.5, 0.25)])
        XCTAssertEqual(forward.backing, 1)
        XCTAssertLessThan(forward.vocal, 1)
        XCTAssertEqual(try SongVocalBalance(windows: [levels(0.01, 1)]).backing, 0.25)
        XCTAssertEqual(try SongVocalBalance(windows: [levels(1, 0.01)]).vocal, 0.25)
    }

    func testRemixMeasuresActualSumAndNeverClipsOrAddsADelayedCopy() throws {
        let balance = try SongVocalBalance(windows: [levels(0.9, 0.9)])
        let samples: [(Float, Float)] = [(0.9, 0.9), (0, 0), (-0.9, -0.9), (0.9, -0.9), (0, 0), (0, 0)]
        let sum = samples.map { balance.sum(vocal: $0.0, backing: $0.1) }
        let peak = try XCTUnwrap(sum.map { abs($0) }.max())
        XCTAssertGreaterThan(peak, 1)
        let gain = try balance.master(peak: peak)
        let mixed = sum.map { $0 * gain }
        XCTAssertEqual(mixed[0], 0.891251, accuracy: 0.00001)
        XCTAssertEqual(mixed[2], -mixed[0])
        XCTAssertLessThan(mixed[3], 0.2)
        XCTAssertEqual([mixed[1], mixed[4], mixed[5]], [0, 0, 0])
        XCTAssertTrue(mixed.allSatisfy { abs($0) < 1 })
        XCTAssertTrue(balance.note(master: gain).contains("originalvokal"))
        XCTAssertEqual(try balance.master(peak: 0.001), 2)
    }

    func testRemixRejectsInvalidOrSilentTracksBeforeWriting() throws {
        for bad in [Float.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try SongVocalBalance(windows: [levels(bad, 0.5)]))
            XCTAssertThrowsError(try SongVocalBalance(windows: [levels(0.5, bad)]))
        }
        XCTAssertThrowsError(try SongVocalBalance(windows: []))
        XCTAssertThrowsError(try SongVocalBalance(windows: [.init()]))
        XCTAssertThrowsError(try SongVocalBalance(windows: [levels(0, 0.5)]))
        XCTAssertThrowsError(try SongVocalBalance(windows: [levels(0.5, 0)]))
        let valid = try SongVocalBalance(windows: [levels(0.25, 0.25)])
        for peak in [Float.nan, .infinity, -1, 0] {
            XCTAssertThrowsError(try valid.master(peak: peak))
        }
    }

    func testComparisonKeepsPositionWithinTheExcerptAndRejectsInvalidTimes() {
        XCTAssertEqual(MusicMixTimeline.offset(current: 47, previousStart: 30, previousRate: 1, excerptDuration: 30, nextRate: 1), 17)
        XCTAssertEqual(MusicMixTimeline.offset(current: 0, previousStart: 30, previousRate: 1, excerptDuration: 30, nextRate: 1), 0)
        XCTAssertLessThan(MusicMixTimeline.offset(current: 100, previousStart: 0, previousRate: 1, excerptDuration: 30, nextRate: 1), 30)
        XCTAssertEqual(MusicMixTimeline.offset(current: .infinity, previousStart: 0, previousRate: 1, excerptDuration: 30, nextRate: 1), 0)
        XCTAssertEqual(MusicMixTimeline.offset(current: 10, previousStart: .nan, previousRate: 1, excerptDuration: 30, nextRate: 1), 0)
    }
    func testSongTextSkipsOversizedChatModelAndOnlyUsesReadyChoices() {
        let models: [SongTextPreparation.Model] = [.init(id: "9b", minimumMiB: 6_000),
            .init(id: "small", minimumMiB: 1_536), .init(id: "apple", minimumMiB: 256),
            .init(id: "overflow", minimumMiB: .max)]
        let choices = SongTextPreparation.candidates(models, preferred: "9b", availableBytes: 3_000 * 1_048_576)
        XCTAssertEqual(choices.map(\.id), ["apple", "small"])
        XCTAssertTrue(SongTextPreparation.candidates(models, preferred: "9b", availableBytes: 0).isEmpty)
        XCTAssertEqual(SongTextPreparation.candidates(models, preferred: "small", availableBytes: 8_000 * 1_048_576).first?.id, "small")
    }

    @MainActor func testLyricsRetriesOnlyMemoryFailureAndDoesNotMaskCancellation() async throws {
        let models: [SongTextPreparation.Model] = [.init(id: "small", minimumMiB: 1_536), .init(id: "apple", minimumMiB: 256)]
        var calls: [String] = []
        let result = try await SongTextPreparation.run(models: models, preferred: "small", available: { 3_000 * 1_048_576 }) { id in
            calls.append(id)
            if id == "small" { throw SongTextPreparation.Failure.memory }
            return "[Verse]\nMin helt nye tekst"
        }
        XCTAssertEqual(calls, ["small", "apple"])
        XCTAssertTrue(result.hasPrefix("[Verse]"))
        calls = []
        do {
            _ = try await SongTextPreparation.run(models: models, preferred: "small", available: { 3_000 * 1_048_576 }) { id in
                calls.append(id); throw CancellationError()
            }
            XCTFail("Cancellation must not trigger another model")
        } catch is CancellationError { }
        XCTAssertEqual(calls, ["small"])
    }

    @MainActor func testLyricsWithNoMemoryNeverStartsAndExplainsTheActualStage() async {
        do {
            _ = try await SongTextPreparation.run(models: [.init(id: "small", minimumMiB: 1_536)], preferred: "small", available: { 0 }) { _ in
                XCTFail("No model may load without its RAM budget"); return ""
            }
            XCTFail("Expected memory failure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Tekstforslaget"))
            XCTAssertTrue(error.localizedDescription.contains("Sangmotoren er ikke startet"))
        }
    }
    func testInvalidAudioImportDoesNotBlameSongEngine() {
        for domain in ["com.apple.coreaudio.avfaudio", NSOSStatusErrorDomain] {
            let message = SongAudioFailure.message(NSError(domain: domain, code: 1685348671), operation: .referenceImport)
            XCTAssertTrue(message.contains("format kunne ikke læses"))
            XCTAssertFalse(message.contains("Sangmotoren på iPhone stoppede"))
            XCTAssertFalse(message.contains("job kan allerede"))
        }
        let unknown = NSError(domain: "AudioTest", code: -50)
        let importing = SongAudioFailure.message(unknown, operation: .referenceImport)
        XCTAssertTrue(importing.contains("Sangmotoren er ikke startet"))
        XCTAssertTrue(importing.contains("AudioTest -50"))
        XCTAssertTrue(SongAudioFailure.message(unknown).contains("Sangmotoren på iPhone stoppede"))
        let unrelated = SongAudioFailure.message(NSError(domain: "OtherSubsystem", code: 1685348671))
        XCTAssertTrue(unrelated.contains("OtherSubsystem"), "Only Core Audio errors should be classified as audio formats")
    }

    func testExplicitPCRetryStartsFreshOnlyAfterAcknowledgementOrChangedDraft() {
        var draft = SongDraft()
        draft.prompt = "Rolig hiphop"
        let previous = draft
        func job(_ state: String, id: UUID? = nil) -> SongJob {
            .init(id: id ?? draft.id, title: draft.title, prompt: draft.prompt, lyrics: "", favorite: "",
                  mode: .new, seconds: 30, instrumental: true, state: state, notice: "", created: 1)
        }
        XCTAssertFalse(draft.needsNewPCJob(previous: nil, knownJob: nil))
        XCTAssertFalse(draft.needsNewPCJob(previous: previous, knownJob: nil), "Lost acknowledgement must reuse the ID")
        for state in ["queued", "submitting", "rendering"] {
            XCTAssertFalse(draft.needsNewPCJob(previous: previous, knownJob: job(state)))
        }
        for state in ["failed", "completed", "removed"] {
            XCTAssertTrue(draft.needsNewPCJob(previous: previous, knownJob: job(state)))
            XCTAssertFalse(draft.needsNewPCJob(previous: previous, knownJob: job(state, id: UUID())))
        }
        draft.title = "Et andet nummer"
        XCTAssertTrue(draft.needsNewPCJob(previous: previous, knownJob: nil))
    }

    func testPCUploadReceiptSurvivesReopeningAndIsScopedToPairedPC() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let targetA = String(repeating: "a", count: 64), targetB = String(repeating: "b", count: 64)
        let attemptA = SongPCSubmissionReceipt(id: UUID(), title: "Test")
        let attemptB = SongPCSubmissionReceipt(id: UUID(), title: "Demo")
        let store = SongPCSubmissionReceipt.Store(root: root)
        try store.save(attemptA, for: targetA)
        try store.save(attemptB, for: targetB)
        XCTAssertThrowsError(try store.save(attemptA, for: "../other"))

        let reopened = SongPCSubmissionReceipt.Store(root: root)
        XCTAssertEqual(reopened.read(for: targetA), attemptA)
        XCTAssertEqual(reopened.read(for: targetB), attemptB)
        let file = root.appendingPathComponent(targetA + ".json")
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["id", "title"], "No audio, prompt or lyrics are persisted for an uncertain upload")
        try reopened.save(nil, for: targetA)
        try reopened.save(nil, for: targetA)
        XCTAssertNil(reopened.read(for: targetA))
        XCTAssertEqual(reopened.read(for: targetB), attemptB)
    }

    func testSongFileErrorsDoNotPretendThatAChatJobStarted() {
        XCTAssertTrue(SongAudioFailure.message(CocoaError(.fileReadNoPermission)).contains("Vælg den igen"))
        XCTAssertTrue(SongAudioFailure.message(CocoaError(.fileReadNoSuchFile)).contains("Vælg den igen"))
        XCTAssertTrue(SongAudioFailure.message(CocoaError(.fileWriteOutOfSpace)).contains("lagerplads"))
        XCTAssertTrue(SongAudioFailure.message(CocoaError(.fileReadCorruptFile)).contains("WAV"))
        let audio = SongAudioFailure.message(NSError(domain: NSOSStatusErrorDomain, code: -50))
        XCTAssertTrue(audio.contains("-50"))
        XCTAssertFalse(audio.contains("job kan allerede"))
        struct KnownFailure: LocalizedError {
            var errorDescription: String? { "Remixets lydkilde er for kort." }
        }
        XCTAssertEqual(SongAudioFailure.message(KnownFailure()), "Remixets lydkilde er for kort.")
    }
    func testPhoneRemixChecksActualReferenceDurationBeforeStarting() {
        var draft = SongDraft()
        draft.mode = .remix; draft.seconds = 30
        XCTAssertNil(draft.phoneReferenceProblem(sourceSeconds: 30))
        XCTAssertNil(draft.phoneReferenceProblem(sourceSeconds: 29.99), "Resampling may lose a few samples")
        XCTAssertNotNil(draft.phoneReferenceProblem(sourceSeconds: 29))
        XCTAssertNotNil(draft.phoneReferenceProblem(sourceSeconds: 9))
        XCTAssertNotNil(draft.phoneReferenceProblem(sourceSeconds: .nan))
        draft.seconds = 10
        XCTAssertNil(draft.phoneReferenceProblem(sourceSeconds: 10))
        draft.mode = .inspiration
        XCTAssertNil(draft.phoneReferenceProblem(sourceSeconds: 2), "A short timbre reference can inspire a longer song")
    }
    func testOnlyUnfinishedJobsKeepPCStatusRefreshActive() {
        func job(_ state: String) -> SongJob {
            .init(id: UUID(), title: "Sang", prompt: "Jazz", lyrics: "", favorite: "", mode: .new,
                  seconds: 20, instrumental: true, state: state, notice: "", created: 1)
        }
        let done = SongStudioCatalog(ready: true, voiceReference: true,
                                     jobs: [job("completed"), job("failed"), job("removed")])
        XCTAssertFalse(done.hasActiveJobs)
        for state in ["queued", "submitting", "rendering"] {
            let pending = SongStudioCatalog(ready: true, voiceReference: true, jobs: done.jobs + [job(state)])
            XCTAssertTrue(pending.hasActiveJobs, "\(state) should continue to update")
        }
        XCTAssertFalse(SongStudioCatalog(ready: true, voiceReference: true, jobs: []).hasActiveJobs)
    }
    func testHiphopGetsUsefulDetailWithoutChangingUserConstraints() {
        let short = SongPrompt.expanded("hiphop", instrumental: true)
        XCTAssertTrue(short.contains("laid-back swing"))
        XCTAssertTrue(short.contains("no vocals"))
        let specified = SongPrompt.expanded("hiphop uden trommer, 140 BPM og uden bas", instrumental: false)
        XCTAssertTrue(specified.hasPrefix("hiphop uden trommer, 140 BPM og uden bas"))
        XCTAssertFalse(specified.contains("punchy drums"))
        XCTAssertFalse(specified.contains("mid-tempo"))
        XCTAssertFalse(specified.contains("controlled bass"))
        XCTAssertTrue(specified.contains("no drums"))
    }
    func testDetailedOrUnknownGenreRequestsAreNotInventedOver() {
        XCTAssertEqual(SongPrompt.expanded("min særlige stil", instrumental: false), "min særlige stil")
        let detailed = "hiphop " + Array(repeating: "beskrivelse", count: 26).joined(separator: " ")
        XCTAssertEqual(SongPrompt.expanded(detailed, instrumental: false), detailed)
        let constrained = SongPrompt.expanded("mørk hiphop uden omkvæd", instrumental: false)
        XCTAssertFalse(constrained.contains("warm"))
        XCTAssertFalse(constrained.contains("verse and hook"))
    }
    func testSongCommandOpensActionWithoutInterceptingQuestions() {
        XCTAssertEqual(SongDraft.request("Lav en sang med mørk house")?.prompt, "med mørk house")
        XCTAssertEqual(SongDraft.request("Lav et remix")?.mode, .remix)
        XCTAssertNil(SongDraft.request("Hvordan laver jeg en sang?"))
        XCTAssertNil(SongDraft.request("Find en sang med et godt omkvæd"))
    }
    func testFavoriteTitleCannotPretendToBeRemixAudio() {
        var draft = SongDraft()
        draft.title = "Mit nummer"; draft.prompt = "Rolig house"; draft.mode = .remix
        draft.favorite = "Et nummer · En kunstner"
        XCTAssertNotNil(draft.problem)
        draft.source = Data([1, 2, 3])
        draft.lyrics = "Min originaltekst"
        XCTAssertNil(draft.problem)
    }
    func testVoiceTrialCannotSilentlyReplaceMusicReference() {
        var draft = SongDraft()
        draft.title = "Prøve"; draft.prompt = "Pop"; draft.mode = .inspiration
        draft.source = Data([1]); draft.voice = Data([2])
        XCTAssertNotNil(draft.problem)
        draft.mode = .remix
        draft.preserveRecordedVocal = false
        draft.lyrics = "Min originaltekst"
        XCTAssertNil(draft.problem)
        draft.instrumental = true
        XCTAssertNotNil(draft.problem)
    }
    func testInvalidDurationsAndOversizeReferenceAreRejected() {
        var draft = SongDraft()
        draft.title = "Sang"; draft.prompt = "Jazz"; draft.seconds = .nan
        XCTAssertNotNil(draft.problem)
        draft.seconds = 60
        draft.source = Data(repeating: 0, count: 36_000_001)
        XCTAssertNotNil(draft.problem)
    }
    func testGeneratedAudioHasOwnIDAndRejectsPathTraversal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = SongLibrary(root: root)
        XCTAssertNil(library.localURL("../../elsewhere"))
        let id = UUID()
        XCTAssertTrue(SongLibrary.trackID(id).hasPrefix("faded-song-"))
        let job = SongJob(id: id, title: "Sang", prompt: "Jazz", lyrics: "", favorite: "",
            mode: .new, seconds: 20, instrumental: true, state: "completed", notice: "Klar", created: 1)
        var wave = Data("RIFF".utf8) + Data(repeating: 0, count: 4) + Data("WAVE".utf8)
        wave += Data(repeating: 0, count: 44)
        let track = try library.save(wave, job: job)
        XCTAssertNotNil(library.localURL(track.id))
        XCTAssertEqual(library.storedJob(track.id), job, "A generated song retains the exact saved lyrics for remix")
        try library.remove(id)
        XCTAssertNil(library.localURL(track.id))
        XCTAssertNil(library.storedJob(track.id))
    }

    func testRemixOriginalRemainsLinkedAfterReplacingDraftAndIsRemovedWithItsVersion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("draft.wav")
        let header = Data("RIFF".utf8) + Data(repeating: 0, count: 4) + Data("WAVE".utf8)
        let first = header + Data(repeating: 1, count: 64)
        let second = header + Data(repeating: 2, count: 64)
        try first.write(to: source)

        let library = SongLibrary(root: root.appendingPathComponent("songs")), a = UUID(), b = UUID()
        XCTAssertNil(library.remixOriginalURL(for: a))
        try await library.preserveRemixOriginal(for: a, from: source)
        try second.write(to: source, options: .atomic)
        try await library.preserveRemixOriginal(for: b, bytes: second)
        try await library.preserveRemixOriginal(for: a, bytes: second) // a resubmit must preserve its first input

        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(library.remixOriginalURL(for: a))), first)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(library.remixOriginalURL(for: b))), second)
        XCTAssertNil(library.localURL(SongLibrary.trackID(a)), "An original is not a finished rendered song")
        try library.remove(a)
        XCTAssertFalse(library.containsStoredFiles(a))
        XCTAssertNotNil(library.remixOriginalURL(for: b))
        XCTAssertEqual(try Data(contentsOf: source), second)
    }

    func testRemixNeverInventsReplacementLyricsUnlessExplicitlyChosen() throws {
        var draft = SongDraft()
        draft.prompt = "Rock"; draft.mode = .remix; draft.source = Data([1])
        XCTAssertFalse(draft.shouldWriteLyrics)
        XCTAssertTrue(draft.keepsRecordedVocal)
        XCTAssertNil(draft.problem, "Recorded vocals do not require typing their lyrics")
        draft.preserveRecordedVocal = false
        XCTAssertNotNil(draft.problem)
        draft.lyrics = "[Chorus]\nMin sang"
        XCTAssertNil(draft.problem)
        XCTAssertTrue(draft.keepsOriginalLyrics)
        draft.lyricsChoice = .new; draft.lyrics = ""
        XCTAssertTrue(draft.shouldWriteLyrics)
        XCTAssertNil(draft.problem)
        draft.instrumental = true
        XCTAssertFalse(draft.shouldWriteLyrics)
        let legacy = try JSONDecoder().decode(SongDraft.self, from: JSONEncoder().encode(SongDraft()))
        XCTAssertEqual(legacy.effectiveCoverStrength, 0.8)
    }
    func testStyleReferenceCannotReplaceTheVoiceOrBecomeAThirdHiddenInput() {
        var draft = SongDraft()
        draft.prompt = "House"; draft.mode = .remix; draft.instrumental = true
        draft.source = Data([1]); draft.styleReference = Data([2])
        XCTAssertNil(draft.problem)
        draft.voice = Data([3]); XCTAssertNotNil(draft.problem)
        draft.voice = nil; draft.mode = .inspiration; XCTAssertNotNil(draft.problem)
        draft.mode = .remix; draft.coverStrength = .nan; XCTAssertNotNil(draft.problem)
        draft.coverStrength = 1.1; XCTAssertNotNil(draft.problem)
    }
    func testSuggestionsCompleteTypedGenreAndAppendWithoutLosingConstraints() throws {
        let house = try XCTUnwrap(SongPrompt.suggestions(for: "hou", category: .genre).first)
        XCTAssertEqual(house.title, "House")
        XCTAssertEqual(SongPrompt.applying(house, to: "hou"), "house")
        let base = "120 BPM, uden trommer"
        XCTAssertEqual(SongPrompt.applying(house, to: base), base + ", house")
        XCTAssertEqual(SongPrompt.applying(house, to: "house"), "house")
        let full = String(repeating: "a", count: 1_499)
        XCTAssertEqual(SongPrompt.applying(house, to: full), full)
        XCTAssertTrue(SongPrompt.suggestions(for: "house", category: .genre).allSatisfy { $0.text != "house" })
    }
    func testGenreBlendAndMelodyDescriptionBothReachThePrompt() {
        let blend = SongPrompt.expanded("hiphop og country, 120 BPM", instrumental: true)
        XCTAssertTrue(blend.contains("hip-hop production")); XCTAssertTrue(blend.contains("country music"))
        XCTAssertFalse(blend.contains("mid-tempo"))
        XCTAssertTrue(SongPrompt.expanded("melankolsk melodi med akustisk klaver", instrumental: true).contains("acoustic piano"))
        XCTAssertTrue(SongPrompt.expanded("R&B", instrumental: false).contains("R&B production"))
    }
    func testInputAudioIsSentOnlyWhenExplicitlyChosen() throws {
        var draft = SongDraft()
        draft.title = "Jazz"; draft.prompt = "Slow jazz"; draft.favorite = "My favorite"
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any])
        XCTAssertNil(value["source"])
        XCTAssertNil(value["voice"])
        XCTAssertEqual(value["favorite"] as? String, "My favorite")
    }
    func testPhoneSongIsCopiedFromDiskWithoutOverwritingExistingSong() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.wav"), library = SongLibrary(root: root.appendingPathComponent("songs"))
        let id = UUID(), job = SongJob(id: id, title: "Sang", prompt: "Jazz", lyrics: "", favorite: "", mode: .new, seconds: 20, instrumental: true, state: "completed", notice: "Klar", created: 1)
        let bytes = Data("RIFF".utf8) + Data(repeating: 0, count: 4) + Data("WAVE".utf8) + Data(repeating: 3, count: 200_000)
        try bytes.write(to: source)
        let track = try library.saveFile(source, job: job)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(library.localURL(track.id))), bytes)
        XCTAssertThrowsError(try library.saveFile(source, job: job))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }
    func testPhoneSongRecoversAfterJournalWasLostAndIgnoresOtherFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.wav")
        try (Data("RIFF".utf8) + Data(repeating: 0, count: 4) + Data("WAVE".utf8) + Data(repeating: 0, count: 44)).write(to: source)
        let library = SongLibrary(root: root.appendingPathComponent("songs"))
        let id = UUID()
        let job = SongJob(id: id, title: "Reddet sang", prompt: "Jazz", lyrics: "", favorite: "", mode: .new,
                          seconds: 20, instrumental: true, state: "completed", notice: "Lavet på denne iPhone · 20 sek.", created: 1)
        let track = try library.saveFile(source, job: job)
        XCTAssertEqual(library.recoverPhoneSongs(), [job])
        XCTAssertTrue(library.containsStoredFiles(id))
        try FileManager.default.removeItem(at: XCTUnwrap(library.localURL(track.id)))
        XCTAssertTrue(library.recoverPhoneSongs().isEmpty, "Metadata without the audio file must not become a playable song")
        try library.remove(id)
        XCTAssertFalse(library.containsStoredFiles(id))
    }
}
