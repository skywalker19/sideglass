import SideglassCore
import XCTest
@testable import Sideglass

final class BriefPreviewLayoutTests: XCTestCase {
    func testCompactPanelFitsThreeRoomierRows() {
        let height = BriefPreviewLayout.expandedHeight(
            available: 360, sectionCount: 3, headerHeight: 28, rowHeight: 28, reservedTaskHeight: 116
        )

        XCTAssertEqual(height, 144)
        XCTAssertGreaterThan(height, 360 / 3)
        XCTAssertGreaterThanOrEqual(360 - height, 116)
    }

    func testShortPanelShowsEveryPreviewTitleBeforeReservingPreferredTaskSpace() {
        let height = BriefPreviewLayout.expandedHeight(
            available: 240, sectionCount: 3, headerHeight: 28, rowHeight: 28, reservedTaskHeight: 116
        )

        XCTAssertEqual(height, 144)
    }

    func testCollapsedDailyBriefAndFableTitlesFitAfterBodyIsHidden() {
        let height = BriefPreviewLayout.expandedHeight(
            available: 236, sectionCount: 2, headerHeight: 48, rowHeight: 28, reservedTaskHeight: 116
        )

        XCTAssertEqual(height, 136)
    }

    func testOutlineCapsAtAvailableHeightAfterMinimumTaskControls() {
        let height = BriefPreviewLayout.expandedHeight(
            available: 122, sectionCount: 3, headerHeight: 28, rowHeight: 28,
            reservedTaskHeight: 116, minimumTaskHeight: 30
        )

        XCTAssertEqual(height, 92)
    }

    func testExpandedSectionUsesRemainingSpaceWithoutTakingRoomFromTasks() {
        let height = BriefPreviewLayout.expandedHeight(
            available: 360, sectionCount: 3, headerHeight: 28, rowHeight: 28, reservedTaskHeight: 116,
            showsExpandedSection: true
        )

        XCTAssertEqual(height, 244)
    }

    func testExpandedChapterReservesOutlineAndBodyOverPreferredTaskSpace() {
        let height = BriefPreviewLayout.expandedHeight(
            available: 236, sectionCount: 2, headerHeight: 48, rowHeight: 28,
            reservedTaskHeight: 116, minimumTaskHeight: 30, showsExpandedSection: true
        )

        XCTAssertEqual(height, 164)
    }

    func testExpandedChapterRespectsMinimumTaskControls() {
        let height = BriefPreviewLayout.expandedHeight(
            available: 180, sectionCount: 2, headerHeight: 48, rowHeight: 28,
            reservedTaskHeight: 116, minimumTaskHeight: 30, showsExpandedSection: true
        )

        XCTAssertEqual(height, 150)
    }

    func testTallPanelUsesSpaceForActualPreviewRowsOnly() {
        func height(_ sections: Int) -> CGFloat {
            BriefPreviewLayout.expandedHeight(
                available: 520, sectionCount: sections, headerHeight: 28, rowHeight: 28, reservedTaskHeight: 140
            )
        }

        XCTAssertEqual(height(1), 88)
        XCTAssertEqual(height(3), height(12))
    }

    func testPreviewKeepsDailyFableWhenEarlierChaptersFillThePreview() {
        let document = BriefDocument(markdown: """
        # 今日简报
        ## 每日简报
        ## 评审
        ## 后续计划
        ## 附录
        ## 🦊 **每日寓言**
        """)

        XCTAssertEqual(BriefPreviewLayout.sections(in: document).map(\.id),
                       [document.sections[0].id, document.sections[1].id, document.sections[4].id])
    }

    func testPreviewPreservesOrderWhenDailyFableIsAlreadyVisible() {
        let document = BriefDocument(markdown: """
        # 今日简报
        ## 每日简报
        ## 每日寓言
        ## 评审
        ## 附录
        """)

        XCTAssertEqual(BriefPreviewLayout.sections(in: document), Array(document.sections.prefix(3)))
    }

    func testPreviewPreservesOrderWithoutADailyFable() {
        let document = BriefDocument(markdown: """
        # 今日简报
        ## 每日简报
        ## 评审
        ## 关于每日寓言的整理
        ## 附录
        """)

        XCTAssertEqual(BriefPreviewLayout.sections(in: document), Array(document.sections.prefix(3)))
    }
}
