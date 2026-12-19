import SwiftUI
import XCTest
@testable import Sideglass

final class PanelMagnificationTests: XCTestCase {
    private let row = CGRect(x: 12, y: 28, width: 276, height: 28)

    func testHoverEnlargesNearestTargetAndFallsOffAcrossAdjacentRows() {
        let nearest = PanelMagnification(pointer: CGPoint(x: 120, y: 42), row: row)
        let adjacent = PanelMagnification(pointer: CGPoint(x: 120, y: 70), row: row)
        let distant = PanelMagnification(pointer: CGPoint(x: 120, y: 98), row: row)

        XCTAssertEqual(nearest.strength, 1)
        XCTAssertGreaterThan(adjacent.targetSize, distant.targetSize)
        XCTAssertLessThan(adjacent.targetSize, nearest.targetSize)
        XCTAssertEqual(nearest.targetSize, 26)
        XCTAssertEqual(nearest.iconScale, 1.70, accuracy: 0.001)
        XCTAssertEqual(nearest.checkboxScale, 1.42, accuracy: 0.001)
        XCTAssertEqual(nearest.labelScale, 1.15, accuracy: 0.001)
        XCTAssertGreaterThan(nearest.rowHighlight, adjacent.rowHighlight)
        XCTAssertGreaterThan(nearest.checkboxScale, adjacent.checkboxScale)
        XCTAssertEqual(distant.iconScale, 1)
    }

    func testPointerExitAndReduceMotionKeepTargetsAtRest() {
        let exited = PanelMagnification(pointer: nil, row: row)
        let reduced = PanelMagnification(pointer: CGPoint(x: 120, y: 42), row: row, reduceMotion: true)
        let outside = PanelMagnification(pointer: CGPoint(x: 350, y: 42), row: row)

        XCTAssertEqual(exited.strength, 0)
        XCTAssertEqual(outside.strength, 0)
        XCTAssertEqual(reduced.strength, 1)
        XCTAssertEqual(reduced.targetSize, exited.targetSize)
        XCTAssertEqual(reduced.iconScale, exited.iconScale)
        XCTAssertEqual(reduced.labelScale, exited.labelScale)
        XCTAssertGreaterThan(reduced.rowHighlight, exited.rowHighlight)
    }

    @MainActor
    func testEnlargedIconKeepsTheSameLayoutSlot() throws {
        func image(at point: CGPoint?) throws -> CGImage {
            let effect = PanelMagnification(pointer: point, row: row)
            let renderer = ImageRenderer(content: PanelActionIcon(symbol: "chevron.right", effect: effect))
            return try XCTUnwrap(renderer.cgImage)
        }

        let resting = try image(at: nil)
        let hovered = try image(at: CGPoint(x: 120, y: 42))
        XCTAssertEqual(resting.width, hovered.width)
        XCTAssertEqual(resting.height, hovered.height)
        let restingPixels = try XCTUnwrap(resting.dataProvider?.data) as Data
        let hoveredPixels = try XCTUnwrap(hovered.dataProvider?.data) as Data
        XCTAssertTrue(restingPixels != hoveredPixels)
    }
}
