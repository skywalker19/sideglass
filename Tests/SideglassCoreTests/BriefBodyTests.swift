import Foundation
import XCTest
@testable import SideglassCore

final class BriefBodyTests: XCTestCase {
    func testSectionRendersHeadingsListsQuotesAndCodeAsBlocks() throws {
        let markdown = """
        # 每日简报

        ## 收藏列表

        ### 今天要读

        2. **第一篇**
           - 后续阅读
        3. 第二篇

        > 留一段时间读原文。

        ---

        ```swift
        let example = true
        ```
        """
        let document = BriefDocument(markdown: markdown)
        let section = try XCTUnwrap(document.sections.first)
        let passages = section.body.blocks.compactMap { block -> BriefBody.Passage? in
            if case .passage(let passage) = block { return passage }
            return nil
        }
        XCTAssertEqual(passages.map(\.style), [.heading(3), .paragraph, .paragraph, .paragraph, .paragraph, .rule, .code])
        XCTAssertEqual(passages.map(\.marker), [nil, "2.", "•", "3.", nil, nil, nil])
        XCTAssertEqual(passages.map(\.listDepth), [0, 1, 2, 1, 0, 0, 0])
        XCTAssertEqual(passages[4].quoteDepth, 1)
        XCTAssertEqual(String(passages[1].text.characters), "第一篇")
        XCTAssertTrue(passages[1].text.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        XCTAssertEqual(String(passages[6].text.characters), "let example = true\n")
    }

    func testTableKeepsRowsAndOnlyWebLinksAreActive() throws {
        let body = BriefBody(markdown: """
        | 条目 | 阅读 |
        | --- | --- |
        | 示例 | [原文](https://example.org/article) |

        [本机路径](file:///tmp/sample) [相对链接](./local.md) [网页](http://example.org/)
        """)
        guard case .table(let rows) = body.blocks.first, case .passage(let sentence) = body.blocks.last else {
            return XCTFail("Expected a table and a paragraph")
        }
        XCTAssertEqual(rows.map(\.isHeader), [true, false])
        XCTAssertEqual(rows.map { $0.cells.map { String($0.characters) } }, [["条目", "阅读"], ["示例", "原文"]])
        XCTAssertEqual(rows[1].cells[1].runs.first?.link?.absoluteString, "https://example.org/article")
        XCTAssertEqual(sentence.text.runs.compactMap(\.link).map(\.absoluteString), ["http://example.org/"])
        XCTAssertTrue(String(sentence.text.characters).contains("本机路径"))
    }

    func testBareAddressInBriefStopsAtSentencePunctuation() throws {
        let body = BriefBody(markdown: "请查看 https://example.org/brief。下一节是待办。")
        guard case .passage(let passage) = body.blocks.first else { return XCTFail("Expected a paragraph") }
        XCTAssertEqual(passage.text.runs.compactMap(\.link).map(\.absoluteString), ["https://example.org/brief"])
        XCTAssertTrue(String(passage.text.characters).hasSuffix("。下一节是待办。"))
    }
}
