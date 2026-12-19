import Foundation
import XCTest
@testable import SideglassCore

final class BoardTests: XCTestCase {
    private func date(_ day: Int, _ hour: Int, _ minute: Int, in calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
    }

    private func sampleCalendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 60 * 60))
        return calendar
    }

    func testDemoProvidesAllTaskGroups() throws {
        let calendar = try sampleCalendar()
        let now = try date(15, 9, 30, in: calendar)
        let board = Board.demo(now: now, calendar: calendar)

        let today = board.tasks(in: .today, now: now, calendar: calendar)
        XCTAssertEqual(today.count, 5)
        let overdue = try XCTUnwrap(today.first?.dueAt)
        XCTAssertLessThan(overdue, calendar.startOfDay(for: now))
        XCTAssertEqual(board.tasks(in: .upcoming, now: now, calendar: calendar).count, 1)
        XCTAssertEqual(board.tasks(in: .unscheduled, now: now, calendar: calendar).count, 1)
    }

    func testNewTaskKeepsNotesAndUsesLocalDateForGrouping() throws {
        let calendar = try sampleCalendar()
        let beforeMidnight = try date(15, 23, 59, in: calendar)
        let afterMidnight = try date(16, 0, 1, in: calendar)
        var board = Board.demo(now: beforeMidnight, calendar: calendar)

        let id = try XCTUnwrap(board.add(title: "  核对演示清单  ", notes: "第一项\n\n第二项", now: afterMidnight))
        XCTAssertFalse(board.tasks(in: .today, now: beforeMidnight, calendar: calendar).contains { $0.id == id })
        XCTAssertEqual(board.tasks(in: .upcoming, now: beforeMidnight, calendar: calendar).first?.id, id)

        let task = try XCTUnwrap(board.tasks(in: .today, now: afterMidnight, calendar: calendar).first)
        XCTAssertEqual(task.id, id)
        XCTAssertEqual(task.title, "核对演示清单")
        XCTAssertEqual(task.notes, "第一项\n\n第二项")
        XCTAssertEqual(task.source, .local)
    }

    func testBlankAndOversizedInputDoNotCreateTasks() {
        let now = Date()
        var board = Board.demo(now: now)
        let taskCount = board.tasks.count

        XCTAssertNil(board.add(title: "  \n", notes: "一段描述", now: now))
        XCTAssertNil(board.add(title: String(repeating: "字", count: 121), notes: "", now: now))
        XCTAssertNil(board.add(title: "待办", notes: String(repeating: "字", count: 1_201), now: now))
        XCTAssertEqual(board.tasks.count, taskCount)
    }

    func testUndoDeletionRestoresOriginalTaskAndOrderAfterAnotherAdd() throws {
        let now = Date()
        var board = Board.demo(now: now)
        let deletedID = try XCTUnwrap(board.add(title: "要恢复的待办", notes: "[原文](https://example.com)", now: now))
        _ = board.add(title: "保留的待办", notes: "", now: now)
        XCTAssertTrue(board.setCompleted(true, for: deletedID))
        let originalTasks = board.tasks

        XCTAssertFalse(board.canUndoDeletion)
        XCTAssertTrue(board.deleteLocalTask(deletedID))
        XCTAssertFalse(board.tasks.contains { $0.id == deletedID })
        XCTAssertTrue(board.canUndoDeletion)
        let newID = try XCTUnwrap(board.add(title: "后来新增的待办", notes: "", now: now))
        let addedTask = try XCTUnwrap(board.tasks.first { $0.id == newID })

        XCTAssertEqual(board.undoDeletion(), deletedID)
        XCTAssertEqual(board.tasks, [addedTask] + originalTasks)
        XCTAssertFalse(board.canUndoDeletion)
        XCTAssertNil(board.undoDeletion())
    }

    func testUndoDeletionOnlyRestoresLatestDeletedTask() throws {
        let now = Date()
        var board = Board.demo(now: now)
        let first = try XCTUnwrap(board.add(title: "先删除", notes: "", now: now))
        let second = try XCTUnwrap(board.add(title: "后删除", notes: "", now: now))

        XCTAssertTrue(board.deleteLocalTask(first))
        XCTAssertTrue(board.deleteLocalTask(second))
        XCTAssertFalse(board.deleteLocalTask(second))
        XCTAssertEqual(board.undoDeletion(), second)
        XCTAssertTrue(board.tasks.contains { $0.id == second })
        XCTAssertFalse(board.tasks.contains { $0.id == first })
        XCTAssertNil(board.undoDeletion())
    }

    func testDeletingRequiresALocalTask() throws {
        var board = Board.demo()
        let notionExample = try XCTUnwrap(board.tasks.first { $0.source == .notion })
        let reminderExample = try XCTUnwrap(board.tasks.first { $0.source == .reminders })
        for source in [TaskSource.notion, .reminders] {
            let imported = BoardTask(importing: ImportedTodo(id: "fixture", title: "导入任务"), source: source)
            XCTAssertFalse(imported.canDeleteLocally)
            XCTAssertFalse(board.deleteLocalTask(imported.id))
        }
        XCTAssertFalse(board.deleteLocalTask(notionExample.id))
        XCTAssertFalse(board.deleteLocalTask(reminderExample.id))
        XCTAssertFalse(board.canUndoDeletion)
    }

    func testCompletionWorksForAllExamplesAndKeepsTaskOrder() throws {
        var board = Board.demo()
        let initialIDs = board.tasks.map(\.id)
        let notionExample = try XCTUnwrap(board.tasks.first { $0.source == .notion })
        let editable = try XCTUnwrap(board.tasks.first { $0.source == .reminders })

        XCTAssertTrue(board.setCompleted(true, for: notionExample.id))
        XCTAssertEqual(board.tasks.first { $0.id == notionExample.id }?.isCompleted, true)
        XCTAssertFalse(board.setCompleted(true, for: UUID()))

        XCTAssertTrue(board.setCompleted(true, for: editable.id))
        XCTAssertEqual(board.tasks.first { $0.id == editable.id }?.isCompleted, true)
        XCTAssertTrue(board.setCompleted(false, for: editable.id))
        XCTAssertEqual(board.tasks.first { $0.id == editable.id }?.isCompleted, false)
        XCTAssertEqual(board.tasks.map(\.id), initialIDs)
    }

    func testConnectedViewKeepsLocalTasksAndGroupsImports() throws {
        let calendar = try sampleCalendar()
        let now = try date(15, 9, 30, in: calendar)
        var board = Board.demo(now: now, calendar: calendar)
        let local = try XCTUnwrap(board.add(title: "本机待办", notes: "", now: now))
        let reminder = BoardTask(importing: ImportedTodo(id: "fixture-a", title: "有日期", dueAt: now), source: .reminders)
        let notion = BoardTask(importing: ImportedTodo(id: "fixture-b", title: "无日期", isCompleted: true), source: .notion)
        let imported = [reminder, notion]

        XCTAssertEqual(board.tasks(in: .today, now: now, calendar: calendar, including: imported, showDemo: false).map(\.id), [local, reminder.id])
        XCTAssertEqual(board.tasks(in: .unscheduled, now: now, calendar: calendar, including: imported, showDemo: false), [notion])
        XCTAssertTrue(notion.isCompleted)
        XCTAssertFalse(board.setCompleted(true, for: reminder.id))
    }

    func testEditPreservesIdentityDueDateAndCompletionAndCanClearNotes() throws {
        let now = Date()
        var board = Board.demo(now: now)
        let id = try XCTUnwrap(board.add(title: "旧标题", notes: "旧描述", now: now))
        XCTAssertTrue(board.setCompleted(true, for: id))
        XCTAssertFalse(board.edit(TodoUpdate(title: "  ", notes: "不能保存"), for: id))
        XCTAssertEqual(board.tasks.first?.notes, "旧描述")
        XCTAssertTrue(board.edit(TodoUpdate(title: " 新标题 ", notes: ""), for: id))
        XCTAssertEqual(board.tasks.first?.id, id)
        XCTAssertEqual(board.tasks.first?.dueAt, now)
        XCTAssertEqual(board.tasks.first?.title, "新标题")
        XCTAssertEqual(board.tasks.first?.notes, "")
        XCTAssertEqual(board.tasks.first?.isCompleted, true)
    }

    func testLocalSnapshotPreservesTaskOrderAndStateWithoutSavingDemoTasks() throws {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var board = Board.demo(now: now)
        let sample = try XCTUnwrap(board.tasks.last { $0.source == .local })
        XCTAssertTrue(board.setCompleted(true, for: sample.id))
        let first = try XCTUnwrap(board.add(title: "初稿", notes: "草稿说明", now: now))
        let second = try XCTUnwrap(board.add(title: "稍后处理", notes: "", now: now.addingTimeInterval(60)))
        XCTAssertTrue(board.edit(TodoUpdate(title: "修改后的待办", notes: "[资料](https://example.com/reference)"), for: first))
        XCTAssertTrue(board.setCompleted(true, for: first))

        let data = try JSONEncoder().encode(board.localSnapshot)
        let snapshot = try JSONDecoder().decode(Board.LocalSnapshot.self, from: data)
        let restored = Board.demo(now: now.addingTimeInterval(86_400), localSnapshot: snapshot)

        XCTAssertEqual(restored.localSnapshot, snapshot)
        XCTAssertEqual(restored.visibleTasks(showDemo: false), board.visibleTasks(showDemo: false))
        XCTAssertEqual(restored.visibleTasks(showDemo: false).map(\.id), [second, first])
        XCTAssertFalse(restored.tasks.contains { $0.id == sample.id })
        XCTAssertFalse(restored.tasks.contains { $0.isDemo && $0.isCompleted })
    }

    func testLocalSnapshotPreservesDeletionAndRestorationAcrossReloads() throws {
        let now = Date()
        var board = Board.demo(now: now)
        let id = try XCTUnwrap(board.add(title: "临时待办", notes: "", now: now))
        XCTAssertTrue(board.deleteLocalTask(id))

        let deleted = Board.demo(now: now, localSnapshot: board.localSnapshot)
        XCTAssertTrue(deleted.visibleTasks(showDemo: false).isEmpty)
        XCTAssertFalse(deleted.canUndoDeletion)

        XCTAssertEqual(board.undoDeletion(), id)
        let restored = Board.demo(now: now, localSnapshot: board.localSnapshot)
        XCTAssertEqual(restored.visibleTasks(showDemo: false).map(\.id), [id])
    }

    func testLocalSnapshotRejectsAnUnsupportedVersionAndDuplicateIdentifiers() throws {
        let unsupported = Data(#"{"version":2,"tasks":[]}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(Board.LocalSnapshot.self, from: unsupported))

        let task = #"{"id":"564BE8BB-F55E-4AE0-A9BC-0913611A605C","title":"待办","notes":"","isCompleted":false}"#
        let duplicate = Data("{\"version\":1,\"tasks\":[\(task),\(task)]}".utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(Board.LocalSnapshot.self, from: duplicate))
    }
}
