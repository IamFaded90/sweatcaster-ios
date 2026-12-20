import XCTest

final class HomeAppearanceTests: XCTestCase {
    // Isolated simulator only. Opening the idle voice screen doesn't grant
    // microphone access, attach an account or start a model.
    func testCharacterSurfaces() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.kellyvv.phoneclaw")
        app.launch()
        func button(_ label: String) -> XCUIElement {
            let result = app.buttons[label].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 8), label)
            return result
        }
        func capture(_ name: String, after label: String) {
            _ = button(label)
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        capture("01 Hjem", after: "home.shore")
        button("Botprofil").tap()
        capture("05 Botprofil", after: "Rediger profil")
        button("Rediger profil").tap()
        capture("06 Karakterstudie", after: "Vis hvilestilling")
        XCTAssertTrue(app.sliders["Bevægelse"].exists)
        XCTAssertTrue(app.sliders["Baggrundsfarve"].exists)
        for expression in ["Arbejder", "Skaber", "Fejrer"] {
            let pose = button("Vis udtryk · " + expression)
            pose.tap()
            XCTAssertTrue(pose.isSelected)
        }
        app.navigationBars.buttons.firstMatch.tap()
        _ = button("Rediger profil")
        button("Luk").tap()
        button("Arbejde").tap()
        capture("04 Arbejde", after: "Filtrér opgaver")
        button("Luk").tap()
        button("Åbn menu").tap()
        button("Samtale").tap()
        capture("02 Chat", after: "PC")
        button("Stemmesamtale").tap()
        capture("03 Talesamtale · klar", after: "Afslut samtale")
        button("Afslut samtale").tap()
        _ = button("Stemmesamtale")
    }

    func testBlackWallpaperSurvivesRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.kellyvv.phoneclaw")
        func open() {
            app.launch()
            XCTAssertTrue(app.buttons["Åbn menu"].waitForExistence(timeout: 10))
            app.buttons["Åbn menu"].tap()
            app.buttons["Indstillinger · udseende og modeller"].tap()
            XCTAssertTrue(app.buttons["Gendan blomme"].waitForExistence(timeout: 5))
        }
        open()
        for style in ["Grafit", "Sort"] {
            let swatch = app.buttons[style]
            swatch.tap()
            XCTAssertTrue(swatch.isSelected)
            XCTAssertTrue(app.sliders["Dæmp baggrund"].exists)
            app.terminate()
            open()
            XCTAssertTrue(swatch.isSelected)
        }
        app.buttons["Gendan blomme"].tap()
        XCTAssertTrue(app.buttons["Farve"].isSelected)
    }

    func testThemeSurvivesRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.kellyvv.phoneclaw")
        app.launch()
        func capture(_ name: String) {
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = name
            image.lifetime = .keepAlways
            add(image)
        }
        func openAppearance() {
            let menu = app.buttons["Åbn menu"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            app.buttons["Indstillinger · udseende og modeller"].tap()
        }
        capture("Hjem")
        openAppearance()
        let reset = app.buttons["Gendan blomme"]
        reset.tap()
        let slider = app.sliders["Baggrundsfarve"]
        XCTAssertTrue(slider.exists)
        let initial = try XCTUnwrap(slider.value as? String)
        slider.adjust(toNormalizedSliderPosition: 0.25)
        let changed = try XCTUnwrap(slider.value as? String)
        XCTAssertNotEqual(initial, changed)
        capture("Udseende – ændret farve")
        app.terminate()
        app.launch()
        capture("Hjem – ændret farve")
        openAppearance()
        XCTAssertEqual(slider.value as? String, changed)
        reset.tap()
        XCTAssertEqual(slider.value as? String, initial)
    }
}
