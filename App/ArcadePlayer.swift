import SwiftUI
import Photos
import DeltaCore
import GBCDeltaCore
import GBADeltaCore
import NESDeltaCore
import SNESDeltaCore
import N64DeltaCore
import MelonDSDeltaCore

extension ArcadeSystem {
    var deltaType: GameType {
        switch self {
        case .gameBoy: .gbc
        case .gameBoyAdvance: .gba
        case .nes: .nes
        case .snes: .snes
        case .n64: .n64
        case .ds: .ds
        }
    }
}

struct ArcadePlayer: UIViewControllerRepresentable {
    let game: ArcadeGame
    let onClose: () -> Void
    let onClip: (GamingClip, @escaping () -> Void) -> Void
    func makeUIViewController(context: Context) -> UINavigationController {
        Delta.register(GBC.core); Delta.register(GBA.core)
        Delta.register(NES.core); Delta.register(SNES.core)
        Delta.register(N64.core); Delta.register(MelonDS.core)
        let controller = ArcadeGameController(record: game, close: onClose, editClip: onClip)
        return UINavigationController(rootViewController: controller)
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
    static func dismantleUIViewController(_ controller: UINavigationController, coordinator: ()) {
        (controller.viewControllers.first as? ArcadeGameController)?.finish()
    }
}

/// Delta owns the emulation, touch controls, audio and external-controller input.
/// FadedAI owns the library and saves; each game has its own persistent directory.
final class ArcadeGameController: GameViewController, GameViewControllerDelegate {
    private let record: ArcadeGame
    private let close: () -> Void
    private let editClip: (GamingClip, @escaping () -> Void) -> Void
    private let highlights = ArcadeHighlights()
    private var restored = false
    private var finished = false
    private var menuIsOpen = false
    // Plan 11 Runde 06, Fase 2 (spillerholdet): aktiv spilletid måles kun,
    // mens emuleringen kører i forgrunden. playClockStart er urets
    // startpunkt; pendingSeconds er optjent, endnu ikke afleveret tid.
    private var playClockStart: Date?
    private var pendingSeconds = 0
    // Aktuel emuleringshastighed (DeltaCore: emulatorCore.rate, 1.0 = normal).
    private var emulationRate: Double = 1.0
    // Caches fra dataholdets lag, indlæst i viewDidLoad og efter ændringer.
    private var namedSaveInfos: [ArcadeStorage.NamedSaveInfo] = []
    private var cheatRecords: [ArcadeCheat] = []
    private var didActivateCheats = false
    // Selvrettelse (koordinatorens selvkritik): aktiveringsflaget må først
    // sættes, når cachen faktisk er landet — ellers kunne et tidligt
    // viewDidAppear med tom cache lukke for aktivering resten af sessionen.
    private var cachesLoaded = false
    private var saveDirectory: URL { ArcadeStorage.shared.directory(record) }

    init(record: ArcadeGame, close: @escaping () -> Void, editClip: @escaping (GamingClip, @escaping () -> Void) -> Void) {
        self.record = record; self.close = close; self.editClip = editClip
        super.init()
        delegate = self
        game = Game(fileURL: ArcadeStorage.shared.rom(record), type: record.system.deltaType)
    }
    // Slutgennemgang punkt 7 (P7-4): den blotte init() må ALDRIG bruges —
    // controlleren kan ikke eksistere uden et spil (record) og lukke-
    // tilbagekaldet. Den findes kun, fordi overklassen kræver den; alle
    // kald i appen bruger init(record:close:editClip:). Bevidst hård fejl
    // i stedet for en halvt initialiseret controller.
    required init() { fatalError("Use init(record:close:)") }
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        controllerView.playerIndex = 0
        title = record.title
        view.backgroundColor = UIColor(red: 0.06, green: 0.10, blue: 0.17, alpha: 1)
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Luk", style: .plain, target: self, action: #selector(exitGame))
        highlights.changed = { [weak self] in self?.updateHighlightButton() }
        updateHighlightButton()
        NotificationCenter.default.addObserver(self, selector: #selector(saveOnBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(connectControllers), name: .externalGameControllerDidConnect, object: nil)
        ExternalGameControllerManager.shared.startMonitoring()
        connectControllers()
        reloadPlayerCaches()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !restored, !finished else { return }
        restored = true
        guard startEmulation(), emulatorCore != nil else { showFailure("Spillet kunne ikke starte."); return }
        connectControllers()
        let state = saveDirectory.appendingPathComponent("resume.state")
        if FileManager.default.fileExists(atPath: state.path) {
            pauseEmulation()
            do { try emulatorCore?.load(SaveState(fileURL: state, gameType: record.system.deltaType)) }
            catch { showFailure("Den gemte position kunne ikke åbnes. Spillet starter fra begyndelsen.") }
            if !menuIsOpen { resumeEmulation() }
        }
        emulatorCore?.rate = emulationRate
        // Aktivér gemte snydekoder, når spillet kører (kernen genanvender
        // dem selv ved senere load()). Fejl ignoreres lydløst ved start;
        // spilmenuen giver den ærlige fejl ved manuel aktivering.
        activateEnabledCheatsIfNeeded()
        if !menuIsOpen { startPlayClock() }
    }
    deinit { NotificationCenter.default.removeObserver(self) }

    func finish(savePosition: Bool = true) {
        guard !finished else { return }
        highlights.stop()
        pauseEmulation()
        flushPlayTime()
        // Closing must not silently discard a failed save; exitGame reports failures first.
        if savePosition { try? saveState(in: .resume) }
        emulatorCore?.save()
        emulatorCore?.stop()
        disconnectControllers()
        finished = true
    }
    @objc private func exitGame() {
        pauseEmulation()
        pausePlayClock()
        do { try saveState(in: .resume) }
        catch { showFailure("Kunne ikke gemme spilpositionen: " + error.localizedDescription); return }
        flushPlayTime()
        finish(savePosition: false); close()
    }
    @objc private func saveOnBackground() {
        guard !finished, restored else { return }
        highlights.stop()
        pauseEmulation()
        pausePlayClock()
        flushPlayTime()
        do { try saveState(in: .resume); emulatorCore?.save() }
        catch { showFailure("Den automatiske spilposition kunne ikke gemmes.") }
    }
    private func saveState(in slot: ArcadeSaveSlot) throws {
        guard let core = emulatorCore, restored else { throw ArcadeError.missingFile }
        let staging = saveDirectory.appendingPathComponent(UUID().uuidString + ".state")
        defer { try? FileManager.default.removeItem(at: staging) }
        core.saveSaveState(to: staging)
        guard let size = try staging.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { throw ArcadeError.invalidFile }
        let destination = saveDirectory.appendingPathComponent(slot.stateFile)
        // Checkpointet får roterende sikkerhedskopier, FØR det overskrives.
        // Resume-pladsen roteres bevidst ikke: den overskrives hele tiden.
        if slot == .checkpoint, FileManager.default.fileExists(atPath: destination.path) {
            ArcadeStorage.rotateBackups(in: saveDirectory, stateFile: slot.stateFile,
                                          backupFile: { ArcadeSaveSlot.checkpoint.backupFileName($0) }, keep: 3)
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
        } else { try FileManager.default.moveItem(at: staging, to: destination) }
        core.save()
        // A missing thumbnail must never turn a valid save into a failed save.
        let image = core.videoManager.snapshot()?.jpegData(compressionQuality: 0.72)
        try? ArcadeStorage.recordThumbnail(image, in: saveDirectory, slot: slot)
    }
    /// Gem i en navngiven plads. Spejler saveState(in:), men skriver til
    /// pladsens egne filnavne og roterer dens sikkerhedskopier, før en
    /// eksisterende state-fil overskrives.
    private func saveState(toNamedSave save: ArcadeNamedSave) throws {
        guard let core = emulatorCore, restored else { throw ArcadeError.missingFile }
        let destination = saveDirectory.appendingPathComponent(save.stateFileName)
        if FileManager.default.fileExists(atPath: destination.path) {
            ArcadeStorage.rotateBackups(in: saveDirectory, stateFile: save.stateFileName,
                                          backupFile: { save.backupFileName($0) }, keep: 3)
        }
        let staging = saveDirectory.appendingPathComponent(UUID().uuidString + ".state")
        defer { try? FileManager.default.removeItem(at: staging) }
        core.saveSaveState(to: staging)
        guard let size = try staging.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { throw ArcadeError.invalidFile }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
        } else { try FileManager.default.moveItem(at: staging, to: destination) }
        core.save()
        // A missing thumbnail must never turn a valid save into a failed save.
        let image = core.videoManager.snapshot()?.jpegData(compressionQuality: 0.72)
        try? ArcadeStorage.recordThumbnail(image, in: saveDirectory, stateFile: save.stateFileName, thumbnailFile: save.thumbnailFileName)
        let gameID = record.id
        let saveID = save.id
        Task { [weak self] in
            try? await ArcadeStorage.shared.markNamedSaveUpdated(gameID, saveID: saveID)
            self?.reloadPlayerCaches()
        }
    }
    // MARK: - Spilletid (kun aktiv emulering i forgrunden tæller)

    private func startPlayClock() {
        guard playClockStart == nil, !finished, emulatorCore != nil else { return }
        playClockStart = Date()
    }
    private func pausePlayClock() {
        guard let start = playClockStart else { return }
        playClockStart = nil
        pendingSeconds += max(0, Int(Date().timeIntervalSince(start)))
    }
    private func flushPlayTime() {
        pausePlayClock()
        guard pendingSeconds >= 5 else { return }
        let seconds = pendingSeconds
        pendingSeconds = 0
        let gameID = record.id
        Task { try? await ArcadeStorage.shared.addPlayTime(gameID, seconds: seconds) }
    }
    // MARK: - Caches (navngivne pladser + snydekoder)

    private func reloadPlayerCaches() {
        let gameID = record.id
        Task { [weak self] in
            do {
                let saves = try await ArcadeStorage.shared.namedSaves(gameID)
                let cheats = try await ArcadeStorage.shared.cheats(gameID)
                await MainActor.run {
                    guard let self else { return }
                    self.namedSaveInfos = saves
                    self.cheatRecords = cheats
                    self.cachesLoaded = true
                    self.activateEnabledCheatsIfNeeded()
                }
            } catch {
                // Behold den nuværende cache ved en læsefejl; menuen viser
                // den ærligt som den er i stedet for at tømme den lydløst.
            }
        }
    }
    private func activateEnabledCheatsIfNeeded() {
        guard !didActivateCheats, cachesLoaded, restored, let core = emulatorCore else { return }
        didActivateCheats = true
        for cheat in cheatRecords where cheat.isEnabled {
            try? core.activate(Cheat(code: cheat.code, type: CheatType(cheat.typeRaw)))
        }
    }
    @objc private func showGameMenu() {
        guard !finished, presentedViewController == nil, highlights.state != .saving else { return }
        menuIsOpen = true; pauseEmulation()
        pausePlayClock(); flushPlayTime()
        let menu = UIAlertController(title: record.title, message: "Din position gemmes automatisk, når du lukker spillet.", preferredStyle: .actionSheet)
        if highlights.state == .buffering {
            menu.addAction(UIAlertAction(title: "Slå highlights fra", style: .default) { [weak self] _ in self?.highlights.stop(); self?.resumeGame() })
        }
        menu.addAction(UIAlertAction(title: "Fortsæt", style: .cancel) { [weak self] _ in self?.resumeGame() })
        menu.addAction(UIAlertAction(title: "Gem et checkpoint", style: .default) { [weak self] _ in
            guard let self else { return }
            do { try saveState(in: .checkpoint); resumeGame() }
            catch { showFailure("Checkpointet kunne ikke gemmes.") }
        })
        if FileManager.default.fileExists(atPath: saveDirectory.appendingPathComponent("checkpoint.state").path) {
            menu.addAction(UIAlertAction(title: "Gå tilbage til checkpoint", style: .default) { [weak self] _ in
                guard let self else { return }
                do {
                    try emulatorCore?.load(SaveState(fileURL: saveDirectory.appendingPathComponent("checkpoint.state"), gameType: record.system.deltaType))
                    resumeGame()
                } catch { showFailure("Checkpointet kunne ikke indlæses.") }
            })
        }
        menu.addAction(UIAlertAction(title: rateMenuTitle, style: .default) { [weak self] _ in self?.showSpeedMenu() })
        menu.addAction(UIAlertAction(title: "Gem i en plads …", style: .default) { [weak self] _ in self?.showSaveToNamedSlotMenu() })
        menu.addAction(UIAlertAction(title: "Indlæs en plads …", style: .default) { [weak self] _ in self?.showLoadNamedSlotMenu() })
        menu.addAction(UIAlertAction(title: "Snydekoder …", style: .default) { [weak self] _ in self?.showCheatsMenu() })
        menu.addAction(UIAlertAction(title: "Gem skærmbillede i Fotos", style: .default) { [weak self] _ in self?.saveScreenshotToPhotos() })
        menu.addAction(UIAlertAction(title: "Spørg Young YN", style: .default) { [weak self] _ in self?.showAskYoungYN() })
        menu.addAction(UIAlertAction(title: "Gem og luk spillet", style: .default) { [weak self] _ in self?.exitGame() })
        menu.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(menu, animated: true)
    }
    private func presentSheet(_ sheet: UIAlertController) {
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(sheet, animated: true)
    }
    // MARK: - Hastighed

    private var rateMenuTitle: String {
        let text: String
        if emulationRate == emulationRate.rounded() { text = String(Int(emulationRate)) }
        else { text = String(emulationRate).replacingOccurrences(of: ".", with: ",") }
        return "Hastighed · \(text)×"
    }
    private func showSpeedMenu() {
        let sheet = UIAlertController(title: "Hastighed", message: "Højere hastighed ændrer også lydens tonehøjde.", preferredStyle: .actionSheet)
        let options: [(title: String, rate: Double)] = [
            ("Langsom (0,5×)", 0.5), ("Normal (1×)", 1.0), ("1,5×", 1.5), ("2×", 2.0), ("3×", 3.0)
        ]
        for option in options {
            sheet.addAction(UIAlertAction(title: option.title, style: .default) { [weak self] _ in self?.setEmulationRate(option.rate) })
        }
        sheet.addAction(UIAlertAction(title: "Fortsæt", style: .cancel) { [weak self] _ in self?.resumeGame() })
        presentSheet(sheet)
    }
    private func setEmulationRate(_ rate: Double) {
        emulationRate = rate
        emulatorCore?.rate = rate
        resumeGame()
    }
    // MARK: - Navngivne pladser

    private func showSaveToNamedSlotMenu() {
        let sheet = UIAlertController(title: "Gem i en plads", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Ny plads …", style: .default) { [weak self] _ in self?.promptNewNamedSave() })
        for info in namedSaveInfos {
            let save = info.save
            let title = save.name + (save.locked ? " · låst" : "")
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                guard let self else { return }
                if save.locked {
                    showFailure("Pladsen er låst. Lås den op under spillets oplysninger i biblioteket.")
                    return
                }
                do { try saveState(toNamedSave: save); resumeGame() }
                catch { showFailure("Pladsen kunne ikke gemmes.") }
            })
        }
        sheet.addAction(UIAlertAction(title: "Fortsæt", style: .cancel) { [weak self] _ in self?.resumeGame() })
        presentSheet(sheet)
    }
    private func promptNewNamedSave() {
        let alert = UIAlertController(title: "Ny plads", message: "Giv pladsen et navn.", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Navn på pladsen"
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Annuller", style: .cancel) { [weak self] _ in self?.resumeGame() })
        alert.addAction(UIAlertAction(title: "Gem", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            createNamedSaveAndStore(name: name.isEmpty ? "Ny plads" : name)
        })
        present(alert, animated: true)
    }
    private func createNamedSaveAndStore(name: String) {
        let knownIDs = Set(namedSaveInfos.map { $0.save.id })
        Task { [weak self] in
            guard let self else { return }
            do {
                let infos = try await ArcadeStorage.shared.createNamedSave(record.id, name: name)
                await MainActor.run {
                    self.namedSaveInfos = infos
                    guard let created = infos.first(where: { !knownIDs.contains($0.save.id) })?.save else {
                        self.showFailure("Pladsen kunne ikke oprettes.")
                        return
                    }
                    do { try self.saveState(toNamedSave: created); self.resumeGame() }
                    catch { self.showFailure("Pladsen kunne ikke gemmes.") }
                }
            } catch {
                await MainActor.run { self.showFailure("Pladsen kunne ikke oprettes.") }
            }
        }
    }
    private func showLoadNamedSlotMenu() {
        let sheet = UIAlertController(title: "Indlæs en plads", message: nil, preferredStyle: .actionSheet)
        let loadable = namedSaveInfos.filter { $0.date != nil }
        if loadable.isEmpty {
            let empty = UIAlertAction(title: "Ingen gemte pladser endnu", style: .default) { [weak self] _ in self?.resumeGame() }
            empty.isEnabled = false
            sheet.addAction(empty)
        }
        for info in loadable {
            let save = info.save
            sheet.addAction(UIAlertAction(title: save.name, style: .default) { [weak self] _ in
                guard let self else { return }
                do {
                    try emulatorCore?.load(SaveState(fileURL: saveDirectory.appendingPathComponent(save.stateFileName), gameType: record.system.deltaType))
                    resumeGame()
                } catch { showFailure("Pladsen kunne ikke indlæses.") }
            })
        }
        sheet.addAction(UIAlertAction(title: "Fortsæt", style: .cancel) { [weak self] _ in self?.resumeGame() })
        presentSheet(sheet)
    }
    // MARK: - Snydekoder

    private func showCheatsMenu() {
        guard !cheatRecords.isEmpty else {
            let alert = UIAlertController(title: "Snydekoder", message: "Ingen snydekoder endnu. Tilføj dem under spillets oplysninger i biblioteket, før du starter spillet.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Fortsæt", style: .default) { [weak self] _ in self?.resumeGame() })
            present(alert, animated: true)
            return
        }
        let sheet = UIAlertController(title: "Snydekoder", message: nil, preferredStyle: .actionSheet)
        for cheat in cheatRecords {
            let title = "\(cheat.name) · \(cheat.code) (\(cheat.isEnabled ? "til" : "fra"))"
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in self?.toggleCheat(cheat) })
        }
        sheet.addAction(UIAlertAction(title: "Fortsæt", style: .cancel) { [weak self] _ in self?.resumeGame() })
        presentSheet(sheet)
    }
    private func toggleCheat(_ cheat: ArcadeCheat) {
        guard let core = emulatorCore else {
            showFailure("Spillet kører ikke, så snydekoden kunne ikke ændres.")
            return
        }
        let change = Cheat(code: cheat.code, type: CheatType(cheat.typeRaw))
        if cheat.isEnabled {
            core.deactivate(change)
            persistCheat(cheat, enabled: false)
            resumeGame()
        } else {
            do { try core.activate(change) }
            catch {
                showFailure("Kernen afviste snydekoden. Tjek at kode og type passer til spillet.")
                return
            }
            persistCheat(cheat, enabled: true)
            resumeGame()
        }
    }
    private func persistCheat(_ cheat: ArcadeCheat, enabled: Bool) {
        var updated = cheatRecords
        guard let index = updated.firstIndex(where: { $0.id == cheat.id }) else { return }
        updated[index].isEnabled = enabled
        cheatRecords = updated
        let gameID = record.id
        Task { [weak self] in
            if let persisted = try? await ArcadeStorage.shared.setCheats(gameID, updated) {
                await MainActor.run { self?.cheatRecords = persisted }
            }
        }
    }
    // MARK: - Skærmbillede til Fotos

    private func saveScreenshotToPhotos() {
        guard let image = emulatorCore?.videoManager.snapshot() else {
            showFailure("Der var intet spilbillede at gemme.")
            return
        }
        Task { [weak self] in
            let existing = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            let access: PHAuthorizationStatus
            if existing == .notDetermined {
                access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            } else {
                access = existing
            }
            guard access == .authorized || access == .limited else {
                await MainActor.run { self?.showFailure("Kunne ikke gemme i Fotos. Tjek FadedAI's adgang til Fotos i Indstillinger.") }
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                await MainActor.run {
                    guard let self else { return }
                    let alert = UIAlertController(title: "Arkade", message: "Skærmbillede gemt i Fotos", preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "Fortsæt", style: .default) { [weak self] _ in self?.resumeGame() })
                    self.present(alert, animated: true)
                }
            } catch {
                await MainActor.run { self?.showFailure("Skærmbilledet kunne ikke gemmes i Fotos. Prøv igen.") }
            }
        }
    }
    // MARK: - Spørg Young YN

    private func showAskYoungYN() {
        let snapshot = emulatorCore?.videoManager.snapshot()
        let hosting = UIHostingController(rootView: ArcadeAskView(gameTitle: record.title, consoleTitle: record.console.title, snapshot: snapshot, resume: {}))
        hosting.rootView = ArcadeAskView(gameTitle: record.title, consoleTitle: record.console.title, snapshot: snapshot, resume: { [weak self, weak hosting] in
            hosting?.dismiss(animated: true) { self?.resumeGame() }
        })
        menuIsOpen = true
        present(hosting, animated: true)
    }
    private func resumeGame() { menuIsOpen = false; resumeEmulation(); startPlayClock() }
    private func showFailure(_ message: String) {
        menuIsOpen = true
        pausePlayClock()
        let alert = UIAlertController(title: "Arkade", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Tilbage til spillet", style: .default) { [weak self] _ in self?.resumeGame() })
        alert.addAction(UIAlertAction(title: "Luk uden ny spilposition", style: .destructive) { [weak self] _ in
            self?.highlights.stop(); self?.emulatorCore?.stop(); self?.disconnectControllers(); self?.finished = true; self?.close()
        })
        present(alert, animated: true)
    }
    func gameViewController(_ gameViewController: GameViewController, handleMenuInputFrom gameController: GameController) { showGameMenu() }
    func gameViewControllerShouldResumeEmulation(_ gameViewController: GameViewController) -> Bool { !menuIsOpen && !finished }
    private func updateHighlightButton() {
        let title: String
        switch highlights.state {
        case .off: title = "Highlights"
        case .starting: title = "Starter …"
        case .buffering: title = "Gem 15 sek."
        case .saving: title = "Gemmer …"
        case .stopping: title = "Stopper …"
        }
        let capture = UIBarButtonItem(title: title, style: .plain, target: self, action: #selector(captureHighlight))
        capture.isEnabled = highlights.state == .off || highlights.state == .buffering
        capture.accessibilityHint = "Slå optagelse til, og gem derefter de seneste 15 sekunder i Klip."
        navigationItem.rightBarButtonItems = [UIBarButtonItem(title: "Spilmenu", style: .plain, target: self, action: #selector(showGameMenu)), capture]
    }
    @objc private func captureHighlight() {
        guard !finished, presentedViewController == nil else { return }
        if highlights.state == .off {
            highlights.start { [weak self] message in self?.showFailure(message) }
        } else {
            highlights.save(title: record.title) { [weak self] result in
                guard let self, !finished else { return }
                switch result {
                case .failure(let error): highlights.stop(); showFailure(error.localizedDescription)
                case .success(let clip):
                    menuIsOpen = true; pauseEmulation(); pausePlayClock(); highlights.stop()
                    let alert = UIAlertController(title: "Highlight gemt", message: "Klippet ligger i Klip. Vil du redigere det nu?", preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "Spil videre", style: .cancel) { [weak self] _ in self?.resumeGame() })
                    alert.addAction(UIAlertAction(title: "Redigér klippet", style: .default) { [weak self] _ in
                        self?.editClip(clip) { [weak self] in self?.resumeGame() }
                    })
                    present(alert, animated: true)
                }
            }
        }
    }
    @objc private func connectControllers() {
        guard let core = emulatorCore else { return }
        for controller in ExternalGameControllerManager.shared.connectedControllers {
            if let mapping = remappedButtons(controller) { controller.addReceiver(core, inputMapping: mapping) }
            else { controller.addReceiver(core) }
            controller.addReceiver(self)
        }
    }
    private func remappedButtons(_ controller: GameController) -> GameControllerInputMapping? {
        let layout = record.resolvedLayout
        guard layout != .standard,
              let original = controller.defaultInputMapping as? GameControllerInputMapping,
              original.gameControllerInputType == controller.inputType else { return nil }
        var changed = original
        for input in original.supportedControllerInputs {
            guard let mapped = original.input(forControllerInput: input), mapped.type == .controller(.standard),
                  mapped.stringValue == "a" || mapped.stringValue == "b",
                  let replacement = StandardGameControllerInput(rawValue: layout.mapped(mapped.stringValue)) else { continue }
            changed.set(replacement, forControllerInput: input)
        }
        return changed
    }

    private func disconnectControllers() {
        for controller in ExternalGameControllerManager.shared.connectedControllers {
            controller.removeReceiver(self)
            if let core = emulatorCore { controller.removeReceiver(core) }
        }
        ExternalGameControllerManager.shared.stopMonitoring()
    }
}

/// "Spørg Young YN" fra spilmenuen. Spillet er sat på pause, mens arket er
/// åbent, så Young YN ser kun stillbilledet fra pausen — ikke spillet live.
/// Findes der en lokal billedmodel, svarer den ud fra billedet; ellers går
/// spørgsmålet til den lokale tekstmodel, som ærligt får at vide (og siger),
/// at den ikke kan se skærmen.
struct ArcadeAskView: View {
    let gameTitle: String
    let consoleTitle: String
    let snapshot: UIImage?
    let resume: () -> Void

    @State private var question = ""
    @State private var answer = ""
    @State private var busy = false

    private static let spoilerFreeInstruction = "Afslør ikke slutninger eller overraskelser i spillet. Vær konkret, svar på dansk og hold svaret kort."

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(gameTitle).font(.headline)
                        Text(consoleTitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Luk") { resume() }
                }
                Text("Young YN ser kun billedet fra pausen — ikke spillet live.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let snapshot {
                    Image(uiImage: snapshot)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                Text("Hvor meget hjælp vil du have?")
                    .font(.subheadline.bold())
                HStack(spacing: 8) {
                    Button("Lille hint") {
                        ask("Giv mig et lille hint til, hvad jeg skal gøre her, uden at afsløre løsningen.", hintLevel: "Lille hint")
                    }
                    Button("Større hint") {
                        ask("Giv mig et større hint til, hvad jeg skal gøre her.", hintLevel: "Større hint")
                    }
                    Button("Næsten løsningen") {
                        ask("Fortæl mig næsten løsningen på det, jeg sidder fast i her, men lad det sidste skridt være op til mig.", hintLevel: "Næsten løsningen")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(busy)
                TextField("Spørg om spillet …", text: $question, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...4)
                    .disabled(busy)
                Button("Spørg") { ask(question, hintLevel: nil) }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Young YN tænker …").foregroundStyle(.secondary)
                    }
                }
                if !answer.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Svar").font(.subheadline.bold())
                        Text(answer).textSelection(.enabled)
                    }
                }
            }
            .padding()
        }
    }

    private func ask(_ rawQuestion: String, hintLevel: String?) {
        let trimmed = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !trimmed.isEmpty else { return }
        busy = true
        answer = ""
        Task { await runAsk(trimmed, hintLevel: hintLevel) }
    }

    @MainActor private func runAsk(_ userQuestion: String, hintLevel: String?) async {
        defer { busy = false }
        let context = "Spil: \(gameTitle) (\(consoleTitle))."
        let hintText = hintLevel.map { " Hintniveau: \($0)." } ?? ""
        // Billedvejen: snapshot + en klar lokal billedmodel.
        if let snapshot, let cgImage = snapshot.cgImage,
           let modelID = PhoneModels.preferredVisionModel(preferred: nil) {
            let prompt = """
            \(context)\(hintText)
            Spørgsmål: \(userQuestion)
            Svar kun ud fra, hvad der kan ses på billedet fra spillet. \(Self.spoilerFreeInstruction)
            """
            do {
                answer = try await PhoneModels.analyzeImage(modelID: modelID, image: cgImage, prompt: prompt)
            } catch {
                answer = PhoneModels.replyFailureMessage(error, modelID: modelID)
            }
            return
        }
        // Tekstvejen: den lokale tekstmodel uden skærmbillede.
        let modelID = UserDefaults.standard.string(forKey: AppStorageKeys.phoneModel) ?? "apple"
        guard PhoneModels.isReady(modelID) else {
            answer = "Den lokale model er ikke klar på iPhone. Hent eller vælg en model under Lokale modeller, og prøv igen."
            return
        }
        let instructions = """
        Du er Young YN, en hjælpsom spilassistent i FadedAI. \(Self.spoilerFreeInstruction) \
        Du kan ikke se skærmen; sig det ærligt, hvis svaret kræver, at man ser spillet.
        """
        let prompt = "\(context)\(hintText)\nSpørgsmål: \(userQuestion)"
        do {
            var collected = ""
            try await PhoneModels.reply(modelID: modelID, prompt: prompt, instructions: instructions) { collected = $0 }
            let text = collected.trimmingCharacters(in: .whitespacesAndNewlines)
            answer = text.isEmpty ? "Modellen gav et tomt svar. Prøv igen." : text
        } catch {
            answer = PhoneModels.replyFailureMessage(error, modelID: modelID)
        }
    }
}
