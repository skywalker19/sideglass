import Foundation
import XCTest
@testable import SideglassCore

final class BriefDocumentTests: XCTestCase {
    func testReadingNavigationUsesSectionIdentityAndStopsAtDocumentEnds() throws {
        let document = BriefDocument(markdown: "# 简报\n\n## 摘要\n第一节\n\n## 摘要\n第二节\n\n## 参考\n第三节")
        let ids = document.sections.map(\.id)
        XCTAssertEqual(ids.count, 3)
        let start = try XCTUnwrap(document.readingPosition(for: ids[0]))
        XCTAssertNil(start.previousID)
        XCTAssertEqual(start.nextID, ids[1])
        let middle = try XCTUnwrap(document.readingPosition(for: ids[1]))
        XCTAssertEqual(middle.index, 1)
        XCTAssertEqual(middle.count, 3)
        XCTAssertEqual(middle.previousID, ids[0])
        XCTAssertEqual(middle.nextID, ids[2])
        XCTAssertNil(document.readingPosition(for: ids[2])?.nextID)
        XCTAssertNil(document.readingPosition(for: "已删除的章节"))
    }

    func testOrderedSectionsPreserveGeneralMarkdown() {
        let document = BriefDocument(markdown: """
        # 每日摘要

        一段导语。

        ## 📌 收藏列表 ##

        - [参考资料](https://example.com)
          - 内嵌条目

        ### 补充
        **按主题归档。**

        ## 学习列表
        1. 回顾一个概念

        ## 每日寓言
        读一则短故事。

        ## 其他记录
        保留自定义栏目。
        """)

        XCTAssertEqual(document.title, "每日摘要")
        XCTAssertEqual(document.sections.map(\.title), [nil, "📌 收藏列表", "学习列表", "每日寓言", "其他记录"])
        XCTAssertEqual(document.sections.map(\.markdown), [
            "一段导语。",
            """
            - [参考资料](https://example.com)
              - 内嵌条目

            ### 补充
            **按主题归档。**
            """,
            "1. 回顾一个概念",
            "读一则短故事。",
            "保留自定义栏目。",
        ])
    }

    func testHeadingIDsRemainStableAndFencesKeepTheirContents() {
        let source = """
        # 摘要
        ## 记录
        段落甲。
        ````text
        # 不是文档标题
        ```
        ## 不是栏目
        ````
        ~~~
        ## 也不是栏目
        ~~~
        ## 记录
        段落乙。
        """
        let document = BriefDocument(markdown: source)
        let refreshed = BriefDocument(markdown: source.replacingOccurrences(of: "段落乙。", with: "更新的内容。"))

        XCTAssertEqual(document.title, "摘要")
        XCTAssertEqual(document.sections.map(\.title), ["记录", "记录"])
        XCTAssertEqual(Set(document.sections.map(\.id)).count, 2)
        XCTAssertEqual(document.sections.map(\.id), refreshed.sections.map(\.id))
        XCTAssertEqual(document.sections.first?.markdown, """
        段落甲。
        ````text
        # 不是文档标题
        ```
        ## 不是栏目
        ````
        ~~~
        ## 也不是栏目
        ~~~
        """)
        XCTAssertEqual(refreshed.sections.last?.markdown, "更新的内容。")
    }

    func testUnsectionedContentAndEmptyDocument() {
        let document = BriefDocument(markdown: "\u{FEFF}\r\n- **要点**  \r\n- 另一个条目\r\n")
        XCTAssertNil(document.title)
        XCTAssertEqual(document.sections.count, 1)
        XCTAssertEqual(document.sections.first?.id, "intro")
        XCTAssertNil(document.sections.first?.title)
        XCTAssertEqual(document.sections.first?.markdown, "- **要点**  \n- 另一个条目")
        XCTAssertTrue(BriefDocument(markdown: "\n  \t").sections.isEmpty)
        XCTAssertTrue(BriefDocument(markdown: "# 标题\n").sections.isEmpty)
    }

    func testPeerTopHeadingsAndIndentedCodeKeepTheirRoles() {
        let document = BriefDocument(markdown: """
        # 记录 C#
        第一部分。

            # 缩进代码

        # **另一部分**
        第二部分。
        """)
        XCTAssertNil(document.title)
        XCTAssertEqual(document.sections.map(\.title), ["记录 C#", "**另一部分**"])
        XCTAssertEqual(document.sections.first?.markdown, "第一部分。\n\n    # 缩进代码")
    }
}
