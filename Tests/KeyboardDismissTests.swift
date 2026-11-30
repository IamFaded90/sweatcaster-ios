import XCTest
import UIKit
@testable import SweatCaster

@MainActor final class KeyboardDismissTests: XCTestCase {
    func testCommonInputsReceiveOneDismissAccessory() {
        let control = FadedKeyboardDismiss()
        for type: UIKeyboardType in [.default, .numberPad, .emailAddress, .URL] {
            let field = UITextField()
            field.keyboardType = type
            control.installAccessory(on: field)
            let first = field.inputAccessoryView
            XCTAssertTrue(first is KeyboardDismissAccessory)
            control.installAccessory(on: field)
            XCTAssertTrue(field.inputAccessoryView === first)
        }
        let password = UITextField()
        password.isSecureTextEntry = true
        control.installAccessory(on: password)
        XCTAssertTrue(password.inputAccessoryView is KeyboardDismissAccessory)
        let multiline = UITextView()
        control.installAccessory(on: multiline)
        XCTAssertTrue(multiline.inputAccessoryView is KeyboardDismissAccessory)
    }

    func testEditorsKeepTheirExistingFormattingToolbar() {
        let field = UITextField(), text = UITextView()
        let fieldTools = UIToolbar(), textTools = UIToolbar()
        field.inputAccessoryView = fieldTools
        text.inputAccessoryView = textTools
        let control = FadedKeyboardDismiss()
        control.installAccessory(on: field)
        control.installAccessory(on: text)
        XCTAssertTrue(field.inputAccessoryView === fieldTools)
        XCTAssertTrue(text.inputAccessoryView === textTools)
    }

    func testForceDismissPreservesUnsentTextEvenWhenValidationRejectsEndEditing() throws {
        let scene = try activeScene()
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        let field = UITextField(frame: CGRect(x: 20, y: 100, width: 250, height: 44))
        let delegate = RejectEndEditing()
        field.delegate = delegate
        field.text = "Mit ufærdige udkast"
        controller.view.addSubview(field)
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKey() }
        XCTAssertTrue(field.becomeFirstResponder())
        FadedKeyboardDismiss.endEditing(in: window)
        XCTAssertFalse(field.isFirstResponder)
        XCTAssertEqual(field.text, "Mit ufærdige udkast")
    }

    func testFallbackWindowDoesNotStealTypingOrOtherTouches() throws {
        let window = KeyboardDismissWindow(windowScene: try activeScene(), action: {})
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.isHidden = false
        defer { window.isHidden = true }
        window.rootViewController?.view.layoutIfNeeded()
        window.controlFrame = CGRect(x: 233, y: 466, width: 152, height: 44)
        XCTAssertFalse(window.canBecomeKey)
        XCTAssertNil(window.hitTest(CGPoint(x: 20, y: 100), with: nil))
        XCTAssertNil(window.hitTest(CGPoint(x: 20, y: 600), with: nil))
        XCTAssertTrue(window.hitTest(CGPoint(x: 300, y: 488), with: nil) is UIButton)
    }

    private func activeScene() throws -> UIWindowScene {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            throw XCTSkip("Needs an active iOS test host")
        }
        return scene
    }

    private final class RejectEndEditing: NSObject, UITextFieldDelegate {
        func textFieldShouldEndEditing(_ textField: UITextField) -> Bool { false }
    }
}
