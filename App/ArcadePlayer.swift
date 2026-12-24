import SwiftUI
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
    }
    deinit { NotificationCenter.default.removeObserver(self) }

    func finish(savePosition: Bool = true) {
        guard !finished else { return }
        highlights.stop()
        pauseEmulation()
        // Closing must not silently discard a failed save; exitGame reports failures first.
        if savePosition { try? saveState(in: .resume) }
        emulatorCore?.save()
        emulatorCore?.stop()
        disconnectControllers()
        finished = true
    }
    @objc private func exitGame() {
        pauseEmulation()
        do { try saveState(in: .resume) }
        catch { showFailure("Kunne ikke gemme spilpositionen: " + error.localizedDescription); return }
        finish(savePosition: false); close()
    }
    @objc private func saveOnBackground() {
        guard !finished, restored else { return }
        highlights.stop()
        pauseEmulation()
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
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staging)
        } else { try FileManager.default.moveItem(at: staging, to: destination) }
        core.save()
        // A missing thumbnail must never turn a valid save into a failed save.
        let image = core.videoManager.snapshot()?.jpegData(compressionQuality: 0.72)
        try? ArcadeStorage.recordThumbnail(image, in: saveDirectory, slot: slot)
    }
    @objc private func showGameMenu() {
        guard !finished, presentedViewController == nil, highlights.state != .saving else { return }
        menuIsOpen = true; pauseEmulation()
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
        menu.addAction(UIAlertAction(title: "Gem og luk spillet", style: .default) { [weak self] _ in self?.exitGame() })
        menu.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        present(menu, animated: true)
    }
    private func resumeGame() { menuIsOpen = false; resumeEmulation() }
    private func showFailure(_ message: String) {
        menuIsOpen = true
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
                    menuIsOpen = true; pauseEmulation(); highlights.stop()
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
