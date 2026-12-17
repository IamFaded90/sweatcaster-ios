import XCTest
@testable import CastBrowserFeature

final class FilmAppearanceTests: XCTestCase {
    func testSavedLightSpellingsRemainLightWithADarkApp() {
        for saved in ["Lys", "Lyst", "LYS", "  lyst\n"] {
            let theme = FilmAppearance(storedValue: saved)
            XCTAssertEqual(theme, .light)
            XCTAssertFalse(theme.usesDarkAppearance(appIsDark: true))
        }
    }

    func testFollowAppChangesWithTheAppWithoutOverridingSavedChoices() {
        for saved in ["System", "system", "SYSTEM", "Følg appen", "FØLG APPEN"] {
            let automatic = FilmAppearance(storedValue: saved)
            XCTAssertEqual(automatic, .followApp)
            XCTAssertTrue(automatic.usesDarkAppearance(appIsDark: true))
            XCTAssertFalse(automatic.usesDarkAppearance(appIsDark: false))
        }
        for saved in ["Mørk", "Mørkt", "  MØRKT\n"] {
            XCTAssertTrue(FilmAppearance(storedValue: saved).usesDarkAppearance(appIsDark: false))
        }
    }

    func testMissingOrUnrecognisedValuesFollowTheApp() {
        for saved in ["", "removed-theme"] {
            XCTAssertEqual(FilmAppearance(storedValue: saved), .followApp)
        }
    }

    func testFollowAppUsesHostPaletteAndExplicitDarkIsCinemaBlack() {
        let automatic = FilmAppearance.followApp
        XCTAssertEqual(automatic.palette(appIsDark: true, hostTheme: "OLED Sort"), .oled)
        XCTAssertEqual(automatic.palette(appIsDark: false, hostTheme: "OLED Sort"), .cream)
        XCTAssertEqual(automatic.palette(appIsDark: true, hostTheme: "Faded"), .blue)
        XCTAssertEqual(automatic.palette(appIsDark: false, hostTheme: "Faded"), .cream)
        XCTAssertEqual(FilmAppearance.light.palette(appIsDark: true, hostTheme: "OLED Sort"), .cream)
        XCTAssertEqual(FilmAppearance.dark.palette(appIsDark: true, hostTheme: "OLED Sort"), .oled)
        XCTAssertEqual(FilmAppearance.dark.palette(appIsDark: false, hostTheme: "OLED Sort"), .oled)
        XCTAssertEqual(FilmAppearance.dark.palette(appIsDark: true, hostTheme: "Faded"), .oled)
    }
}
