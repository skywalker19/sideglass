import Foundation
import XCTest
@testable import Sideglass

final class BriefSourceTests: XCTestCase {
    @MainActor
    func testFolderTracksMissingFileReplacementAndRestoresSelection() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let source = BriefSource(defaults: fixture.defaults)
        XCTAssertEqual(source.status, .unconfigured)
        XCTAssertTrue(source.select(fixture.directory))
        await source.refreshNow()?.value
        XCTAssertEqual(source.status, .missing)

        let latest = fixture.directory.appending(path: "latest.md")
        try "# 第一份\n\n## 摘要\n\n正文".write(to: latest, atomically: true, encoding: .utf8)
        await source.refreshNow()?.value
        XCTAssertEqual(source.status, .ready)
        XCTAssertEqual(source.document?.title, "第一份")
        XCTAssertNotNil(source.modifiedAt)

        try "# 第二份\n\n新的内容".write(to: latest, atomically: true, encoding: .utf8)
        let reopened = BriefSource(defaults: fixture.defaults)
        await reopened.refreshNow()?.value
        XCTAssertEqual(reopened.document?.title, "第二份")
        XCTAssertEqual(reopened.document?.sections.first?.markdown, "新的内容")
    }

    @MainActor
    func testEmptyInvalidAndRemovedFilesClearPreviousDocument() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let file = fixture.directory.appending(path: "brief.markdown")
        try Data(repeating: 65, count: 256 * 1024).write(to: file)
        let source = BriefSource(defaults: fixture.defaults)
        XCTAssertTrue(source.select(file))
        await source.refreshNow()?.value
        XCTAssertEqual(source.status, .ready)

        for (bytes, status): (Data, BriefSource.Status) in [
            (Data(), .empty), (Data([0xff]), .invalid), (Data([0x0]), .invalid),
            (Data(repeating: 65, count: 256 * 1024 + 1), .invalid),
        ] {
            try bytes.write(to: file, options: .atomic)
            await source.refreshNow()?.value
            XCTAssertEqual(source.status, status)
            XCTAssertNil(source.document)
            XCTAssertNil(source.modifiedAt)
        }

        try FileManager.default.removeItem(at: file)
        await source.refreshNow()?.value
        XCTAssertEqual(source.status, .missing)
    }

    @MainActor
    func testReplacingOrDisconnectingSourceDoesNotPublishPreviousRead() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let first = fixture.directory.appending(path: "first.md")
        let second = fixture.directory.appending(path: "second.md")
        try "旧内容".write(to: first, atomically: true, encoding: .utf8)
        try "新内容".write(to: second, atomically: true, encoding: .utf8)
        let source = BriefSource(defaults: fixture.defaults)

        XCTAssertTrue(source.select(first))
        let oldRead = source.refreshNow()
        XCTAssertTrue(source.select(second))
        await oldRead?.value
        await source.refreshNow()?.value
        XCTAssertEqual(source.document?.sections.first?.markdown, "新内容")

        let pending = source.refreshNow()
        source.disconnect()
        await pending?.value
        XCTAssertEqual(source.status, .unconfigured)
        XCTAssertNil(source.document)
        XCTAssertFalse(BriefSource(defaults: fixture.defaults).configured)
    }

    @MainActor
    func testSectionChangesCompareWithTheLastAcknowledgedContent() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let file = fixture.directory.appending(path: "latest.md")
        let source = BriefSource(defaults: fixture.defaults)

        func writeBrief(percentage: Int) throws {
            try "# 简报\n\n## 发布检查清单\n\n准备上线。\n\n灰度比例 **\(percentage)%**。\n\n核对名单。"
                .write(to: file, atomically: true, encoding: .utf8)
        }

        try writeBrief(percentage: 10)
        XCTAssertTrue(source.select(file))
        await source.refreshNow()?.value
        let id = try XCTUnwrap(source.document?.sections.first?.id)
        XCTAssertTrue(source.sectionChanges.isEmpty)

        let later = try XCTUnwrap(source.modifiedAt).addingTimeInterval(30)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
        await source.refreshNow()?.value
        XCTAssertGreaterThan(try XCTUnwrap(source.modifiedAt), later.addingTimeInterval(-1))
        XCTAssertTrue(source.sectionChanges.isEmpty)

        try writeBrief(percentage: 5)
        await source.refreshNow()?.value
        XCTAssertEqual(source.sectionChanges[id]?.previousLine, "灰度比例 10%。")
        XCTAssertEqual(source.sectionChanges[id]?.currentLine, "灰度比例 5%。")
        XCTAssertEqual(source.sectionChanges[id]?.isNew, false)

        try Data().write(to: file, options: .atomic)
        await source.refreshNow()?.value
        XCTAssertEqual(source.status, .empty)
        XCTAssertTrue(source.sectionChanges.isEmpty)

        try writeBrief(percentage: 3)
        await source.refreshNow()?.value
        XCTAssertEqual(source.sectionChanges[id]?.previousLine, "灰度比例 10%。")
        XCTAssertEqual(source.sectionChanges[id]?.currentLine, "灰度比例 3%。")

        try writeBrief(percentage: 10)
        await source.refreshNow()?.value
        XCTAssertTrue(source.sectionChanges.isEmpty)

        try writeBrief(percentage: 7)
        await source.refreshNow()?.value
        source.markSectionRead(id)
        XCTAssertTrue(source.sectionChanges.isEmpty)

        try writeBrief(percentage: 8)
        await source.refreshNow()?.value
        XCTAssertEqual(source.sectionChanges[id]?.previousLine, "灰度比例 7%。")
        XCTAssertEqual(source.sectionChanges[id]?.currentLine, "灰度比例 8%。")
    }

    @MainActor
    func testAddedAndRemovedSectionsAndChangingSource() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let file = fixture.directory.appending(path: "latest.md")
        let other = fixture.directory.appending(path: "other.md")
        let base = "# 简报\n\n## 发布检查清单\n\n核对名单。"
        let expanded = base + "\n\n## 版本说明\n\n新增回滚说明。"
        let source = BriefSource(defaults: fixture.defaults)

        try base.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(source.select(file))
        await source.refreshNow()?.value

        try expanded.write(to: file, atomically: true, encoding: .utf8)
        await source.refreshNow()?.value
        let id = try XCTUnwrap(source.document?.sections.last?.id)
        XCTAssertEqual(source.sectionChanges.count, 1)
        XCTAssertEqual(source.sectionChanges[id]?.isNew, true)
        XCTAssertNil(source.sectionChanges[id]?.previousLine)
        XCTAssertEqual(source.sectionChanges[id]?.currentLine, "新增回滚说明。")

        try base.write(to: file, atomically: true, encoding: .utf8)
        await source.refreshNow()?.value
        XCTAssertTrue(source.sectionChanges.isEmpty)

        try expanded.write(to: file, atomically: true, encoding: .utf8)
        await source.refreshNow()?.value
        XCTAssertEqual(source.sectionChanges[id]?.isNew, true)

        try expanded.write(to: other, atomically: true, encoding: .utf8)
        XCTAssertTrue(source.select(other))
        await source.refreshNow()?.value
        XCTAssertTrue(source.sectionChanges.isEmpty)
        source.disconnect()
        XCTAssertTrue(source.sectionChanges.isEmpty)
    }

    func testMultipleChangedLinesUseStatusWithoutAnExcerpt() {
        let change = BriefSectionChange(previous: "旧说明\n旧名单", current: "新说明\n新名单")
        XCTAssertFalse(change.isNew)
        XCTAssertNil(change.previousLine)
        XCTAssertNil(change.currentLine)
    }

    private struct Fixture {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let suite = "SideglassTests.\(UUID().uuidString)"
        let defaults: UserDefaults

        init() throws {
            defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        func cleanUp() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
