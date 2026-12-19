import Foundation
import XCTest
import SideglassCore

final class CompactTaskListTests: XCTestCase {
    func testPendingTasksPrecedeCompletedWithStableOrderAndOverflow() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var board = Board.demo(now: now)
        let yesterday = try XCTUnwrap(board.tasks.first)
        XCTAssertTrue(board.setCompleted(true, for: yesterday.id))
        let today = board.tasks(in: .today, now: now)
        let list = CompactTaskList(today: today, upcoming: [], unscheduled: [], capacity: 2)

        XCTAssertEqual(list.group, .today)
        XCTAssertEqual(list.visible.map(\.id), Array(today.dropFirst().prefix(2)).map(\.id))
        XCTAssertEqual(list.next?.id, today[3].id)
        XCTAssertEqual(list.remaining, today.count - 2)
        XCTAssertEqual(list.total, today.count)
        XCTAssertEqual(list.completed, 1)
    }

    func testEmptyTodayFallsBackToUnscheduledAndKeepsUpcomingReachable() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let board = Board.demo(now: now)
        let upcoming = try XCTUnwrap(board.tasks(in: .upcoming, now: now).first)
        let unscheduled = try XCTUnwrap(board.tasks(in: .unscheduled, now: now).first)
        let list = CompactTaskList(today: [], upcoming: [upcoming], unscheduled: [unscheduled], capacity: 4)

        XCTAssertEqual(list.group, .unscheduled)
        XCTAssertEqual(list.visible, [unscheduled])
        XCTAssertEqual(list.next, upcoming)
        XCTAssertEqual(list.remaining, 0)
    }

    func testAllCompletedAreReachableAndEmptyListIsSafe() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var board = Board.demo(now: now)
        let id = try XCTUnwrap(board.add(title: "测试待办", notes: "", now: now))
        XCTAssertTrue(board.setCompleted(true, for: id))
        let tasks = board.visibleTasks(showDemo: false)
        let list = CompactTaskList(today: tasks, upcoming: [], unscheduled: [], capacity: 1)

        XCTAssertEqual(list.visible, tasks)
        XCTAssertEqual(list.total, list.completed)
        XCTAssertNil(list.next)
        XCTAssertNil(CompactTaskList(today: [], upcoming: [], unscheduled: [], capacity: 0).next)
    }
}
