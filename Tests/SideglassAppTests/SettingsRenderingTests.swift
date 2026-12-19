import AppKit
import SwiftUI
import XCTest
@testable import Sideglass

final class SettingsRenderingTests: XCTestCase {
    @MainActor
    func testDefaultRenderingDoesNotDependOnSavedIDCharacters() throws {
        let firstID = String(repeating: "1", count: 32)
        let secondID = String(repeating: "b", count: 32)
        let first = try image(of: NotionSourceIDField(id: .constant(firstID)))
        let second = try image(of: NotionSourceIDField(id: .constant(secondID)))
        let unconfigured = try image(of: NotionSourceIDField(id: .constant("")))

        XCTAssertTrue(first == second, "Different saved IDs must render the same when hidden")
        XCTAssertTrue(first != unconfigured, "Configured and unconfigured states should be distinguishable")
    }

    @MainActor
    func testFieldNameAndSelectedValueRenderWithMenuClosed() throws {
        func picker(title: LocalizedStringKey, value: String) -> some View {
            SettingsPicker(title: title, value: value, selection: .constant(true)) {
                Text("是").tag(true)
                Text("否").tag(false)
            }
        }

        let baseline = try image(of: picker(title: "复选框", value: "已完成"))
        let differentTitle = try image(of: picker(title: "状态字段", value: "已完成"))
        let differentValue = try image(of: picker(title: "复选框", value: "待处理"))
        XCTAssertTrue(baseline != differentTitle, "The field name should be visible with the menu closed")
        XCTAssertTrue(baseline != differentValue, "The selected value should be visible with the menu closed")
    }

    @MainActor
    private func image<Content: View>(of content: Content) throws -> Data {
        let renderer = ImageRenderer(content:
            VStack { content }
                .frame(width: 380, height: 45)
                .environment(\.colorScheme, .light)
        )
        let image = try XCTUnwrap(renderer.cgImage)
        return try XCTUnwrap(image.dataProvider?.data) as Data
    }
}
