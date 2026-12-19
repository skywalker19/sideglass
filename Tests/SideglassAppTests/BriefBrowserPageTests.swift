import Foundation
import SideglassCore
import XCTest
@testable import Sideglass

final class BriefBrowserPageTests: XCTestCase {
    func testDailyFableMatchesTheDisplayedHeading() {
        let document = BriefDocument(markdown: """
        # 每日简报

        今天有一则故事。

        ## 🦊 **每日寓言**｜松鼠与橡果
        树下落了一颗橡果。

        ## 关于每日寓言的整理
        其他章节。
        """)

        XCTAssertEqual(document.sections.map(BriefBrowserPage.isDailyFable), [false, true, false])
    }

    func testPageUsesRichTextAndEscapesContentAndLinks() throws {
        let section = try firstSection("""
        ## 每日寓言 & 故事

        ### 第一段

        一只**松鼠**经过。 [阅读](https://example.org/story?a=1&b=2)

        > *记住秋天。*

        3. 收好橡果。

        | 季节 | 故事 |
        | --- | --- |
        | 秋 | 橡果 |

        ```html
        <script>alert("hello")</script>
        ```

        [本机文件](file:///tmp/example.html) [脚本链接](javascript:alert%281%29)
        """)

        let html = BriefBrowserPage.html(for: section)
        XCTAssertTrue(html.contains("<title>每日寓言 &amp; 故事</title>"))
        XCTAssertTrue(html.contains("<h3>第一段</h3>"))
        XCTAssertTrue(html.contains("<strong>松鼠</strong>"))
        XCTAssertTrue(html.contains("href=\"https://example.org/story?a=1&amp;b=2\""))
        XCTAssertTrue(html.contains("<blockquote><p><em>记住秋天。</em></p></blockquote>"))
        XCTAssertTrue(html.contains("<span>3.</span><p>收好橡果。</p>"))
        XCTAssertTrue(html.contains("<th>季节</th>"))
        XCTAssertTrue(html.contains("<td>橡果</td>"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(&quot;hello&quot;)&lt;/script&gt;"))
        XCTAssertTrue(html.contains("本机文件"))
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertFalse(html.contains("href=\"file:"))
        XCTAssertFalse(html.contains("href=\"javascript:"))
    }

    func testWritingANewerPagePreservesTheEarlierSnapshot() throws {
        let first = try BriefBrowserPage.write(firstSection("## 每日寓言\n旧内容。"))
        defer { try? FileManager.default.removeItem(at: first.deletingLastPathComponent()) }
        let second = try BriefBrowserPage.write(firstSection("## 每日寓言\n新内容。"))
        defer { try? FileManager.default.removeItem(at: second.deletingLastPathComponent()) }

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.pathExtension, "html")
        XCTAssertTrue(try String(contentsOf: first, encoding: .utf8).contains("旧内容。"))
        XCTAssertTrue(try String(contentsOf: second, encoding: .utf8).contains("新内容。"))
    }

    private func firstSection(_ markdown: String) throws -> BriefDocument.Section {
        try XCTUnwrap(BriefDocument(markdown: markdown).sections.first)
    }
}
