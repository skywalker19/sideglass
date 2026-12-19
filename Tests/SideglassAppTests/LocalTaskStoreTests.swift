import Foundation
import SideglassCore
import XCTest
@testable import Sideglass

final class LocalTaskStoreTests: XCTestCase {
    @MainActor
    func testReloadRestoresSavedTasksAndDeletion() throws {
        let file = makeFileURL()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = LocalTaskStore(file: file)
        XCTAssertFalse(store.hasLoadError)

        var board = store.board
        let id = try XCTUnwrap(board.add(title: "First task", notes: "Example notes", now: .now))
        XCTAssertTrue(board.setCompleted(true, for: id))
        try store.save(board)

        let reloaded = LocalTaskStore(file: file)
        XCTAssertEqual(reloaded.board.visibleTasks(showDemo: false), board.visibleTasks(showDemo: false))
        var afterDeletion = reloaded.board
        XCTAssertTrue(afterDeletion.deleteLocalTask(id))
        try reloaded.save(afterDeletion)

        let afterRestart = LocalTaskStore(file: file)
        XCTAssertTrue(afterRestart.board.visibleTasks(showDemo: false).isEmpty)
        XCTAssertFalse(afterRestart.board.canUndoDeletion)
    }

    @MainActor
    func testCorruptFileIsPreservedAndFailedChangeIsNotPublished() throws {
        let file = makeFileURL()
        let folder = file.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let badData = Data("{invalid".utf8)
        try badData.write(to: file)

        let store = LocalTaskStore(file: file)
        XCTAssertTrue(store.hasLoadError)
        var board = store.board
        XCTAssertNotNil(board.add(title: "New task", notes: "", now: .now))
        XCTAssertThrowsError(try store.save(board))
        XCTAssertTrue(store.board.visibleTasks(showDemo: false).isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), badData)
    }

    @MainActor
    func testStaleStoreRefreshesWithoutOverwritingAndCanRetry() throws {
        let file = makeFileURL()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let first = LocalTaskStore(file: file)
        let second = LocalTaskStore(file: file)
        var firstBoard = first.board
        XCTAssertNotNil(firstBoard.add(title: "First task", notes: "", now: .now))
        try first.save(firstBoard)

        var secondBoard = second.board
        XCTAssertNotNil(secondBoard.add(title: "Second task", notes: "", now: .now))
        XCTAssertThrowsError(try second.save(secondBoard))
        XCTAssertEqual(second.board.localSnapshot, first.board.localSnapshot)

        secondBoard = second.board
        XCTAssertNotNil(secondBoard.add(title: "Second task", notes: "", now: .now))
        try second.save(secondBoard)
        XCTAssertEqual(LocalTaskStore(file: file).board.visibleTasks(showDemo: false).map(\.title),
                       ["Second task", "First task"])
    }

    private func makeFileURL() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "SideglassTaskStoreTests-\(UUID())", directoryHint: .isDirectory)
            .appending(path: "local-tasks.json", directoryHint: .notDirectory)
    }
}
