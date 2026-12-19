import Foundation
import SideglassCore
import XCTest

final class WebLinkTextTests: XCTestCase {
    func testMarkdownAndPlainWebAddressesExposeTheirOwnTargets() {
        let text = WebLinkText.inline(
            "先看 [资料](https://example.org/ref?tab=1)，再看 https://example.org/guide，稍后复盘。"
        )
        let links = text.runs[\.link].compactMap { url, range -> String? in
            guard let url else { return nil }
            return "\(String(text[range].characters)) → \(url.absoluteString)"
        }

        XCTAssertEqual(links, [
            "资料 → https://example.org/ref?tab=1",
            "https://example.org/guide → https://example.org/guide",
        ])
        XCTAssertTrue(String(text.characters).contains("，稍后复盘。"))
    }

    func testDisallowedTargetsAndCodeDoNotBecomeLinks() {
        let text = WebLinkText.inline("""
        [本地](file:///tmp/sample) [脚本](javascript:example) [相对](./sample) \
        [带凭据](https://user:password@example.org/) `https://example.org/code` \
        <https://example.org/download>
        """)
        XCTAssertEqual(text.runs.compactMap(\.link).map(\.absoluteString), ["https://example.org/download"])
    }

    func testLocalTaskEditingRefreshesLinksWhileKeepingOriginalText() throws {
        let now = Date()
        var board = Board.demo(now: now)
        let raw = "[资料](https://example.org/start)"
        let id = try XCTUnwrap(board.add(title: raw, notes: "步骤 *一* / *二*", now: now))
        let task = try XCTUnwrap(board.tasks.first)
        XCTAssertEqual(task.title, raw)
        XCTAssertEqual(String(task.displayTitle.characters), "资料")
        XCTAssertEqual(task.displayTitle.runs.first?.link?.absoluteString, "https://example.org/start")
        XCTAssertEqual(String(task.displayNotes.characters), "步骤 *一* / *二*")

        XCTAssertTrue(board.edit(TodoUpdate(notes: "https://example.org/next"), for: id))
        XCTAssertEqual(board.tasks.first?.displayNotes.runs.first?.link?.absoluteString, "https://example.org/next")
        XCTAssertTrue(board.edit(TodoUpdate(notes: ""), for: id))
        XCTAssertEqual(board.tasks.first?.displayNotes.characters.isEmpty, true)
    }

    func testImportedReminderAttachmentUsesAllowedWebScheme() throws {
        let web = try XCTUnwrap(URL(string: "https://example.org/task"))
        let file = URL(fileURLWithPath: "/tmp/example")
        let allowed = BoardTask(importing: ImportedTodo(id: "a", title: "待办", attachmentURL: web), source: .reminders)
        let rejected = BoardTask(importing: ImportedTodo(id: "b", title: "待办", attachmentURL: file), source: .reminders)

        XCTAssertEqual(allowed.attachmentURL, web)
        XCTAssertNil(rejected.attachmentURL)
    }
}
