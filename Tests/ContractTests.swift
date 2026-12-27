import SwiftUI
import UIKit
import XCTest
@testable import SweatCaster

extension ContractTests {
    func testModeDraftRespectsCurrentPCVideoCapabilities() throws {
        let draft = StudioVideoModeDraft(prompt: "Bølger", seed: "100", steps: 17,
                                         cfg: 4.5, preview: true, aspect: "wide")
        let old = try JSONDecoder().decode(PCStudioVideoCatalog.Mode.self, from: Data(
            #"{"id":"wan-image","title":"Wan","photos":1,"ready":true,"missing":[]}"#.utf8))
        XCTAssertEqual(draft.compatible(with: old, customAspect: false), StudioVideoModeDraft(prompt: "Bølger"))
        var fixed = old
        fixed.sampling = .init(steps: 8, cfg: 1.0, adjustable: false)
        XCTAssertEqual(draft.compatible(with: fixed, customAspect: true),
                       StudioVideoModeDraft(prompt: "Bølger", seed: "100", aspect: "wide"))
        var adjustable = old
        adjustable.sampling = .init(steps: 20, cfg: 5.0, adjustable: true)
        var expected = draft
        expected.preview = false
        XCTAssertEqual(draft.compatible(with: adjustable, customAspect: true), expected)
    }

    func testPCVideoJobsAllowOlderBackendsAndShowConfirmedPhases() throws {
        let old = try JSONDecoder().decode(PCStudioVideoJob.self, from: Data(
            #"{"id":"job","mode":"ltx-text","state":"working","createdAt":10}"#.utf8))
        XCTAssertEqual(old.statusTitle, "PC’en arbejder på videoen")
        XCTAssertNil(old.verifiedSeconds)
        let current = try JSONDecoder().decode(PCStudioVideoJob.self, from: Data(
            #"{"id":"job","mode":"ltx-text","state":"working","phase":"validating","message":"Venter","seconds":4.04}"#.utf8))
        XCTAssertEqual(current.statusTitle, "Kontrollerer videofilen")
        XCTAssertEqual(current.verifiedSeconds, 4.04)
        let legacy = try JSONDecoder().decode(PCStudioVideoCatalog.Mode.self, from: Data(
            #"{"id":"ltx-text","title":"LTX","photos":0,"ready":true,"missing":[]}"#.utf8))
        XCTAssertNil(legacy.quickPreview)
        let requested = PCStudioVideoInput(id: "job", mode: "ltx-text", prompt: "One red bicycle.", photos: [], preview: true)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(requested)) as? [String: Any]
        XCTAssertEqual(encoded?["preview"] as? Bool, true)
    }

    func testPCVideoJobsShowOnlyBoundedConfirmedSamplingProgress() throws {
        let decoder = JSONDecoder()
        func job(_ stage: String, step: Int) throws -> PCStudioVideoJob {
            let data = Data(#"{"id":"job","mode":"ltx-text","state":"working","phase":"rendering","stage":"\#(stage)","step":\#(step),"steps":8}"#.utf8)
            return try decoder.decode(PCStudioVideoJob.self, from: data)
        }
        let sampling = try job("sampling", step: 3)
        XCTAssertEqual(sampling.statusTitle, "Genererer video · trin 3 af 8")
        XCTAssertEqual(sampling.samplingProgress?.total, 8)
        XCTAssertNil(try job("sampling", step: 9).samplingProgress)
        XCTAssertNil(try job("loading", step: 0).samplingProgress)
        XCTAssertEqual(try job("loading", step: 0).statusTitle, "Indlæser videomodeller")
    }

    func testPCVideoReceiptSurvivesReopeningAndRejectsReplacingAnUnconfirmedID() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let targetA = String(repeating: "a", count: 64)
        let targetB = String(repeating: "b", count: 64)
        let original = PCStudioVideoReceipt(id: UUID(), prompt: "En rød cykel.", started: .now)
        let next = PCStudioVideoReceipt(id: UUID(), prompt: "En blå cykel.", started: .now)
        let store = PCStudioVideoReceipt.Store(root: root)
        XCTAssertNil(try store.read(for: targetA))
        try store.begin(original, for: targetA)
        let reopened = PCStudioVideoReceipt.Store(root: root)
        XCTAssertEqual(try reopened.read(for: targetA), original)
        XCTAssertNil(try reopened.read(for: targetB))
        XCTAssertThrowsError(try reopened.begin(next, for: targetA))
        try reopened.confirm(original, for: targetA)
        try reopened.begin(original, for: targetA)
        XCTAssertEqual(try reopened.read(for: targetA)?.accepted, true)
        try reopened.begin(next, for: targetA)
        try reopened.remove(original, for: targetA)
        XCTAssertEqual(try reopened.read(for: targetA), next)
        XCTAssertThrowsError(try reopened.begin(next, for: "../other"))
    }

    func testPCVideoPromptDraftOnlyAcceptsABoundedDescription() {
        let expected = "One red bicycle, stationary camera."
        let fence = "```"
        XCTAssertEqual(PCVideoPromptDraft.refinement(fence + "json\n{\"description\":\"\(expected)\"}\n" + fence), expected)
        XCTAssertNil(PCVideoPromptDraft.refinement(#"{"description":"Open https://example.com/the-clip"}"#))
        XCTAssertNil(PCVideoPromptDraft.refinement(#"{"description":"One red bicycle", "model":"other"}"#))
    }

    func testAgentLocalToolsAndStructuredCards() throws {
        XCTAssertEqual(try XCTUnwrap(AgentLocalTool.calculate("2 * (3 + 4) + 12,5%")), 14.125, accuracy: 0.00001)
        XCTAssertNil(AgentLocalTool.calculate("10 / (2 - 2)"))
        XCTAssertNil(AgentLocalTool.calculate("2*(3+4"))
        XCTAssertNil(AgentLocalTool.answer(#"{"tool":"shell","input":"echo test"}"#))

        let payload = #"{"title":"Indkøb","items":["Mælk","Brød"]}"#
        let card = try XCTUnwrap(AgentReplyCard.decode("```json\n" + payload + "\n```"))
        XCTAssertEqual(card.plainText, "Indkøb\n• Mælk\n• Brød")
        XCTAssertNil(AgentReplyCard.decode(#"{"title":"Tom","items":[]}"#))
    }

    func testGGUFImportRecognizesSingleFileFormatAndRejectsInvalidHeader() throws {
        XCTAssertTrue(GGUFPhoneModel.validFileName("Qwen-Test.Q4_K_M.GGUF"))
        XCTAssertFalse(GGUFPhoneModel.validFileName("../Qwen.gguf"))
        XCTAssertFalse(GGUFPhoneModel.validFileName("Qwen-00001-of-00002.gguf"))
        XCTAssertFalse(GGUFPhoneModel.validFileName("mmproj-test.gguf"))

        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".gguf")
        defer { try? FileManager.default.removeItem(at: url) }
        // Header only. No real model is loaded by this format check.
        let header: [UInt8] = [71, 71, 85, 70, 3, 0, 0, 0, 1, 0, 0, 0,
                               0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        try Data(header).write(to: url)
        XCTAssertNoThrow(try GGUFPhoneModel.validateHeader(url))
        try Data(header.prefix(14)).write(to: url)
        XCTAssertThrowsError(try GGUFPhoneModel.validateHeader(url))
    }

    func testGitHubWebAddOnStagesOnlyFilesInsideItsOwnFolder() throws {
        let temporary = FileManager.default.temporaryDirectory
        let folder = temporary.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = Data("<h1>Timer</h1><script src='assets/timer.js'></script>".utf8)
        let bundle = CodeAddOnWebFiles(files: [
            .init(path: "index.html", data: html),
            .init(path: "assets/timer.js", data: Data("void 0;".utf8))
        ])
        let staged = try bundle.stage(in: folder)
        let content = try String(contentsOf: staged.appending(path: "index.html"), encoding: .utf8)
        XCTAssertTrue(content.contains("connect-src 'none'"))
        XCTAssertTrue(content.contains("<h1>Timer</h1>"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.appending(path: "assets/timer.js").path))

        let invalid = CodeAddOnWebFiles(files: [
            .init(path: "index.html", data: html),
            .init(path: "../outside.html", data: html),
        ])
        let invalidFolder = temporary.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: invalidFolder) }
        XCTAssertThrowsError(try invalid.stage(in: invalidFolder))
        XCTAssertFalse(FileManager.default.fileExists(atPath: invalidFolder.path))
    }

    func testEverydayToolsKeepExistingDraftAndRespectSendLimits() throws {
        let value = try XCTUnwrap(EverydayDraft.appending("  Del regningen\n150  ", to: "Skriv en besked", limit: 100))
        XCTAssertEqual(value, "Skriv en besked\n\nDel regningen\n150")
        XCTAssertEqual(EverydayDraft.appending("Plan", to: "  ", limit: 4), "Plan")
        XCTAssertNil(EverydayDraft.appending("Plan", to: "Æ", limit: 6))
        XCTAssertNil(EverydayDraft.appending("🙏🏽", to: "", limit: 1))
        XCTAssertNil(EverydayDraft.appending("  ", to: "Kladde", limit: 100))
    }

    @MainActor func testDedicatedPrivateStudioDropsSuppliedPCClient() throws {
        let pc = try LiveAPI(server: Server("192.168.1.20"), token: "fixture")
        let studio = OfflineStudio(api: pc, sessionUnlocked: .constant(false), ephemeralOnly: true)
        XCTAssertNil(studio.api)
        XCTAssertEqual(studio.effectiveTextModel, DolphinPhoneRuntime.modelID)
        XCTAssertEqual(OfflineStudio.Page.allCases, [.chat, .images, .gallery])
    }

    func testPhoneCatalogPreservesExistingModelsAndAddsPinnedLargeGGUFChoices() {
        XCTAssertEqual(Set(PhoneModels.catalog.map(\.name)),
                       Set(["MiniCPM5 1B", "Gemma 4 E2B", "Qwen3.5 0.8B", "Qwen3-VL 2B", "LFM2.5 350M",
                            Qwen35HauhauCS.name, Dolphin8B.name]))
        XCTAssertEqual(Set(PhoneModels.catalog.filter { $0.model != nil && PhoneModels.supportsLocalInference($0.id) }.map(\.name)),
                       Set(["LFM2.5 350M", "Qwen3.5 0.8B", "Qwen3-VL 2B", "Gemma 4 E2B"]))
    }

    func testSharedDolphinUsesExistingInstallationAndIsListedOnce() {
        let id = DolphinPhoneRuntime.modelID
        XCTAssertEqual(PhoneModels.textOptions.filter { $0.id == id }.count, 1)
        XCTAssertEqual(PhoneModels.isReady(id), DolphinPhoneRuntime.isInstalled)
        XCTAssertTrue(PhoneModels.supportsLocalInference(id))
        XCTAssertEqual(PhoneModels.minimumMemory(for: id), DolphinPhoneRuntime.minimumMemoryMiB)
        XCTAssertEqual(DolphinPhoneRuntime.modelFolder, DolphinPhoneRuntime.storageRoot.appending(path: "Dolphin-v2", directoryHint: .isDirectory))
        if DolphinPhoneRuntime.hasLocalFiles {
            XCTAssertEqual(PhoneModels.modelFoldersOnDisk()[id], DolphinPhoneRuntime.modelFolder)
        }
    }

    func testCatalogAndRuntimeIDsShareTheSameReadinessAndMemoryBudget() {
        for entry in PhoneModels.catalog {
            XCTAssertEqual(PhoneModels.selectionID(for: entry.id), entry.selectionID)
            XCTAssertEqual(PhoneModels.selectionID(for: entry.selectionID), entry.selectionID)
            XCTAssertEqual(PhoneModels.isReady(entry.id), PhoneModels.isReady(entry.selectionID))
            XCTAssertEqual(PhoneModels.minimumMemory(for: entry.id), PhoneModels.minimumMemory(for: entry.selectionID))
            XCTAssertEqual(PhoneModels.textOptions.filter { $0.id == entry.selectionID }.count, 1)
        }
    }

    func testPinnedGGUFChoicesUseTheSameSelectionIDAfterDownload() throws {
        for (id, phoneID, file) in [(Qwen35HauhauCS.catalogID, Qwen35HauhauCS.phoneID, GGUFHub.qwenHauhau),
                                    (Dolphin8B.catalogID, Dolphin8B.phoneID, GGUFHub.dolphin8B)] {
            let entry = try XCTUnwrap(PhoneModels.catalog.first { $0.id == id })
            XCTAssertEqual(entry.selectionID, phoneID)
            XCTAssertEqual(entry.ggufFile, file)
            let folder = try XCTUnwrap(file.catalogFolder)
            XCTAssertEqual(GGUFPhoneModel.prefix + folder.uuidString.lowercased(), phoneID)
            var changed = file
            changed = GGUFHub.File(repository: changed.repository, revision: changed.revision,
                                    name: changed.name, bytes: changed.bytes, sha256: String(repeating: "0", count: 64))
            XCTAssertNil(changed.catalogFolder)
        }
    }
    func testSharedToolRequestAcceptsBoundedDescriptionsAndRejectsOversizedOnes() throws {
        func requests(_ tool: String, _ input: String) throws -> [AgentLocalTool.Request]? {
            let data = try JSONSerialization.data(withJSONObject: ["tool": tool, "input": input])
            return AgentLocalTool.requests(String(decoding: data, as: UTF8.self))
        }

        let description = String(repeating: "musik ", count: 50)
        XCTAssertEqual(try requests("open_song", description)?.first?.input,
                       description.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertNotNil(try requests("open_song", String(repeating: "a", count: 600)))
        XCTAssertNil(try requests("open_song", String(repeating: "a", count: 601)))

        // Notes have their own 2,400-byte limit; Danish characters can take two bytes.
        let note = String(repeating: "æ", count: 1_200)
        XCTAssertEqual(note.utf8.count, AssistantWorkspaceToolInput.noteByteLimit)
        XCTAssertEqual(try requests("save_note", note)?.first?.input, note)
        XCTAssertNil(try requests("save_note", note + "a"))
    }

    func testDarkModeFollowsSystemAndAppStorage() {
        XCTAssertNil(FadedAppearance.system.preferredScheme(for: .faded))
        XCTAssertEqual(FadedAppearance.system.resolve(theme: .faded, system: .light), .day)
        XCTAssertEqual(FadedAppearance.system.resolve(theme: .faded, system: .dark), .faded)
        XCTAssertNil(FadedAppearance.system.preferredScheme(for: .oled))
        XCTAssertEqual(FadedAppearance.system.resolve(theme: .oled, system: .light), .day)
        XCTAssertEqual(FadedAppearance.system.resolve(theme: .oled, system: .dark), .oled)
        XCTAssertEqual(FadedAppearance.dark.resolve(theme: .day, system: .light), .faded)
        XCTAssertEqual(FadedAppearance.light.resolve(theme: .oled, system: .dark), .day)
        for scheme in [ColorScheme.light, .dark] {
            for savedTheme in FadedTheme.allCases {
                let selected = FadedAppearance.normal.resolve(theme: savedTheme, system: scheme)
                XCTAssertEqual(selected, .normal)
                XCTAssertEqual(selected.colorScheme, .light)
                XCTAssertTrue(FadedPalette(theme: selected).isNormal)
                XCTAssertFalse(FadedPalette(theme: selected).isDark)
            }
        }
        let suite = UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("Mangler testlager") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = AppStorage(wrappedValue: FadedAppearance.system, "appearance.mode", store: defaults)
        storage.wrappedValue = .light
        XCTAssertEqual(defaults.string(forKey: "appearance.mode"), FadedAppearance.light.rawValue)
        XCTAssertEqual(AppStorage(wrappedValue: FadedAppearance.system, "appearance.mode", store: defaults).wrappedValue, .light)
    }

    @MainActor func testLightThemeTextAndAccentColorsMeetContrastOnContentSurfaces() {
        let palette = FadedPalette(theme: .day)
        func luminance(_ color: Color) -> Double {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            XCTAssertTrue(UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
            func linear(_ channel: CGFloat) -> Double {
                let value = Double(channel)
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        func contrast(_ ink: Color, on surface: Color) -> Double {
            let first = luminance(ink), second = luminance(surface)
            return (max(first, second) + 0.05) / (min(first, second) + 0.05)
        }
        for surface in [palette.background, palette.card, palette.raised] {
            for ink in [palette.text, palette.secondary, palette.lime, palette.cyan,
                        palette.purple, palette.green, palette.warning, palette.coral] {
                XCTAssertGreaterThanOrEqual(contrast(ink, on: surface), 4.5)
            }
        }
        XCTAssertGreaterThanOrEqual(contrast(FadedBrand.actionText, on: palette.actionFill), 4.5)
    }

    func testLegacyDayThemeIsPreservedWithoutOverridingTheAppearanceControl() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(FadedTheme.day.rawValue, forKey: AppStorageKeys.appearanceTheme)
        defaults.set(FadedAppearance.system.rawValue, forKey: AppStorageKeys.appearanceMode)
        FadedTheme.migrateIfNeeded(defaults, domain: suite)
        XCTAssertEqual(defaults.string(forKey: AppStorageKeys.appearanceTheme), FadedTheme.faded.rawValue)
        XCTAssertEqual(defaults.string(forKey: AppStorageKeys.appearanceMode), FadedAppearance.light.rawValue)
        // An explicit choice must survive a subsequent launch.
        defaults.set(FadedAppearance.dark.rawValue, forKey: AppStorageKeys.appearanceMode)
        FadedTheme.migrateIfNeeded(defaults, domain: suite)
        XCTAssertEqual(defaults.string(forKey: AppStorageKeys.appearanceMode), FadedAppearance.dark.rawValue)
    }

    func testAppearanceMigrationKeepsLegacyManualModeAndOLEDChoice() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for (oldDark, expected) in [(true, FadedAppearance.dark), (false, .light)] {
            defaults.setPersistentDomain([
                AppStorageKeys.appFollowSystemAppearance: false,
                AppStorageKeys.appManualDarkMode: oldDark,
                AppStorageKeys.spacesTheme: FadedTheme.oled.rawValue
            ], forName: suite)
            FadedTheme.migrateIfNeeded(defaults, domain: suite)
            XCTAssertEqual(defaults.string(forKey: AppStorageKeys.appearanceMode), expected.rawValue)
            XCTAssertEqual(defaults.string(forKey: AppStorageKeys.appearanceTheme), FadedTheme.oled.rawValue)
        }
    }

    func testAppearanceMigrationDoesNotOverwriteRestoredModeWhenThemeIsMissing() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(FadedAppearance.system.rawValue, forKey: AppStorageKeys.appearanceMode)
        defaults.set(false, forKey: AppStorageKeys.appFollowSystemAppearance)
        defaults.set(false, forKey: AppStorageKeys.appManualDarkMode)
        FadedTheme.migrateIfNeeded(defaults, domain: suite)
        XCTAssertEqual(defaults.string(forKey: AppStorageKeys.appearanceMode), FadedAppearance.system.rawValue)
        XCTAssertEqual(defaults.string(forKey: AppStorageKeys.appearanceTheme), FadedTheme.faded.rawValue)
    }

    func testTextSizeFollowsThePhoneOrUsesABoundedExplicitChoice() {
        XCTAssertEqual(FadedTextSize(stored: 0).resolve(system: .accessibility3), .accessibility3)
        XCTAssertEqual(FadedTextSize(stored: 1).resolve(system: .small), .xLarge)
        XCTAssertEqual(FadedTextSize(stored: 5).resolve(system: .small), .accessibility2)
        XCTAssertEqual(FadedTextSize(stored: .nan), .system)
        XCTAssertEqual(FadedTextSize(stored: .infinity), .system)
        XCTAssertEqual(FadedTextSize(stored: -9), .system)
        XCTAssertEqual(FadedTextSize(stored: 999), .moreAccessible)
    }

    @MainActor func testWipeOnlyDeletesOwnFolders() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        let support = root.appendingPathComponent("Support", isDirectory: true)
        let temporary = root.appendingPathComponent("Temp", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let model = documents.appendingPathComponent("Models", isDirectory: true)
        let privateModels = support.appendingPathComponent(DolphinPhoneRuntime.storageRoot.lastPathComponent, isDirectory: true)
        let saved = support.appendingPathComponent("SavedVideos", isDirectory: true)
        let lumiScenes = support.appendingPathComponent(LumiSceneLibrary.directoryName, isDirectory: true)
        let keep = support.appendingPathComponent("OtherTool", isDirectory: true)
        let scratch = temporary.appendingPathComponent(StudioScratch.prefix + UUID().uuidString, isDirectory: true)
        let continuation = support.appendingPathComponent(PrivateStudioArchive.directoryName, isDirectory: true)
        for folder in [model, privateModels, saved, lumiScenes, continuation, keep, scratch] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let personal = documents.appendingPathComponent("Personlig.txt")
        let unrelatedPreview = temporary.appendingPathComponent("Sweat-min-fil.mp4")
        for file in [personal, unrelatedPreview] { try Data("behold".utf8).write(to: file) }
        try AppLocalReset.deleteOwnedData(documents: documents, support: support, temporary: temporary)
        for removed in [model, privateModels, saved, lumiScenes, continuation, scratch] {
            XCTAssertFalse(files.fileExists(atPath: removed.path))
        }
        for retained in [personal, unrelatedPreview, keep] { XCTAssertTrue(files.fileExists(atPath: retained.path)) }
    }

    @MainActor func testPrivateStudioResumeAndScopedDeletion() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let session = root.appendingPathComponent(PrivateStudioArchive.directoryName, isDirectory: true)
        let model = root.appendingPathComponent("Models", isDirectory: true)
        try files.createDirectory(at: model, withIntermediateDirectories: true)
        let archive = PrivateStudioArchive(root: session)
        XCTAssertNil(try archive.load())
        let turn = PrivateChatTurn(prompt: "Min besked", reply: "Svar")
        let card = LumiSceneCard(title: "En aftentur", setting: "Havnen")
        let photo = UUID(), generated = UUID()
        var state = PrivateStudioArchive.Snapshot(turns: [turn], issues: [turn.id: "Afbrudt"],
            draft: "Kladde", note: "Note", scene: card, imageDraft: "Havn", negative: "",
            model: "test", imageModel: "photo", idleMinutes: 5, images: ["billede.png": generated],
            details: ["billede.png": StudioImageDetails(favorite: true)], photos: [turn.id: photo])
        let bytes = [photo: Data([1]), generated: Data([2])]
        // Migration of a legacy index and its plaintext attachments.
        try files.createDirectory(at: session, withIntermediateDirectories: true)
        let indexURL = session.appendingPathComponent("session.json")
        let photoURL = session.appendingPathComponent(photo.uuidString)
        try JSONEncoder().encode(state).write(to: indexURL)
        for (id, data) in bytes { try data.write(to: session.appendingPathComponent(id.uuidString)) }
        XCTAssertEqual(try archive.load()?.1, bytes)
        let encryptedIndex = try Data(contentsOf: indexURL)
        XCTAssertNil(encryptedIndex.range(of: Data("Kladde".utf8)))
        let encryptedPhoto = try Data(contentsOf: photoURL)
        XCTAssertNotEqual(encryptedPhoto, bytes[photo])
        try Data(contentsOf: session.appendingPathComponent(generated.uuidString)).write(to: photoURL)
        XCTAssertThrowsError(try archive.load())
        try encryptedPhoto.write(to: photoURL)
        var alteredIndex = encryptedIndex
        alteredIndex[alteredIndex.count - 1] ^= 1
        try alteredIndex.write(to: indexURL)
        XCTAssertThrowsError(try archive.load())
        try encryptedIndex.write(to: indexURL)
        try archive.save(state, bytes: bytes)
        let (loaded, assets) = try XCTUnwrap(PrivateStudioArchive(root: session).load())
        XCTAssertEqual(loaded.turns.first?.id, turn.id)
        XCTAssertEqual(loaded.issues[turn.id], "Afbrudt")
        XCTAssertEqual(loaded.draft, "Kladde")
        XCTAssertEqual(loaded.scene, card)
        XCTAssertEqual(loaded.note, "Note")
        XCTAssertTrue(loaded.details["billede.png"]?.favorite == true)
        XCTAssertEqual(assets, bytes)
        XCTAssertEqual(try session.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        var invalid = state
        invalid.images = ["../image.png": generated]
        XCTAssertThrowsError(try archive.save(invalid, bytes: bytes))
        XCTAssertThrowsError(try archive.save(state, bytes: [:]))
        XCTAssertEqual(try archive.load()?.1, bytes)
        state.images = [:]
        state.details = [:]
        try archive.save(state, bytes: [photo: Data([1])])
        XCTAssertFalse(files.fileExists(atPath: session.appendingPathComponent(generated.uuidString).path))
        try files.removeItem(at: session.appendingPathComponent(photo.uuidString))
        XCTAssertThrowsError(try archive.load())
        try archive.clear()
        try archive.clear()
        XCTAssertNil(try archive.load())
        XCTAssertTrue(files.fileExists(atPath: model.path))
        try archive.save(state, bytes: [photo: Data([3])])
        XCTAssertEqual(try archive.load()?.1[photo], Data([3]))
    }

    func testLumiSceneRestoresCardInitiativeAndRecentDialogue() throws {
        let card = LumiSceneCard(title: " En aftentur ", lumiRole: "Guide", userRole: "Gæst",
                                 setting: "Ved havnen", mood: .romantic)
        let messages = (0..<20).map { index in
            LumiSceneMessage(role: index.isMultiple(of: 2) ? .user : .assistant, text: "Replik \(index)", language: "da-DK")
        }
        let saved = LumiSavedScene.snapshot(card: card, initiative: .lumi, language: "da-DK",
                                            messages: messages, draft: "Lad os gå videre")
        let encoded = try JSONEncoder().encode(saved)
        let restored = try JSONDecoder().decode(LumiSavedScene.self, from: encoded)
        XCTAssertTrue(restored.matches(saved))
        XCTAssertEqual(restored.id, card.id)
        XCTAssertEqual(restored.card.title, "En aftentur")
        XCTAssertEqual(restored.card.wire["setting"], "Ved havnen")
        XCTAssertEqual(restored.initiative, .lumi)
        XCTAssertEqual(restored.messages, Array(messages.suffix(16)))
        XCTAssertEqual(restored.draft, "Lad os gå videre")
    }
}

extension ContractTests {
    func testSearchFindsChatBotVideoAndFile() {
        let input: [FadedSearchRecord] = [
            .init(id: "chat", category: .chat, title: "Træning i morgen", destination: .chat(query: "Træning")),
            .init(id: "bot", category: .bot, title: "Scout", keywords: "træning", destination: .bot(id: UUID())),
            .init(id: "video", category: .video, title: "Træningsklip", destination: .video(jobID: "test-video")),
            .init(id: "file", category: .file, title: "Plan.md", detail: "træning", destination: .file(path: "Plan.md")),
        ]
        let matches = FadedSearchIndex(records: input).matches("TRÆNING")
        XCTAssertEqual(Set(matches.map(\.category)), Set([.chat, .bot, .video, .file]))
        XCTAssertTrue(FadedSearchIndex(records: input).matches(" ").isEmpty)
    }
}

final class ContractTests: XCTestCase {
    func testPairingQRRecognizesLocalAndTailscaleProfiles() throws {
        let home = try PairingQRCode.parse(#"{"version":1,"address":"192.168.1.42","token":"fixture-token"}"#)
        let remote = try PairingQRCode.parse(#"{"version":1,"address":"100.64.1.42","token":"fixture-token"}"#)
        XCTAssertEqual(try Server(home.address).profile, .home)
        XCTAssertEqual(try Server(remote.address).profile, .tailscale)
    }

    func testPairingQRRejectsPublicAddressesAndHeaderInjection() {
        for payload in [
            #"{"version":1,"address":"8.8.8.8","token":"fixture-token"}"#,
            #"{"version":1,"address":"http://192.168.1.42:8765/api/v1?token=x","token":"fixture-token"}"#,
            #"{"version":1,"address":"192.168.1.42","token":"a\r\nb"}"#,
            #"{"version":2,"address":"192.168.1.42","token":"fixture-token"}"#,
        ] { XCTAssertThrowsError(try PairingQRCode.parse(payload)) }
    }

    func testCodeBotRemovesOnlyOuterMarkdownFence() throws {
        let object = #"{"content":"keep ``` inside"}"#
        for reply in [object, "```json\n\(object)\n```", "```JSON\r\n\(object)\r\n```"] {
            let value = try JSONDecoder().decode([String: String].self, from: ModelJSON.payload(reply))
            XCTAssertEqual(value["content"], "keep ``` inside")
        }
        XCTAssertThrowsError(try JSONDecoder().decode([String: String].self, from: ModelJSON.payload("```json\n\(object)")))
    }

    func testRenderingStopsDirectV2ChatBeforeTheLLMRequest() async throws {
        let api = try stubAPI(address: "192.168.1.21")
        do {
            try await api.v2Chat(V2ChatRequest(message: "Hej")) { _ in XCTFail("Unexpected chat stream") }
            XCTFail("Expected the PC-busy error")
        } catch let APIError.http(status, _) {
            XCTAssertEqual(status, 503)
        }
    }

    func testUnavailableJobsListDoesNotBlockChat() async throws {
        let api = try stubAPI(address: "192.168.1.29")
        let received = RequestCounter()
        try await api.v2Chat(V2ChatRequest(message: "Hej")) { event in
            if event.type == .text && event.content == "Hej fra PC" {
                received.increment()
            }
        }
        XCTAssertEqual(received.count, 1)
    }

    func testModuleManifestRestrictsUntrustedTabDefinitions() throws {
        let json = #"{"version":1,"tabs":[{"id":"cards","title":"Kortsamling","kind":"cards"},{"id":"../health","title":"Sikkerhed","kind":"information"},{"id":"script","title":"Ny","kind":"web"}]}"#
        let manifest = try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.version, 1)
        XCTAssertEqual(manifest.tabs.filter(\.supported).map(\.id), ["cards"])
    }

    func testShortModuleIDsUseAuthenticatedModuleRoutes() async throws {
        let api = try stubAPI()
        let cards = try await api.moduleCards("cards")
        let information = try await api.moduleInformation("a")
        XCTAssertTrue(cards.cards.isEmpty)
        XCTAssertEqual(information.text, "Lokal information")
        do {
            _ = try await api.moduleInformation("../health")
            XCTFail("Expected a rejected module ID")
        } catch V2Failure.invalidInput {}
    }

    func testClipKeepsV1ShapeAndAcceptsFutureFolderMetadata() throws {
        let old = try JSONDecoder().decode(Clip.self, from: Data(#"{"id":"clip-one","name":"game.mp4","duration_seconds":12,"width":1920,"height":1080}"#.utf8))
        XCTAssertNil(old.folderName)
        XCTAssertNil(old.timestamp)
        let newer = try JSONDecoder().decode(Clip.self, from: Data(#"{"id":"clip-two","name":"match.mp4","duration_seconds":15,"width":1920,"height":1080,"folderName":"Fortnite","timestamp":"2026-11-08T12:00:00Z"}"#.utf8))
        XCTAssertEqual(newer.folderName, "Fortnite")
    }
    func testV2GameFoldersDecodeWithoutChangingClipIDs() throws {
        let roots = try JSONDecoder().decode(V2ClipRoots.self, from: Data(#"{"roots":[{"id":"0","label":"Fortnite","file_count":101,"ready":true,"indexing":false}]}"#.utf8))
        XCTAssertEqual(roots.roots.first?.label, "Fortnite")
        let page = try JSONDecoder().decode(V2ClipPage.self, from: Data(#"{"root_id":"0","label":"Fortnite","clips":[{"id":"opaque123","name":"fight.mp4","duration_seconds":25,"width":1920,"height":1080}],"next_cursor":null,"ready":true,"indexing":false}"#.utf8))
        XCTAssertEqual(page.clips.first?.id, "opaque123")
        XCTAssertNil(page.clips.first?.folderName)
    }
    func testOldBotProfilesRemainReadableAfterProfileUpgrade() throws {
        let data = Data(#"{"id":"7C9E6679-7425-40DE-944B-E07FC1F90AE7","name":"Nova","color":"Blå","prompt":"Vær varm","voice":"da-DK","sprite":null,"personality":"Omsorgsfuld"}"#.utf8)
        let bot = try JSONDecoder().decode(VillageBot.self, from: data)
        XCTAssertEqual(bot.name, "Nova")
        XCTAssertEqual(bot.notifications ?? true, true)
        XCTAssertEqual(bot.voiceRate ?? 1.0, 1.0)
    }

    func testPCImageFallbackUsesAuthenticatedPNGRoute() async throws {
        let api = try stubAPI()
        let data = try await api.v2GenerateImage(prompt: "Blue star")
        XCTAssertTrue(data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
    }

    func testCodeWorkspaceContractModelsDecode() throws {
        let snapshot = try JSONDecoder().decode(V2CodeWorkspace.self, from: Data(#"""
        {"files":[{"path":"notes/plan.md","size":42,"updated_at":"2026-11-07T09:00:00Z"}],"max_files":100}
        """#.utf8))
        XCTAssertEqual(snapshot.files.first?.path, "notes/plan.md")
        XCTAssertEqual(snapshot.max_files, 100)

        let proposal = try JSONDecoder().decode(V2CodeProposal.self, from: Data(#"""
        {"change_id":"7c9e6679-7425-40de-944b-e07fc1f90ae7","path":"notes/plan.md","diff":"--- før","requires_approval":true}
        """#.utf8))
        XCTAssertTrue(proposal.requires_approval)
        XCTAssertEqual(proposal.path, "notes/plan.md")
    }

    func testPhoneRoutingKeepsPCWorkAndLongContextOnServer() {
        XCTAssertFalse(PhoneModels.prefersPC("Hvad er fotosyntese?", previousCharacters: 0))
        XCTAssertTrue(PhoneModels.prefersPC("Lav et roast-klip af den nyeste optagelse", previousCharacters: 0))
        XCTAssertTrue(PhoneModels.prefersPC("Fortsæt", previousCharacters: 3_000))
    }
    func testV2ChatKeepsQueueStatusAndCompletionMetadata() throws {
        let stream = """
        data: {"type":"tool_status","content":"Venter på modelplads."}

        data: {"type":"text","content":"Kort svar."}

        data: {"type":"done","content":"","message_id":"msg-1","model_id":"qwen25-7b"}


        """
        var parser = V2ChatParser()
        var events: [V2ChatEvent] = []
        for byte in stream.utf8 {
            if let event = try parser.feed(byte) { events.append(event) }
        }
        XCTAssertEqual(events.map(\.type), [.tool_status, .text, .done])
        XCTAssertEqual(events.last?.model_id, "qwen25-7b")
        XCTAssertEqual(events.last?.message_id, "msg-1")
        XCTAssertNil(events.last?.usage)
        XCTAssertNoThrow(try parser.end())
        XCTAssertThrowsError(try V2ChatParser().end())
    }

    func testV2ChatRequestEncodesOnlySupportedFields() throws {
        let request = try V2ChatRequest(message: "  Hej  ", sessionID: "phone-1")
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request))
        let fields = try XCTUnwrap(body as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["message", "session_id", "request_id"])
        XCTAssertEqual(fields["message"] as? String, "Hej")
        XCTAssertThrowsError(try V2ChatRequest(message: " ", sessionID: "phone-1"))
        XCTAssertThrowsError(try V2ChatRequest(message: "Hej", sessionID: "phone/1"))
    }
    func testTailscaleRangeAndPublicAddressRejection() throws {
        for ip in ["100.64.0.0", "100.100.1.5", "100.127.255.255"] {
            XCTAssertEqual(try Server(ip).profile, .tailscale)
            XCTAssertEqual(try Server("http://\(ip):8765/api/v1").profile, .tailscale)
        }
        for ip in ["100.63.255.255", "100.128.0.0", "100.1.2.3", "8.8.8.8"] {
            XCTAssertThrowsError(try Server(ip))
        }
        XCTAssertEqual(try Server("192.168.1.50").profile, .home)
    }

    @MainActor func testLegacyHomeAddressMigratesWithoutReplacingExternalProfile() throws {
        let suite = "Tests.profiles.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("192.168.1.50", forKey: Pairing.addressKey)
        defaults.set("100.100.1.5", forKey: ConnectionProfile.tailscale.storageKey)
        let model = Model(api: MockAPI(), defaults: defaults)
        XCTAssertEqual(model.activeProfile, .home)
        XCTAssertEqual(model.savedAddresses[.home], "192.168.1.50")
        XCTAssertEqual(model.savedAddresses[.tailscale], "100.100.1.5")
    }
    func testSSEAcrossBytesAndLineEndings() throws {
        let frames = [
            ": heartbeat\r\n\r\n",
            "data: {\"type\":\"tool_status\",\r\ndata: \"content\":\"Søger…\"}\r\n\r\n",
            "data: {\"type\":\"future\",\"content\":\"ignored\"}\n\n",
            "data: {\"type\":\"text\",\"content\":\"Rød grød\"}\n\n",
            "data: {\"type\":\"done\",\"content\":\"do not append\"}\n\n",
            "data: {\"type\":\"text\",\"content\":\"too late\"}\n\n"
        ]
        var parser = ChatSSEParser()
        var events: [ChatEvent] = []
        for byte in frames.joined().utf8 {
            if let event = try parser.feed(byte) { events.append(event) }
        }
        XCTAssertEqual(events.map(\.type), ["tool_status", "text", "done"])
        XCTAssertEqual(events.prefix(2).map(\.content), ["Søger…", "Rød grød"])
        XCTAssertNoThrow(try parser.end())
    }

    func testChatEOFWithoutDoneIsInterrupted() throws {
        var parser = ChatSSEParser()
        for byte in "data: {\"type\":\"text\",\"content\":\"Delvist\"}\n\n".utf8 {
            _ = try parser.feed(byte)
        }
        XCTAssertThrowsError(try parser.end()) { XCTAssertEqual($0 as? ChatFailure, .interrupted) }
    }

    func testChatPOSTStopsLocallyDuringStream() async throws {
        let api = try stubAPI()
        let task = Task {
            try await api.chat(ChatRequest(message: "Hej", session_id: UUID())) { event in
                XCTAssertEqual(event.type, "tool_status")
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            try await task.value
            XCTFail("Expected local cancellation")
        } catch is CancellationError {}
    }

    func testChatRejectsJSONAndMapsHTTPFailures() throws {
        XCTAssertNoThrow(try ChatFailure.validate(status: 200, mime: "text/event-stream"))
        let cases: [(Int, ChatFailure)] = [
            (401, .unauthorized), (403, .originRejected), (422, .invalidRequest),
            (503, .rejected), (200, .rejected)
        ]
        for (status, expected) in cases {
            XCTAssertThrowsError(try ChatFailure.validate(status: status, mime: "application/json")) {
                XCTAssertEqual($0 as? ChatFailure, expected)
            }
        }
    }

    @MainActor func testSavedLiveConnectionDoesNotFallBackToDemo() async throws {
        let suite = "Tests.live.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("unconfigured-test-address", forKey: Pairing.addressKey)
        let model = Model(defaults: defaults)
        await model.refresh()
        XCTAssertFalse(model.isDemo)
        XCTAssertTrue(model.clips.isEmpty)
        await model.useDemo()
        XCTAssertTrue(model.isDemo)
        XCTAssertFalse(model.clips.isEmpty)
    }
    private let fixture = """
    {"id":"job-example","clip_id":"clip-example","mood":"hype","status":"completed",
    "progress":1,"message":"Ready","warnings":[],"created_at":"2026-11-06T16:00:00Z",
    "updated_at":"2026-11-06T16:00:01.123Z","output_url":"/api/v1/jobs/job-example/video","error":null}
    """

    func testJobDecodingAndDates() throws {
        let job = try contractDecoder().decode(Job.self, from: Data(fixture.utf8))
        XCTAssertEqual(job.status, .completed)
        XCTAssertEqual(job.updated_at.timeIntervalSince(job.created_at), 1.123, accuracy: 0.001)
        XCTAssertFalse(job.status.active)
        XCTAssertThrowsError(try contractDecoder().decode(Job.self, from: Data("{}".utf8)))
    }

    func testOutputResolutionAndOriginRestriction() throws {
        let server = try Server("192.168.1.20")
        var job = try contractDecoder().decode(Job.self, from: Data(fixture.utf8))
        XCTAssertEqual(try server.videoURL(job).absoluteString,
                       "http://192.168.1.20:8765/api/v1/jobs/job-example/video")
        for path in ["//example.org/api/v1/jobs/job-example/video", "C:/out.mp4",
                     "/api/v1/jobs/other/video", "/api/v1/jobs/job-example/video?token=x"] {
            job.output_url = path
            XCTAssertThrowsError(try server.videoURL(job))
        }
        XCTAssertThrowsError(try Server("8.8.8.8"))
        XCTAssertThrowsError(try Server("192.168.1.20:8765"))
        XCTAssertEqual(try Server("http://192.168.1.20:8765/api/v1").address, server.address)
        XCTAssertThrowsError(try Server("http://8.8.8.8:8765/api/v1"))
        XCTAssertThrowsError(try Server("http://192.168.1.20:8765/api/v1?token=x"))
        XCTAssertThrowsError(try Server.segment("id/with?symbols"))
    }

    func testBatchValidation() throws {
        let options = Options()
        XCTAssertEqual(options.roi.y, 0.62)
        XCTAssertFalse(options.denoise)
        XCTAssertThrowsError(try Batch(clip_ids: ["short"], mood: .hype, options: options).validate(limit: 10))
        let batch = Batch(clip_ids: ["clip-first", "clip-second"], mood: .funnyNPC, options: options)
        XCTAssertNoThrow(try batch.validate(limit: 2))
        XCTAssertThrowsError(try batch.validate(limit: 1))
        XCTAssertThrowsError(try Batch(clip_ids: ["clip-first", "clip-first"], mood: .hype, options: options).validate(limit: 10))
        let bad = Options(roi: ROI(x: 0.8, y: 0, width: 0.5, height: 1))
        XCTAssertThrowsError(try Batch(clip_ids: ["clip-first"], mood: .hype, options: bad).validate(limit: 10))
        let data = try JSONEncoder().encode(batch)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["clip_ids"] as? [String], ["clip-first", "clip-second"])
        XCTAssertEqual(json["mood"] as? String, "funny_npc")
    }

    func testMockJobsRunInSequenceAndCancellationIsIdempotent() async throws {
        let clock = TestClock()
        let api = MockAPI(now: { clock.date })
        let batch = Batch(clip_ids: ["demo-arena", "demo-final"], mood: .roast, options: Options())
        let jobs = try await api.submit(batch).jobs
        XCTAssertEqual(jobs.map(\.status), [.queued, .queued])
        clock.seconds = 4
        let mid = await api.jobs().jobs
        XCTAssertEqual(mid.map(\.status), [.queued, .synthesizing])
        XCTAssertEqual(mid[1].progress, 0.60)
        clock.seconds = 9
        let next = await api.jobs().jobs
        XCTAssertEqual(next.map(\.status), [.analyzing, .completed])
        XCTAssertNotNil(next[1].output_url)
        let stopped = try await api.cancel(jobs[1].id)
        let repeated = try await api.cancel(jobs[1].id)
        XCTAssertEqual(stopped.status, .cancelled)
        XCTAssertEqual(repeated.updated_at, stopped.updated_at)
    }

    func testHTTPHeadersAndErrorEnvelopes() async throws {
        let api = try stubAPI()
        let health = try await api.health()
        XCTAssertEqual(health.api_version, "1")
        for code in [401, 404, 409, 422, 503] {
            do {
                _ = try await api.job("http-status-\(code)")
                XCTFail("Expected HTTP failure")
            } catch APIError.http(let actual, let problem) {
                XCTAssertEqual(actual, code)
                XCTAssertEqual(problem?.message, "[skjult]")
            }
        }
        do {
            _ = try await api.clips()
            XCTFail("Expected malformed JSON")
        } catch APIError.malformed {}
    }

    func testPOSTUsesContractAndExpects202() async throws {
        let api = try stubAPI()
        let result = try await api.submit(Batch(clip_ids: ["clip-one", "clip-two"], mood: .hype, options: Options()))
        XCTAssertEqual(result.jobs.map(\.clip_id), ["clip-one", "clip-two"])
        XCTAssertEqual(result.jobs.map(\.status), [.queued, .queued])
    }

    @MainActor func testAmbiguousBatchReconcilesWithoutRetry() async {
        let api = UncertainAPI()
        let suite = "Tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Model(api: api, defaults: defaults)
        await model.refresh()
        for clip in model.clips { model.toggle(clip) }
        XCTAssertTrue(model.canSubmit, "Optional demo dependencies must not block a batch")
        await model.submit(.hype)
        await model.submit(.hype)
        let submissions = await api.submissions
        let reads = await api.reads
        XCTAssertEqual(submissions, 1)
        XCTAssertEqual(reads, 2)
        XCTAssertTrue(model.uncertain)
        XCTAssertFalse(model.canSubmit)
        await model.acknowledgeAfterReview()
        XCTAssertFalse(model.uncertain)
        XCTAssertTrue(model.selected.isEmpty)
    }

    @MainActor func testBulkClipSelectionCanBeCleared() async {
        let model = Model(api: MockAPI())
        await model.refresh()
        model.select(model.clips)
        XCTAssertEqual(model.selected.count, min(model.clips.count, model.capabilities?.limit ?? 0))
        model.clearSelection()
        XCTAssertTrue(model.selected.isEmpty)
    }

    @MainActor func testV2FolderSelectionSurvivesLiveRefreshAndStartsV1Batch() async throws {
        let api = try stubAPI()
        let suite = "Tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Model(api: api, defaults: defaults)
        await model.refresh()
        XCTAssertTrue(model.connected, "The stub V1 clip listing returns malformed JSON and must not run on refresh")
        XCTAssertTrue(model.clips.isEmpty)

        let folder = try await api.v2ClipPage(rootID: "2")
        model.select(folder.clips)
        await model.refresh()
        XCTAssertEqual(model.selected, Set(["clip-one", "clip-two"]))

        let unsupported = await model.submit(.roast)
        XCTAssertFalse(unsupported)
        let accepted = await model.submit(.hype)
        XCTAssertTrue(accepted)
        XCTAssertEqual(model.jobs.map(\.clip_id), ["clip-one", "clip-two"])
        XCTAssertTrue(model.selected.isEmpty)
    }

    @MainActor func testOfflineVideoDraftAndClaimSurviveRelaunch() async throws {
        for host in ["192.168.1.20", "192.168.1.24"] {
            let api = try stubAPI(address: host)
            let suite = "Tests.\(UUID())"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
            defaults.set(host, forKey: Pairing.addressKey)

            let first = Model(api: api, defaults: defaults, videoStateDirectory: directory)
            await first.refresh()
            let folder = try await api.v2ClipPage(rootID: "2")
            first.includeFolderClips(folder.clips, folderID: folder.root_id)
            first.select(folder.clips)
            first.rememberVideoFolder(folder.root_id)
            first.rememberVideoMood(.roast)

            let offline = Model(api: api, defaults: defaults, videoStateDirectory: directory)
            XCTAssertEqual(offline.selected, Set(["clip-one", "clip-two"]))
            XCTAssertEqual(offline.lastVideoFolder, "2")
            XCTAssertEqual(offline.lastVideoMood, .roast)
            XCTAssertTrue(offline.queueVideoOffline(.hype))
            XCTAssertTrue(offline.selected.isEmpty)

            let reconnecting = Model(api: api, defaults: defaults, videoStateDirectory: directory)
            XCTAssertEqual(reconnecting.videoOutbox.first?.state, .waiting)
            await reconnecting.refresh()
            let before = Stub.timedOutVideoPosts.count
            await reconnecting.deliverQueuedVideos()
            if host == "192.168.1.24" {
                XCTAssertTrue(reconnecting.uncertain)
                XCTAssertEqual(reconnecting.videoOutbox.first?.state, .attempted)
                let reopened = Model(api: api, defaults: defaults, videoStateDirectory: directory)
                await reopened.refresh()
                await reopened.deliverQueuedVideos()
                XCTAssertTrue(reopened.uncertain)
                XCTAssertEqual(Stub.timedOutVideoPosts.count, before + 1)
                await reopened.acknowledgeAfterReview()
                XCTAssertTrue(reopened.videoOutbox.isEmpty)
            } else {
                XCTAssertEqual(reconnecting.jobs.map(\.clip_id), ["clip-one", "clip-two"])
                XCTAssertTrue(reconnecting.videoOutbox.isEmpty)
            }
            defaults.set("192.168.1.25", forKey: Pairing.addressKey)
            let other = Model(api: try stubAPI(address: "192.168.1.25"), defaults: defaults, videoStateDirectory: directory)
            XCTAssertTrue(other.selected.isEmpty)
            XCTAssertTrue(other.videoOutbox.isEmpty)
            XCTAssertNil(other.lastVideoFolder)
        }
    }

    @MainActor func testOfflineVideoDoesNotSendAfterSameAddressIsPairedAgain() async throws {
        let host = "192.168.1.20"
        let api = try stubAPI(address: host)
        let suite = "Tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        defaults.set(host, forKey: Pairing.addressKey)

        let first = Model(api: api, defaults: defaults, videoStateDirectory: directory)
        await first.refresh()
        let folder = try await api.v2ClipPage(rootID: "2")
        first.includeFolderClips(folder.clips, folderID: folder.root_id)
        first.select(folder.clips)
        let offline = Model(api: api, defaults: defaults, videoStateDirectory: directory)
        XCTAssertTrue(offline.queueVideoOffline(.hype))
        let stored = try String(contentsOf: directory.appending(path: host + ".json"), encoding: .utf8)
        XCTAssertFalse(stored.contains("test-only-token"))

        let replacementAPI = try stubAPI(address: host, token: "test-replacement-token")
        let rePaired = Model(api: replacementAPI, defaults: defaults, videoStateDirectory: directory)
        await rePaired.refresh()
        XCTAssertTrue(rePaired.connected)
        await rePaired.deliverQueuedVideos()
        XCTAssertTrue(rePaired.jobs.isEmpty)
        XCTAssertEqual(rePaired.videoOutbox.first?.state, .rejected)
        let queued = try XCTUnwrap(rePaired.videoOutbox.first)
        rePaired.removeQueuedVideo(queued.id)
        XCTAssertTrue(rePaired.videoOutbox.isEmpty)
    }

    @MainActor func testIncompatibleVersionPreventsSubmission() async {
        let model = Model(api: UncertainAPI(version: "2"))
        await model.refresh()
        guard case .version? = model.error else { return XCTFail("Expected version error") }
        XCTAssertFalse(model.canSubmit)
    }

    private func stubAPI(address: String = "192.168.1.20", token: String = "test-only-token") throws -> LiveAPI {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return try LiveAPI(server: Server(address), token: token, configuration: configuration)
    }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Double = 0
    var seconds: Double {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
    var date: Date { Date(timeIntervalSince1970: seconds) }
}

private final class Stub: URLProtocol {
    static let timedOutVideoPosts = RequestCounter()
    static let timedOutChatPosts = RequestCounter()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let auth = request.value(forHTTPHeaderField: "Authorization")
        if url.host == "192.168.1.24", url.path == "/api/v1/jobs", request.httpMethod == "POST" {
            Self.timedOutVideoPosts.increment()
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        if url.host == "192.168.1.27", url.path == "/api/v2/chat", request.httpMethod == "POST", auth == "Bearer test-only-token" {
            Self.timedOutChatPosts.increment()
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        if url.path == "/api/v2/images/generate", request.httpMethod == "POST",
           auth == "Bearer test-only-token", request.url?.host == "192.168.1.20" {
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": "image/png"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data([137, 80, 78, 71, 13, 10, 26, 10, 0]))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let status: Int
        let body: String
        var mime = "application/json"
        if url.path == "/api/v1/health", auth == nil {
            status = 200; body = #"{"api_version":"1","status":"ok"}"#
        } else if auth != "Bearer test-only-token" && auth != "Bearer test-replacement-token" {
            status = 500; body = "{}"
        } else if url.path == "/api/modules/v1/tabs/cards", request.httpMethod == "GET" {
            status = 200; body = #"{"cards":[]}"#
        } else if url.path == "/api/modules/v1/tabs/a", request.httpMethod == "GET" {
            status = 200; body = #"{"text":"Lokal information"}"#
        } else if url.path == "/api/v1/capabilities" {
            status = 200
            body = #"{"moods":["hype"],"max_batch_size":10,"features":{"upload":false,"cancel":true,"range_preview":false},"dependencies":[]}"#
        } else if url.path == "/api/v2/clips", url.query == "root_id=2&limit=100" {
            status = 200
            body = #"{"root_id":"2","label":"Fortnite","clips":[{"id":"clip-one","name":"one.mp4","duration_seconds":10,"width":1920,"height":1080},{"id":"clip-two","name":"two.mp4","duration_seconds":20,"width":1920,"height":1080}],"next_cursor":null,"ready":true,"indexing":false}"#
        } else if url.path == "/api/v2/models", url.host == "192.168.1.27" {
            status = 200
            body = #"{"default_model_id":"qwen","models":[{"id":"qwen","label":"Qwen","available":true,"loaded":true,"capabilities":["chat"]}]}"#
        } else if url.path == "/api/v1/clips" {
            status = 200; body = "bad JSON"
        } else if url.path == "/api/v1/jobs", request.httpMethod == "GET", url.host == "192.168.1.29" {
            status = 503; body = "{}"
        } else if url.path == "/api/v1/jobs", request.httpMethod == "GET" {
            status = 200
            body = url.host == "192.168.1.21" ? #"{"jobs":[{"id":"job-render","clip_id":"clip-one","mood":"hype","status":"rendering","progress":0.8,"message":"Rendering","warnings":[],"created_at":"2026-11-06T16:00:00Z","updated_at":"2026-11-06T16:00:00Z","output_url":null,"error":null}]}"# : #"{"jobs":[]}"#
        } else if url.path == "/api/v2/chat", request.httpMethod == "POST", url.host == "192.168.1.29" {
            status = 200
            mime = "text/event-stream"
            body = "data: {\"type\":\"text\",\"content\":\"Hej fra PC\"}\n\ndata: {\"type\":\"done\",\"content\":\"\",\"message_id\":\"test-message\",\"model_id\":\"test-model\"}\n\n"
        } else if url.path == "/api/v1/chat", request.httpMethod == "POST",
                  request.value(forHTTPHeaderField: "Accept") == "text/event-stream" {
            status = 200
            mime = "text/event-stream"
            body = "data: {\"type\":\"tool_status\",\"content\":\"Søger\"}\n\ndata: {\"type\":\"done\",\"content\":\"\"}\n\n"
        } else if url.path == "/api/v1/jobs", request.httpMethod == "POST",
                  request.value(forHTTPHeaderField: "Content-Type") == "application/json" {
            status = 202
            let jobs = ["clip-one", "clip-two"].map { id in
                """
                {"id":"job-\(id)","clip_id":"\(id)","mood":"hype","status":"queued","progress":0,
                "message":"Waiting","warnings":[],"created_at":"2026-11-06T16:00:00Z",
                "updated_at":"2026-11-06T16:00:00Z","output_url":null,"error":null}
                """
            }
            body = "{\"jobs\":[" + jobs.joined(separator: ",") + "]}"
        } else {
            status = Int(url.lastPathComponent.split(separator: "-").last ?? "") ?? 500
            body = #"{"error":{"code":"TEST","message":"test-only-token"}}"#
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": mime])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class RequestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increment() { lock.withLock { value += 1 } }
}

private actor UncertainAPI: SweatAPI {
    let version: String
    let mock = MockAPI()
    var submissions = 0
    var reads = 0
    init(version: String = "1") { self.version = version }
    func health() -> Health { Health(api_version: version, status: "ok") }
    func capabilities() async -> Capabilities { await mock.capabilities() }
    func clips() async -> Clips { await mock.clips() }
    func jobs() async -> Jobs { reads += 1; return await mock.jobs() }
    func job(_ id: String) async throws -> Job { try await mock.job(id) }
    func submit(_ batch: Batch) async throws -> Jobs {
        submissions += 1
        _ = try await mock.submit(batch)
        throw APIError.transport(URLError.timedOut.rawValue)
    }
    func cancel(_ id: String) async throws -> Job { try await mock.cancel(id) }
    func video(_ job: Job) async throws -> URL { try await mock.video(job) }
}

extension ContractTests {
    func testWorkspacePatchEditsLongFileWithoutChangingOtherLines() throws {
        let before = Array(repeating: "// eksisterende linje\r\n", count: 110).joined()
        let source = before + "let value = 3\r\nlet stillHere = true\r\n"
        let context = try WorkspacePatch.context(goal: "Set value to 4", path: "File.swift",
                                                 source: source, firstLine: 111)
        XCTAssertEqual(context.lines, 110..<112)
        XCTAssertLessThanOrEqual(context.prompt.unicodeScalars.count, 2_000)
        let diff = """
        --- a/File.swift
        +++ b/File.swift
        @@ -111,2 +111,2 @@
        -let value = 3
        +let value = 4
         let stillHere = true
        """
        let patched = try WorkspacePatch.applying(diff, to: source, path: "File.swift", within: context.lines)
        XCTAssertEqual(Array(patched.utf8), Array((before + "let value = 4\r\nlet stillHere = true\r\n").utf8))
    }

    func testWorkspacePatchPreservesMissingFinalNewline() throws {
        let diff = #"""
        --- a/File.txt
        +++ b/File.txt
        @@ -2 +2 @@
        -gammel
        \ No newline at end of file
        +ny
        \ No newline at end of file
        """#
        XCTAssertEqual(try WorkspacePatch.applying(diff, to: "behold\ngammel", path: "File.txt", within: 1..<2),
                       "behold\nny")
    }

    func testWorkspacePatchRejectsWrongPathRangeAndContext() {
        let diff = "--- a/File.txt\n+++ b/File.txt\n@@ -2 +2 @@\n-gammel\n+ny\n"
        for (source, path, window) in [
            ("behold\ngammel\n", "Other.txt", 1..<2),
            ("behold\ngammel\n", "File.txt", 0..<1),
            ("behold\nændret\n", "File.txt", 1..<2),
        ] {
            XCTAssertThrowsError(try WorkspacePatch.applying(diff, to: source, path: path, within: window))
        }
        let invalidCount = diff.replacingOccurrences(of: "+2 @@", with: "+2,2 @@")
        XCTAssertThrowsError(try WorkspacePatch.applying(invalidCount, to: "behold\ngammel\n", path: "File.txt", within: 1..<2))
        XCTAssertThrowsError(try WorkspacePatch.applying(diff + diff, to: "behold\ngammel\n", path: "File.txt", within: 1..<2))
    }

    func testWorkspacePatchSupportsZeroCountInsertionAndMultipleHunks() throws {
        let diff = """
        --- a/File.txt
        +++ b/File.txt
        @@ -0,0 +1 @@
        +prefix
        @@ -3 +4 @@
        -third
        +new
        """
        XCTAssertEqual(try WorkspacePatch.applying(diff, to: "first\nsecond\nthird\n",
                                                  path: "File.txt", within: 0..<3), "prefix\nfirst\nsecond\nnew\n")
    }
}

extension ContractTests {
    func testGrokRequestUsesOnlyFixedHTTPSAndDisablesResponseStorage() throws {
        let key = "fixture-cloud-secret"
        let request = try GrokAPI.request(input: [.init(role: .user, content: "Test \(key)")], key: key)
        XCTAssertEqual(request.url?.absoluteString, "https://api.x.ai/v1/responses")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(key)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        let bytes = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "grok-4.7")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual((body["input"] as? [[String: String]])?.first?["content"], "Test [skjult]")
        XCTAssertThrowsError(try GrokAPI.request(input: [], key: "bad\nheader"))
    }

    func testGrokParserStreamsUnicodeAndRequiresCompletion() throws {
        let frames = "event: response.created\r\ndata: {\"type\":\"response.created\"}\r\n\r\n"
            + "data: {\"type\":\"future_event\",\"delta\":{}}\n\n"
            + "data: {\"type\":\"response.output_text.delta\",\"delta\":\"Hej æøå\"}\r\n\r\n"
        var parser = GrokResponsesParser()
        let chunks = try frames.utf8.compactMap { try parser.feed($0) }
        XCTAssertEqual(chunks, ["Hej æøå"])
        XCTAssertThrowsError(try parser.end()) { XCTAssertEqual($0 as? GrokFailure, .interrupted) }
        for byte in "data: {\"type\":\"response.completed\"}\n\n".utf8 { _ = try parser.feed(byte) }
        XCTAssertNoThrow(try parser.end())
    }

    func testGrokInterruptionsAndStreamingKeyRedaction() throws {
        var parser = GrokResponsesParser()
        XCTAssertThrowsError(try "data: {\"type\":\"response.incomplete\"}\n\n".utf8.forEach { _ = try parser.feed($0) }) {
            XCTAssertEqual($0 as? GrokFailure, .interrupted)
        }
        XCTAssertEqual(GrokAPI.redacted("Hej, fixture-", key: "fixture-secret", streaming: true), "Hej, ")
        XCTAssertEqual(GrokAPI.redacted("Hej, fixture-secret", key: "fixture-secret", streaming: false), "Hej, [skjult]")
    }
}

extension ContractTests {
    @MainActor func testPCChatOutboxClaimSurvivesRelaunchAndCannotReplay() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "queue.json")
        let first = PCChatOutbox(file: file)
        let home = "192.168.1.42"
        let external = "100.64.1.42"
        let target = "original-credential-fixture"
        let replacement = "replacement-credential-fixture"
        let session = UUID()
        let record = try first.enqueue(address: home, targetID: target, prompt: "Søg", message: "Søg i noter",
                                       sessionID: session, modelID: "qwen")
        XCTAssertEqual(first.pendingCount(for: home, targetID: target), 1)
        XCTAssertEqual(first.pendingCount(for: external, targetID: target), 0)
        XCTAssertEqual(first.pendingCount(for: home, targetID: replacement), 0)
        XCTAssertEqual(first.reviewCount(for: home, targetID: replacement), 1)
        XCTAssertNil(try first.claim(record.id, for: external, targetID: target))
        XCTAssertNil(try first.claim(record.id, for: home, targetID: replacement))
        let attempt = try XCTUnwrap(first.claim(record.id, for: home, targetID: target))
        let request = try attempt.request()
        XCTAssertEqual(request.request_id, record.id)
        XCTAssertEqual(request.session_id, session.uuidString)
        XCTAssertEqual(request.message, "Søg i noter")
        XCTAssertEqual(request.model_id, "qwen")

        let reopened = PCChatOutbox(file: file)
        XCTAssertNil(try reopened.claim(record.id, for: home, targetID: target))
        XCTAssertEqual(reopened.reviewCount(for: home, targetID: target), 1)
        XCTAssertEqual(try reopened.entries(for: home).first?.state, .attempted)
        try reopened.complete(record.id, for: home, targetID: target, reply: "Noterne er fundet.")
        XCTAssertNil(try reopened.claim(record.id, for: home, targetID: target))
        XCTAssertEqual(try reopened.entries(for: home).first?.reply, "Noterne er fundet.")
        XCTAssertEqual(try reopened.entries(for: home).first?.state, .completed)
    }

    @MainActor func testTaskHandoffStaysWithOneTaskRevisionAndOriginalPC() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "queue.json")
        let outbox = PCChatOutbox(file: file)
        let task = UUID(), owner = UUID(), other = UUID()
        let origin = PCChatOutbox.TaskOrigin(taskID: task, owner: owner, revision: 1)
        let home = "192.168.1.42", target = "paired-fixture"
        let text = "Sammenlign kun det valgte uddrag."
        let entry = try outbox.enqueueHandoff(origin, address: home, targetID: target, text: text)
        XCTAssertTrue(try outbox.entries(for: home).isEmpty)
        XCTAssertEqual(outbox.pendingCount(for: home, targetID: target), 1)
        XCTAssertTrue(try outbox.handoffs(taskID: task, owner: other).isEmpty)
        XCTAssertThrowsError(try outbox.enqueueHandoff(origin, address: "100.64.1.42", targetID: "another-pairing", text: text))
        XCTAssertNil(try outbox.claim(entry.id, for: home, targetID: "another-pairing"))
        let attempt = try XCTUnwrap(outbox.claim(entry.id, for: home, targetID: target))
        XCTAssertEqual(try attempt.request().message, text)
        XCTAssertEqual(try attempt.request().session_id, entry.sessionID.uuidString)
        XCTAssertNil(try attempt.request().image)
        XCTAssertFalse(try outbox.retry(entry.id, for: home, targetID: target))
        try outbox.complete(entry.id, for: home, targetID: target, reply: "Kontrolleret på PC")
        let reopened = PCChatOutbox(file: file)
        XCTAssertEqual(try reopened.handoffs(taskID: task, owner: owner).first?.reply, "Kontrolleret på PC")
        try reopened.remove([entry.id], for: home)
        XCTAssertEqual(try reopened.handoffs(taskID: task, owner: owner).count, 1)
        try reopened.removeHandoff(entry.id, origin: origin)
        let removed = try XCTUnwrap(reopened.handoffs(taskID: task, owner: owner).first)
        XCTAssertEqual(removed.state, .removed)
        XCTAssertTrue(removed.message.isEmpty)
        XCTAssertNil(removed.reply)
        XCTAssertThrowsError(try reopened.enqueueHandoff(origin, address: home, targetID: target, text: text))
        let next = PCChatOutbox.TaskOrigin(taskID: task, owner: owner, revision: 2)
        let waiting = try reopened.enqueueHandoff(next, address: home, targetID: target, text: text)
        try reopened.removeHandoff(waiting.id, origin: next)
        XCTAssertNil(try reopened.claim(waiting.id, for: home, targetID: target))
        try reopened.removeHandoffs(taskID: task, owner: owner)
        XCTAssertTrue(try reopened.handoffs(taskID: task, owner: owner).isEmpty)
    }

    @MainActor func testPCChatOutboxOnlyTreatsNetworkFailureAsOffline() {
        XCTAssertTrue(PCChatOutbox.confirmedOffline(.offline))
        XCTAssertTrue(PCChatOutbox.confirmedOffline(.transport(URLError.timedOut.rawValue)))
        XCTAssertFalse(PCChatOutbox.confirmedOffline(nil))
        XCTAssertFalse(PCChatOutbox.confirmedOffline(.token))
        XCTAssertFalse(PCChatOutbox.confirmedOffline(.http(503, nil)))
    }

    @MainActor func testPCChatOutboxDrainNeverRepeatsTimedOutPOST() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "queue.json")
        let address = "192.168.1.27"
        let api = try stubAPI(address: address)
        let outbox = PCChatOutbox(file: file)
        try outbox.enqueue(address: address, targetID: api.queueTargetID, prompt: "Se jobbet", message: "Se jobbet",
                           sessionID: UUID(), modelID: nil)
        let before = Stub.timedOutChatPosts.count
        await outbox.deliverReady(using: api)
        XCTAssertEqual(Stub.timedOutChatPosts.count, before)
        await outbox.deliverReady(using: api, requestedOwner: outbox.activeChatOwner)
        XCTAssertEqual(Stub.timedOutChatPosts.count - before, 1)
        let reopened = PCChatOutbox(file: file)
        XCTAssertEqual(reopened.reviewCount(for: address, targetID: api.queueTargetID), 1)
        await reopened.deliverReady(using: api)
        XCTAssertEqual(Stub.timedOutChatPosts.count - before, 1)
    }
}

extension ContractTests {
    func testChatLocationKeepsItsModelAndRestoresTheSameConversation() throws {
        var choice = ChatRouteChoice()
        choice.select(.phone, modelID: "apple")
        choice.select(.openAI, modelID: "test-cloud")
        choice.select(.pc, modelID: "test-pc")
        let session = SavedAgentSession(id: UUID(), turns: [ChatTurn(prompt: "Min figur hedder Anna", reply: "Forstået")],
                                        toolSteps: [], pending: false, routeChoice: choice)
        let reopened = try XCTUnwrap(ChatArchive.decodeSession(JSONEncoder().encode(session)))
        XCTAssertEqual(reopened.id, session.id)
        XCTAssertEqual(reopened.turns.first?.prompt, "Min figur hedder Anna")
        var saved = try XCTUnwrap(reopened.routeChoice)
        XCTAssertEqual(saved.location, .pc)
        XCTAssertEqual(saved.pcModelID, "test-pc")
        saved.select(.pc, modelID: nil)
        XCTAssertTrue(saved.usesAuto)
        saved.location = .phone
        XCTAssertFalse(saved.usesAuto)
        XCTAssertEqual(saved.phoneModelID, "apple")
        saved.location = .cloud
        XCTAssertEqual(saved.cloudSource, .openAI)
        XCTAssertEqual(saved.cloudModelID, "test-cloud")

        let oldData = try JSONSerialization.data(withJSONObject: [
            "id": session.id.uuidString, "turns": [], "toolSteps": [], "pending": false
        ])
        let old = try XCTUnwrap(ChatArchive.decodeSession(oldData))
        XCTAssertEqual(old.id, session.id)
        XCTAssertNil(old.routeChoice)
    }

    @MainActor func testModelChoicesStayOnSelectedDeviceAfterPCRefresh() {
        let local = [ModelRouter.Candidate(id: "apple", name: "System", location: .phone, ready: true),
                     ModelRouter.Candidate(id: "pending", name: "Pending", location: .phone, ready: false)]
        var remote: [V2Models.Entry] = []
        let cloud = [ChatModelOption(source: .openAI, modelID: "connected", title: "Test")]
        func choices(_ location: ChatComputeLocation) -> [String] {
            location.options(phone: local, pc: remote, connectedCloud: cloud).compactMap(\.modelID)
        }
        XCTAssertEqual(choices(.pc), [])
        XCTAssertEqual(choices(.phone), ["apple"])
        remote = [
            .init(id: "installed", label: "Installed", available: true, loaded: false, capabilities: ["chat"]),
            .init(id: "download", label: "Download", available: false, loaded: false, capabilities: ["chat"]),
            .init(id: "vision-only", label: "Vision", available: true, loaded: true, capabilities: ["vision", "chat"])
        ]
        XCTAssertEqual(choices(.phone), ["apple"])
        XCTAssertEqual(choices(.pc), ["installed"])
        XCTAssertEqual(choices(.cloud), ["connected"])
        XCTAssertTrue(ChatComputeLocation.cloud.options(phone: local, pc: remote, connectedCloud: []).isEmpty)
    }

    func testAutoRouterPrefersReadyPCCodeModelThenReadyPhoneFallback() {
        let unavailable = ModelRouter.Candidate(id: "qwen25-7b", name: "Qwen 2.5 7B", location: .pc, ready: false, favorite: true)
        let pc = ModelRouter.Candidate(id: "authoritative-pc-id", name: "Qwen 3 8B", location: .pc, ready: true)
        let phone = ModelRouter.Candidate(id: "minicpm5-1b", name: "MiniCPM5 1B", location: .phone, ready: true)
        XCTAssertEqual(ModelRouter.choose(text: "Ret denne Swift-funktion", candidates: [unavailable, phone, pc])?.candidate, pc)
        XCTAssertEqual(ModelRouter.choose(text: "Find buggen", candidates: [unavailable, phone])?.candidate, phone)
    }

    func testAutoRouterUsesLongModelsAndSuitableFavorites() {
        let long = String(repeating: "å", count: 1_001)
        let pc = ModelRouter.Candidate(id: "gemma4-9b", name: "Gemma 4 9B", location: .pc, ready: true)
        let phone = ModelRouter.Candidate(id: "gemma4-e2b", name: "Gemma 4 E2B", location: .phone, ready: true, favorite: true)
        let unrelated = ModelRouter.Candidate(id: "favorite", name: "Almindelig favorit", location: .phone, ready: true, favorite: true)
        XCTAssertEqual(ModelRouter.intent(for: String(long.dropLast())), .text)
        XCTAssertEqual(ModelRouter.intent(for: long), .long)
        XCTAssertEqual(ModelRouter.choose(text: long, candidates: [pc, unrelated])?.candidate, pc)
        XCTAssertEqual(ModelRouter.choose(text: long, candidates: [pc, phone])?.candidate, phone)
    }

    func testAutoRouterRequiresImageInputCapabilityAndKeepsPCOnlyToolsOnPC() {
        let phone = ModelRouter.Candidate(id: "qwen3-vl-2b", name: "Qwen3-VL 2B", location: .phone, ready: true)
        let vision = ModelRouter.Candidate(id: "vision-pc", name: "Vision", location: .pc, ready: true, acceptsImages: true)
        XCTAssertEqual(ModelRouter.intent(for: "Skriv en idé til et billede"), .text)
        XCTAssertNil(ModelRouter.choose(text: "Se her", hasImage: true, candidates: [phone]))
        XCTAssertEqual(ModelRouter.choose(text: "Se her", hasImage: true, candidates: [phone, vision])?.candidate, vision)
        XCTAssertNil(ModelRouter.choose(text: "Kortsamling: Vis dubletter", candidates: [phone]))
    }

    func testAutoRouterPicksReadyGeneralModelsWithoutInventingIDs() {
        let phone = ModelRouter.Candidate(id: "minicpm5-1b", name: "MiniCPM5 1B", location: .phone, ready: false)
        let pc = ModelRouter.Candidate(id: "opaque-from-pc", name: "Ornith 1.0 9B", location: .pc, ready: true)
        XCTAssertEqual(ModelRouter.choose(text: "Hej", candidates: [phone, pc])?.candidate.id, "opaque-from-pc")
        XCTAssertNil(ModelRouter.choose(text: "Hej", candidates: [phone]))
    }
}

extension ContractTests {
    func testBotNotebookSeparatesAndDeletesBotOwnedRecords() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let firstID = UUID()
        let first = TeamBotNotebookStore(botID: firstID, support: folder)
        let second = TeamBotNotebookStore(botID: UUID(), support: folder)
        let note = TeamBotNotebookStore.Memory(id: UUID(), title: "Kode", text: "Brug små ændringer")
        let skill = TeamBotNotebookStore.Skill(id: UUID(), title: "Review", steps: ["Læs diffen", "Kør test"], sop: "Rapportér resultatet.")
        try first.save(note)
        try first.save(skill)
        XCTAssertEqual(try first.memories(), [note])
        XCTAssertEqual(try first.skills(), [skill])
        XCTAssertTrue(try second.memories().isEmpty)
        XCTAssertTrue(try second.skills().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "FadedAI/Bots/\(firstID.uuidString)/Skills/\(skill.id.uuidString).json").path))
        XCTAssertTrue(skill.prompt.contains("2. Kør test"))
        try first.deleteMemory(note.id)
        try first.deleteSkill(skill.id)
        XCTAssertTrue(try first.memories().isEmpty)
        XCTAssertTrue(try first.skills().isEmpty)
    }

    func testBotNotebookRejectsOversizedSOPAndEmptySkills() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sop = folder.appending(path: "SOP.txt")
        try Data("\u{FEFF}Læs instruktionen.".utf8).write(to: sop)
        XCTAssertEqual(try TeamBotNotebookStore.readSOP(sop), "Læs instruktionen.")
        try Data(repeating: 65, count: 16_385).write(to: sop)
        XCTAssertThrowsError(try TeamBotNotebookStore.readSOP(sop))
        let store = TeamBotNotebookStore(botID: UUID(), support: folder)
        XCTAssertThrowsError(try store.save(.init(id: UUID(), title: "Tom", steps: ["  "], sop: nil)))
    }
}

extension ContractTests {
    @MainActor func testVideoSettingsKeepSeedBoundsAndResolution() throws {
        var settings = PhoneVideoStudio.Settings()
        for seed in [Int64(-1), 0, 1, 4294967295, 4294967296, Int64.max] {
            settings.seed = seed
            XCTAssertEqual(settings.valid(fast: true), seed > 0)
            XCTAssertEqual(settings.valid(fast: false), seed > 0 && seed <= Int64(UInt32.max))
        }
        settings.seed = 123
        settings.portrait = true
        settings.compact = true
        XCTAssertEqual(settings.width, 256)
        XCTAssertEqual(settings.height, 384)
        let item = PhoneVideoStudio.ResultContext(filename: "clip.mp4", prompt: "Test", seed: 123,
                                                  engineID: "wan", frames: 33, settings: settings)
        let value = try JSONDecoder().decode(PhoneVideoStudio.ResultContext.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(value.settings, settings)
        XCTAssertEqual(value.seed, 123)
        let old = try JSONDecoder().decode(PhoneVideoStudio.ResultContext.self,
            from: Data(#"{"filename":"old.mp4","prompt":"Test","seed":44}"#.utf8))
        XCTAssertNil(old.settings)
        XCTAssertEqual(old.seed, 44)
    }
}
