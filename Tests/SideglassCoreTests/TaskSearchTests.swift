import Foundation
import SideglassCore
import XCTest

final class TaskSearchTests: XCTestCase {
    func testFindsChineseWordsAcrossTitleNotesAndSource() {
        let hit = BoardTask(importing: ImportedTodo(id: "a", title: "复核草稿", notes: "发布计划"), source: .notion)
        let other = BoardTask(importing: ImportedTodo(id: "b", title: "复核草稿", notes: "发布计划"), source: .reminders)
        XCTAssertEqual(TaskSearch.matching([other, hit], query: "  复核\nNotion 计划 ").map(\.id), [hit.id])
    }

    func testRanksExactTitlesAndFoldsCaseWidthAndAccents() {
        let noteMatch = BoardTask(importing: ImportedTodo(id: "a", title: "练习", notes: "café"), source: .notion)
        let exact = BoardTask(importing: ImportedTodo(id: "b", title: "Café"), source: .reminders)
        let prefix = BoardTask(importing: ImportedTodo(id: "c", title: "Café 笔记"), source: .notion)
        XCTAssertEqual(TaskSearch.matching([noteMatch, prefix, exact], query: "ＣＡＦＥ").map(\.id), [exact.id, prefix.id, noteMatch.id])
    }

    func testEmptyQueryKeepsBoardOrderAndNoMatchIsEmpty() {
        let tasks = Board.demo().tasks
        XCTAssertEqual(TaskSearch.matching(tasks, query: "  \n\t"), tasks)
        XCTAssertTrue(TaskSearch.matching(tasks, query: "不存在的任务").isEmpty)
    }

    func testAllTasksGroupingUsesSameDayBoundaryAsBoardOverview() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3_600))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let board = Board.demo(now: now, calendar: calendar)
        let visible = TaskSearch.matching(board.tasks, query: "")
        let categories = Dictionary(grouping: visible) { TaskGroup(dueAt: $0.dueAt, relativeTo: now, calendar: calendar) }

        for group in TaskGroup.allCases {
            XCTAssertEqual(categories[group], board.tasks(in: group, now: now, calendar: calendar))
        }
    }
}
