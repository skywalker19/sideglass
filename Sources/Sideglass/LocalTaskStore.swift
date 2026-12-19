import Combine
import Darwin
import Foundation
import SideglassCore

@MainActor
final class LocalTaskStore: ObservableObject {
    @Published private(set) var board: Board
    @Published var hasLoadError = false

    private let file: URL
    private var savedSnapshot: Board.LocalSnapshot?

    convenience init() {
        let identifier = Bundle.main.bundleIdentifier ?? "org.sideglass.settingspreview"
        self.init(file: URL.applicationSupportDirectory
            .appending(path: identifier, directoryHint: .isDirectory)
            .appending(path: "local-tasks.json", directoryHint: .notDirectory))
    }

    init(file: URL) {
        self.file = file
        do {
            let snapshot = try Self.readSnapshot(from: file)
            savedSnapshot = snapshot
            board = Board.demo(localSnapshot: snapshot)
        } catch {
            board = Board.demo()
            hasLoadError = true
        }
    }

    func save(_ updatedBoard: Board) throws {
        let snapshot = updatedBoard.localSnapshot
        guard snapshot != board.localSnapshot else {
            board = updatedBoard
            return
        }

        let result = try withWriteLock {
            let current: Board.LocalSnapshot?
            do {
                current = try Self.readSnapshot(from: file)
            } catch {
                throw StoreError.unreadable
            }
            guard current == savedSnapshot else { return WriteResult.conflict(current) }

            do {
                try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
            } catch {
                throw StoreError.unwritable
            }
            return .saved
        }

        switch result {
        case .saved:
            savedSnapshot = snapshot
            board = updatedBoard
        case .conflict(let current):
            savedSnapshot = current
            board = Board.demo(localSnapshot: current)
            throw StoreError.conflict
        }
    }

    private static func readSnapshot(from file: URL) throws -> Board.LocalSnapshot? {
        do {
            let data = try Data(contentsOf: file)
            return try JSONDecoder().decode(Board.LocalSnapshot.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private func withWriteLock<Result>(_ write: () throws -> Result) throws -> Result {
        let folder = file.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            throw StoreError.unwritable
        }

        // Atomic replacement changes the data file's inode. Lock a separate, stable file.
        let lock = folder.appending(path: "local-tasks.lock", directoryHint: .notDirectory)
        let descriptor = lock.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return Darwin.open(path, O_WRONLY | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        }
        guard descriptor >= 0 else { throw StoreError.unwritable }
        defer { _ = Darwin.close(descriptor) }

        while flock(descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else { throw StoreError.unwritable }
        }
        return try write()
    }

    private enum WriteResult {
        case saved
        case conflict(Board.LocalSnapshot?)
    }

    private enum StoreError: LocalizedError {
        case unreadable, unwritable, conflict

        var errorDescription: String? {
            switch self {
            case .unreadable: "无法读取本机待办文件。请检查文件权限与格式。"
            case .unwritable: "无法保存本机待办。请检查磁盘空间与文件夹权限。"
            case .conflict: "本机待办已在另一个晨页实例更新。已重新读取列表，请重试。"
            }
        }
    }
}
