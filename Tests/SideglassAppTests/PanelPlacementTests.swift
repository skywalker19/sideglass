import AppKit
import XCTest
@testable import Sideglass

final class PanelPlacementTests: XCTestCase {
    @MainActor
    func testBrowsingPointerPolicyRestoresNativeCursorRectsWhenEditingOrDetaching() throws {
        _ = NSApplication.shared
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("Cursor rectangles need a connected display.") }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 320),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let probe = PanelWindowReader.WindowProbe(frame: content.bounds)

        probe.keepsArrowPointer = true
        content.addSubview(probe)
        if #available(macOS 15.0, *) {
            XCTAssertTrue(window.areCursorRectsEnabled)
        } else {
            XCTAssertFalse(window.areCursorRectsEnabled)
        }

        probe.keepsArrowPointer = false
        XCTAssertTrue(window.areCursorRectsEnabled)
        probe.keepsArrowPointer = true
        probe.removeFromSuperview()
        XCTAssertTrue(window.areCursorRectsEnabled)
    }

    func testLegacyPlacementRestoresRelativeToDisplayWithNegativeOrigin() throws {
        let data = Data(#"{"leading":32,"top":40,"size":[375,390]}"#.utf8)
        let placement = try JSONDecoder().decode(PanelPlacement.self, from: data)
        XCTAssertTrue(placement.isValid)
        XCTAssertNil(placement.displayID)

        let workArea = CGRect(x: -1_080, y: -200, width: 1_080, height: 1_890)
        let minimum = CGSize(width: 300, height: 320)
        let frame = placement.frame(in: workArea, minimum: minimum)
        XCTAssertEqual(frame, CGRect(x: -1_048, y: 1_260, width: 375, height: 390))
    }

    func testSavedDisplayAndSizeSurviveRoundTripAndClampWhenDisplayShrinks() throws {
        let workArea = CGRect(x: 0, y: 25, width: 1_080, height: 1_890)
        let frame = CGRect(x: 650, y: 1_250, width: 410, height: 610)
        let original = PanelPlacement(frame: frame, in: workArea, displayID: "portrait-display")
        let restored = try JSONDecoder().decode(PanelPlacement.self, from: JSONEncoder().encode(original))
        let minimum = CGSize(width: 300, height: 320)
        XCTAssertEqual(restored.displayID, "portrait-display")
        XCTAssertEqual(restored.frame(in: workArea, minimum: minimum), frame)

        let smallArea = CGRect(x: -400, y: 50, width: 400, height: 500)
        XCTAssertEqual(restored.frame(in: smallArea, minimum: minimum), smallArea)
    }

    @MainActor
    func testAttachingWithMissingDockedDisplayKeepsContentHiddenUntilReveal() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else {
            throw XCTSkip("This AppKit integration test needs a connected display in the test session.")
        }
        let suite = "SideglassTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let placement = PanelPlacement(
            frame: CGRect(x: screen.visibleFrame.minX, y: screen.visibleFrame.minY, width: 375, height: 390),
            in: screen.visibleFrame, displayID: UUID().uuidString
        )
        defaults.set(try JSONEncoder().encode(placement), forKey: "Sideglass.PanelPlacement")
        let controller = PanelWindowController(defaults: defaults)
        let window = NSWindow(
            contentRect: placement.frame(in: screen.visibleFrame, minimum: .zero), styleMask: [.titled, .resizable],
            backing: .buffered, defer: false, screen: screen
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }

        controller.attach(to: window, solidSurface: false)
        XCTAssertTrue(controller.isProtected)
        XCTAssertTrue(try XCTUnwrap(window.screen).visibleFrame.contains(window.frame))

        controller.reveal()
        XCTAssertFalse(controller.isProtected)
    }
}
