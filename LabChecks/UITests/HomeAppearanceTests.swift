import XCTest

final class HomeAppearanceTests: XCTestCase {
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
