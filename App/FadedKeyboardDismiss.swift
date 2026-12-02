import SwiftUI
import UIKit

/// App-wide keyboard dismissal, including sheets and UIKit/SwiftUI editors.
/// WebKit owns its accessory view, so it gets the same control in a non-key,
/// touch-through window at the keyboard edge. No responder swizzling or
/// private WebKit APIs, and no access to the text being edited.
@MainActor final class FadedKeyboardDismiss: NSObject {
    static let shared = FadedKeyboardDismiss()
    private var started = false
    private weak var sourceWindow: UIWindow?
    private var overlay: KeyboardDismissWindow?
    private var keyboardFrame: CGRect?
    private weak var keyboardScreen: UIScreen?

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            center.addObserver(self, selector: #selector(editingBegan(_:)), name: name, object: nil)
        }
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardDidChangeFrameNotification] {
            center.addObserver(self, selector: #selector(keyboardChanged(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(keyboardHidden(_:)), name: UIResponder.keyboardDidHideNotification, object: nil)
        center.addObserver(self, selector: #selector(deactivate), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneWillDeactivate(_:)), name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: UIWindow.didBecomeKeyNotification, object: nil)
    }

    @objc private func editingBegan(_ notification: Notification) {
        guard let editor = notification.object as? UIView else { return }
        sourceWindow = editor.window
        installAccessory(on: editor)
        refresh()
    }

    /// Preserve any existing formatting/input toolbar. The edge control is
    /// the fallback for these editors rather than replacing their controls.
    func installAccessory(on editor: UIView) {
        if let field = editor as? UITextField, field.inputAccessoryView == nil {
            field.inputAccessoryView = KeyboardDismissAccessory { [weak self] in self?.dismissKeyboard() }
            if field.isFirstResponder { field.reloadInputViews() }
        } else if let text = editor as? UITextView, text.inputAccessoryView == nil {
            text.inputAccessoryView = KeyboardDismissAccessory { [weak self] in self?.dismissKeyboard() }
            if text.isFirstResponder { text.reloadInputViews() }
        }
    }

    @objc private func keyboardChanged(_ notification: Notification) {
        guard notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool != false,
              let value = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else { return }
        // UIKit supplies a screen separately from the editor, which can still be changing.
        let screen = notification.object as? UIScreen
        let editing = editingWindow()
        if let screen, let editing, screen !== editing.screen { return }
        keyboardFrame = value.cgRectValue
        keyboardScreen = screen ?? editing?.screen ?? sourceWindow?.screen
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0
        let curve = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 0
        update(duration: UIAccessibility.isReduceMotionEnabled ? 0 : duration, curve: curve)
    }

    @objc private func keyboardHidden(_ notification: Notification) {
        guard notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool != false else { return }
        if let screen = notification.object as? UIScreen, let keyboardScreen, screen !== keyboardScreen { return }
        keyboardFrame = nil
        keyboardScreen = nil
        deactivate()
    }

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene, scene === overlay?.windowScene else { return }
        deactivate()
    }

    @objc private func deactivate() { overlay?.isHidden = true }
    @objc private func refresh() { update(duration: 0, curve: 0) }

    private func editingWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .filter { !($0 is KeyboardDismissWindow) && !$0.isHidden && Self.firstResponder(in: $0) != nil }
        return windows.first(where: \.isKeyWindow)
            ?? windows.first(where: { $0 === sourceWindow }) ?? windows.first
    }

    static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for child in view.subviews {
            if let result = firstResponder(in: child) { return result }
        }
        return nil
    }

    private func update(duration: TimeInterval, curve: UInt) {
        guard let frame = keyboardFrame, let window = editingWindow(),
              let scene = window.windowScene, let editor = Self.firstResponder(in: window) else {
            deactivate(); return
        }
        guard keyboardScreen == nil || keyboardScreen === window.screen else { deactivate(); return }
        sourceWindow = window
        if editor.inputAccessoryView is KeyboardDismissAccessory {
            deactivate(); return
        }
        if overlay?.windowScene !== scene {
            overlay?.isHidden = true
            overlay = KeyboardDismissWindow(windowScene: scene, action: { [weak self] in self?.dismissKeyboard() })
        }
        guard let overlay else { return }
        overlay.frame = window.frame
        overlay.windowLevel = UIWindow.Level(rawValue: window.windowLevel.rawValue + 1)
        overlay.overrideUserInterfaceStyle = window.traitCollection.userInterfaceStyle
        // A small floating keyboard and landscape use the same screen conversion.
        let converted = overlay.convert(frame, from: window.screen.coordinateSpace)
        let safe = overlay.bounds.inset(by: window.safeAreaInsets)
        guard let target = KeyboardDismissPlacement.frame(keyboard: converted, bounds: overlay.bounds, safeBounds: safe) else {
            deactivate(); return
        }
        let wasHidden = overlay.isHidden
        if wasHidden { overlay.controlFrame = target }
        overlay.isHidden = false // Never makeKeyAndVisible: typing retains its original responder.
        let changes = { overlay.controlFrame = target }
        if duration > 0 && !wasHidden {
            UIView.animate(withDuration: duration, delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction, UIView.AnimationOptions(rawValue: curve << 16)],
                animations: changes, completion: nil)
        } else { changes() }
    }

    @objc func dismissKeyboard() {
        guard let window = editingWindow() ?? sourceWindow else { return }
        Self.endEditing(in: window)
        // Keep the action available if a custom editor refuses to resign.
        if Self.firstResponder(in: window) == nil { deactivate() }
    }

    static func endEditing(in window: UIWindow) {
        window.endEditing(true)
    }
}

@MainActor private func keyboardDismissButton(action: @escaping () -> Void) -> UIButton {
    var configuration = UIButton.Configuration.plain()
    configuration.title = "Skjul tastatur"
    configuration.image = UIImage(systemName: "keyboard.chevron.compact.down")
    configuration.imagePadding = 8
    configuration.baseForegroundColor = .label
    let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
    button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
    button.titleLabel?.adjustsFontForContentSizeCategory = true
    button.accessibilityLabel = "Skjul tastatur"
    button.accessibilityHint = "Lukker tastaturet og beholder din tekst."
    button.accessibilityIdentifier = "faded.keyboard.dismiss"
    button.configurationUpdateHandler = { button in
        let compact = button.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            || (button.bounds.width > 0 && button.bounds.width < 136)
        let title: String? = compact ? nil : "Skjul tastatur"
        guard var config = button.configuration, config.title != title else { return }
        config.title = title
        button.configuration = config
    }
    return button
}

@MainActor final class KeyboardDismissAccessory: UIToolbar {
    init(action: @escaping () -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 48))
        autoresizingMask = [.flexibleWidth]
        let button = keyboardDismissButton(action: action)
        button.frame = CGRect(x: 0, y: 0, width: 178, height: 44)
        items = [UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
                 UIBarButtonItem(customView: button)]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor final class KeyboardDismissWindow: UIWindow {
    private let surface = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let button: UIButton
    override var canBecomeKey: Bool { false }
    var controlFrame: CGRect {
        get { surface.frame }
        set {
            surface.frame = newValue
            button.frame = surface.bounds
            button.setNeedsUpdateConfiguration()
        }
    }
    init(windowScene: UIWindowScene, action: @escaping () -> Void) {
        button = keyboardDismissButton(action: action)
        super.init(windowScene: windowScene)
        windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        backgroundColor = .clear
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.accessibilityViewIsModal = false
        rootViewController = controller
        surface.layer.cornerRadius = 16
        surface.clipsToBounds = true
        surface.contentView.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.10)
        surface.contentView.addSubview(button)
        controller.view.addSubview(surface)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0, controlFrame.contains(point) else { return nil }
        return button.hitTest(convert(point, to: button), with: event)
    }
}

/// A zero-width observer uses the actual owning window's keyboard guide.
@MainActor struct FadedDockKeyboardProbe: UIViewRepresentable {
    let visibilityChanged: (Bool) -> Void

    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.isUserInteractionEnabled = false
        view.visibilityChanged = visibilityChanged
        return view
    }

    func updateUIView(_ uiView: Host, context: Context) {
        uiView.visibilityChanged = visibilityChanged
    }

    final class Host: UIView {
        var visibilityChanged: ((Bool) -> Void)?
        private var measurement: Measurement?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            measurement?.removeFromSuperview()
            measurement = nil
            guard let window else { return }
            let measurement = Measurement()
            measurement.isUserInteractionEnabled = false
            measurement.translatesAutoresizingMaskIntoConstraints = false
            measurement.visibilityChanged = { [weak self] in self?.visibilityChanged?($0) }
            window.addSubview(measurement)
            // The default guide follows a docked keyboard and returns to the bottom safe area when undocked.
            NSLayoutConstraint.activate([
                measurement.topAnchor.constraint(equalTo: window.keyboardLayoutGuide.topAnchor),
                measurement.bottomAnchor.constraint(equalTo: window.bottomAnchor),
                measurement.leadingAnchor.constraint(equalTo: window.leadingAnchor),
                measurement.widthAnchor.constraint(equalToConstant: 0)
            ])
            self.measurement = measurement
        }
    }

    private final class Measurement: UIView {
        var visibilityChanged: ((Bool) -> Void)?
        private var obscured: Bool?

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        private func report() {
            guard let window else { return }
            let next = bounds.height > window.safeAreaInsets.bottom + 1
            guard obscured != next else { return }
            obscured = next
            Task { @MainActor [weak self] in
                guard let self, self.window != nil, obscured == next else { return }
                visibilityChanged?(next)
            }
        }
    }
}
