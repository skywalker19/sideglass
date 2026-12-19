import Combine
import Darwin
import Foundation
import SideglassCore

struct BriefSectionChange: Equatable {
    let previousLine: String?
    let currentLine: String?
    let isNew: Bool

    init(previous: String?, current: String) {
        isNew = previous == nil
        let previousLines = previous?.split(separator: "\n", omittingEmptySubsequences: false) ?? []
        let currentLines = current.split(separator: "\n", omittingEmptySubsequences: false)
        let prefix = zip(previousLines, currentLines).prefix { pair in pair.0 == pair.1 }.count
        let previousTail = previousLines.dropFirst(prefix)
        let currentTail = currentLines.dropFirst(prefix)
        let suffix = zip(previousTail.reversed(), currentTail.reversed()).prefix { pair in pair.0 == pair.1 }.count
        let removed = previousTail.dropLast(suffix)
        let inserted = currentTail.dropLast(suffix)

        let before = Self.preview(removed.first)
        let after = Self.preview(inserted.first)
        if removed.count <= 1, inserted.count <= 1,
           (removed.isEmpty || before != nil), (inserted.isEmpty || after != nil), before != after {
            previousLine = before
            currentLine = after
        } else {
            previousLine = nil
            currentLine = nil
        }
    }

    private static func preview(_ line: Substring?) -> String? {
        guard let line, line.utf8.count <= 480 else { return nil }
        let text = String(WebLinkText.inline(line.trimmingCharacters(in: .whitespaces)).characters)
        guard !text.isEmpty, text.count <= 120,
              !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return text
    }
}

@MainActor
final class BriefSource: ObservableObject {
    static let latestFilename = "latest.md"

    enum Status: Equatable, Sendable {
        case unconfigured, reading, ready, missing, empty, invalid, updating, unavailable

        var message: String {
            switch self {
            case .unconfigured: "选择简报文件或导出文件夹。"
            case .reading: "正在读取简报…"
            case .ready: "已读取简报"
            case .missing: "简报文件暂未生成，或已被移动。"
            case .empty: "简报文件目前没有内容。"
            case .invalid: "请选择 256 KiB 以内的 UTF-8 Markdown 文件。"
            case .updating: "简报文件正在更新，稍后会自动重读。"
            case .unavailable: "暂时无法读取简报，请检查来源位置和权限。"
            }
        }
    }

    private static let sourceKey = "sideglass.briefFile"
    private let defaults: UserDefaults
    private var file: URL?
    private var readTask: Task<Void, Never>?
    private var sectionBaselines: [String: String]?

    @Published private(set) var status: Status = .unconfigured
    @Published private(set) var document: BriefDocument?
    @Published private(set) var modifiedAt: Date?
    @Published private(set) var sectionChanges: [String: BriefSectionChange] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let path = defaults.string(forKey: Self.sourceKey), path.hasPrefix("/") {
            let savedFile = URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL
            if Self.isMarkdown(savedFile) {
                file = savedFile
                status = .reading
            }
        }
    }

    var configured: Bool { file != nil }
    var filename: String? { file?.lastPathComponent }

    @discardableResult
    func select(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let selected = url.standardizedFileURL
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let candidate = isDirectory ? selected.appending(path: Self.latestFilename, directoryHint: .notDirectory) : selected
        guard Self.isMarkdown(candidate) else { return false }

        readTask?.cancel()
        readTask = nil
        if file != candidate { sectionBaselines = nil }
        file = candidate
        defaults.set(candidate.path, forKey: Self.sourceKey)
        document = nil
        modifiedAt = nil
        sectionChanges = [:]
        status = .reading
        refreshNow()
        return true
    }

    func disconnect() {
        readTask?.cancel()
        readTask = nil
        file = nil
        defaults.removeObject(forKey: Self.sourceKey)
        document = nil
        modifiedAt = nil
        sectionBaselines = nil
        sectionChanges = [:]
        status = .unconfigured
    }

    func markSectionRead(_ id: String) {
        guard sectionChanges[id] != nil, let section = document?.sections.first(where: { $0.id == id }) else { return }
        sectionBaselines?[id] = section.markdown
        sectionChanges.removeValue(forKey: id)
    }

    @discardableResult
    func refreshNow() -> Task<Void, Never>? {
        guard let file else { return nil }
        if let readTask { return readTask }

        let reader = Task.detached(priority: .utility) { Self.read(file) }
        let task = Task { [weak self] in
            let result = await reader.value
            guard let self, !Task.isCancelled else { return }
            readTask = nil
            switch result {
            case .loaded(let loaded, let date):
                if document != loaded {
                    detectSectionChanges(in: loaded)
                    document = loaded
                }
                if modifiedAt != date { modifiedAt = date }
                if status != .ready { status = .ready }
            case .failed(let failure):
                if failure == .updating, document != nil {
                    if status != .updating { status = .updating }
                    return
                }
                if document != nil { document = nil }
                if modifiedAt != nil { modifiedAt = nil }
                if !sectionChanges.isEmpty { sectionChanges = [:] }
                if status != failure { status = failure }
            }
        }
        readTask = task
        return task
    }

    private func detectSectionChanges(in document: BriefDocument) {
        let current = Dictionary(uniqueKeysWithValues: document.sections.map { ($0.id, $0.markdown) })
        guard let baseline = sectionBaselines else {
            sectionBaselines = current
            return
        }

        sectionBaselines = baseline.filter { current[$0.key] != nil }
        var changes: [String: BriefSectionChange] = [:]
        for (id, markdown) in current {
            let previous = baseline[id]
            if previous != markdown {
                changes[id] = BriefSectionChange(previous: previous, current: markdown)
            }
        }
        if sectionChanges != changes { sectionChanges = changes }
    }

    private enum ReadResult: Sendable {
        case loaded(BriefDocument, Date)
        case failed(Status)
    }

    private static func isMarkdown(_ file: URL) -> Bool {
        ["md", "markdown"].contains(file.pathExtension.lowercased())
    }

    private nonisolated static func read(_ file: URL) -> ReadResult {
        let maximumBytes = 256 * 1024
        let descriptor = file.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { return .failed(errno == ENOENT ? .missing : .unavailable) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return .failed(.unavailable)
        }
        guard info.st_size <= maximumBytes else { return .failed(.invalid) }
        var bytes = Data()
        do {
            while bytes.count <= maximumBytes,
                  let chunk = try handle.read(upToCount: maximumBytes + 1 - bytes.count), !chunk.isEmpty {
                bytes.append(chunk)
            }
        } catch {
            return .failed(.unavailable)
        }
        guard bytes.count <= maximumBytes else { return .failed(.invalid) }
        var after = stat()
        guard fstat(descriptor, &after) == 0 else { return .failed(.unavailable) }
        guard bytes.count == info.st_size, info.st_size == after.st_size,
              info.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              info.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { return .failed(.updating) }
        guard !bytes.contains(0), let markdown = String(data: bytes, encoding: .utf8) else { return .failed(.invalid) }

        let document = BriefDocument(markdown: markdown)
        guard !document.sections.isEmpty else { return .failed(.empty) }
        let modifiedAt = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        return .loaded(document, modifiedAt)
    }
}
