import Foundation
import XCTest
@testable import Sideglass

final class PanelSettingsTests: XCTestCase {
    @MainActor
    func testAppearanceChoicesKeepIndependentDayAndNightPreferencesAfterReopening() throws {
        let suite = "SideglassTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let appearance = AppearanceSettings(defaults: defaults)

        appearance.select(PanelTheme.classic.rawValue)
        appearance.select(.light)
        appearance.select(PanelTheme.tech.rawValue)
        appearance.select(.dark)
        let reopened = AppearanceSettings(defaults: defaults)
        XCTAssertEqual(reopened.theme, .tech)
        XCTAssertEqual(reopened.colorScheme, .dark)
        reopened.select(PanelTheme.classic.rawValue)
        XCTAssertEqual(reopened.colorScheme, .light)

        reopened.select(AppearanceSettings.dailyChoice)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        reopened.refresh(now: date)
        let dailyTheme = reopened.theme
        let daily = AppearanceSettings(defaults: defaults)
        daily.refresh(now: date)
        XCTAssertEqual(daily.choice, AppearanceSettings.dailyChoice)
        XCTAssertEqual(daily.theme, dailyTheme)
    }

    @MainActor
    func testDockWithoutAnOpenPanelDoesNotSavePlacement() throws {
        let suite = "SideglassTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = PanelWindowController(defaults: defaults)

        XCTAssertFalse(window.dock())
        XCTAssertNil(defaults.data(forKey: "Sideglass.PanelPlacement"))
    }

    @MainActor
    func testSizeSelectedInSettingsIsRestoredWhenPanelOpens() throws {
        let suite = "SideglassTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let panel = PanelWindowController(defaults: defaults)

        panel.setMode(.half)
        XCTAssertEqual(PanelWindowController(defaults: defaults).mode, .half)
        panel.setMode(.compact)
        XCTAssertEqual(PanelWindowController(defaults: defaults).mode, .compact)
    }
}
