import Foundation

public enum TaskSource: Equatable, Sendable {
    case reminders
    case notion
    case local

    public var title: String {
        switch self {
        case .reminders: "提醒事项 · 示例"
        case .notion: "Notion · 示例"
        case .local: "本机"
        }
    }

}

public struct BoardTask: Identifiable, Equatable, Sendable {
    public let id: UUID
    public fileprivate(set) var title: String {
        didSet { displayTitle = WebLinkText.displayingLinks(in: title) }
    }
    public fileprivate(set) var notes: String {
        didSet { displayNotes = WebLinkText.displayingLinks(in: notes) }
    }
    public private(set) var displayTitle: AttributedString
    public private(set) var displayNotes: AttributedString
    public let dueAt: Date?
    public let source: TaskSource
    public let importedID: String?
    public let originalURL: URL?
    public let attachmentURL: URL?
    public let isDemo: Bool
    public fileprivate(set) var isCompleted: Bool

    public var sourceTitle: String {
        guard importedID != nil else { return source.title }
        return source == .reminders ? "提醒事项" : "Notion"
    }

    public var canDeleteLocally: Bool { source == .local && importedID == nil }

    fileprivate init(
        title: String, notes: String = "", dueAt: Date?, source: TaskSource,
        isDemo: Bool = true, id: UUID = UUID(), isCompleted: Bool = false
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.displayTitle = WebLinkText.displayingLinks(in: title)
        self.displayNotes = WebLinkText.displayingLinks(in: notes)
        self.dueAt = dueAt
        self.source = source
        self.importedID = nil
        self.originalURL = nil
        self.attachmentURL = nil
        self.isDemo = isDemo
        self.isCompleted = isCompleted
    }

    public init(importing task: ImportedTodo, source: TaskSource, id: UUID = UUID()) {
        self.id = id
        self.title = task.title
        self.notes = task.notes
        self.displayTitle = task.linkedTitle.map { WebLinkText.keepingWebLinks(in: $0, trimsDetectedURLs: false) }
            ?? WebLinkText.displayingLinks(in: task.title)
        self.displayNotes = task.linkedNotes.map { WebLinkText.keepingWebLinks(in: $0, trimsDetectedURLs: false) }
            ?? WebLinkText.displayingLinks(in: task.notes)
        self.dueAt = task.dueAt
        self.source = source
        self.importedID = task.id
        self.originalURL = task.originalURL
        self.attachmentURL = task.attachmentURL.flatMap { WebLinkText.isWebURL($0) ? $0 : nil }
        self.isDemo = false
        self.isCompleted = task.isCompleted
    }
}

public enum TaskGroup: CaseIterable, Hashable, Sendable {
    case today
    case upcoming
    case unscheduled

    public init(dueAt: Date?, relativeTo now: Date, calendar: Calendar = .autoupdatingCurrent) {
        guard let dueAt else {
            self = .unscheduled
            return
        }
        self = calendar.compare(dueAt, to: now, toGranularity: .day) == .orderedDescending ? .upcoming : .today
    }

    public var title: String {
        switch self {
        case .today: "今天"
        case .upcoming: "接下来"
        case .unscheduled: "未排期"
        }
    }
}

public struct CompactTaskList: Equatable, Sendable {
    public let group: TaskGroup
    public let ordered: [BoardTask]
    public let visible: [BoardTask]
    public let next: BoardTask?
    public let remaining: Int
    public let completed: Int
    public let total: Int

    public init(today: [BoardTask], upcoming: [BoardTask], unscheduled: [BoardTask], capacity: Int) {
        group = today.isEmpty && !unscheduled.isEmpty ? .unscheduled : .today
        let tasks = group == .today ? today : unscheduled
        let pending = tasks.filter { !$0.isCompleted }
        let finished = tasks.filter(\.isCompleted)
        ordered = pending + finished
        visible = Array(ordered.prefix(max(0, capacity)))
        next = ordered.dropFirst(visible.count).first ?? upcoming.first ?? (group == .today ? unscheduled.first : nil)
        remaining = ordered.count - visible.count
        completed = finished.count
        total = ordered.count
    }
}

public struct Board: Sendable {
    public struct LocalSnapshot: Codable, Equatable, Sendable {
        private static let currentVersion = 1
        fileprivate let tasks: [LocalTask]

        private enum CodingKeys: String, CodingKey {
            case version, tasks
        }

        fileprivate init(tasks: [BoardTask]) {
            self.tasks = tasks.filter { $0.canDeleteLocally && !$0.isDemo }.map(LocalTask.init)
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let version = try container.decode(Int.self, forKey: .version)
            guard version == Self.currentVersion else {
                throw DecodingError.dataCorruptedError(
                    forKey: .version, in: container, debugDescription: "Unsupported local task snapshot version."
                )
            }
            let tasks = try container.decode([LocalTask].self, forKey: .tasks)
            guard Set(tasks.map(\.id)).count == tasks.count else {
                throw DecodingError.dataCorruptedError(
                    forKey: .tasks, in: container, debugDescription: "Duplicate local task identifiers."
                )
            }
            self.tasks = tasks
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(Self.currentVersion, forKey: .version)
            try container.encode(tasks, forKey: .tasks)
        }

        fileprivate struct LocalTask: Codable, Equatable, Sendable {
            let id: UUID
            let title: String
            let notes: String
            let dueAt: Date?
            let isCompleted: Bool

            init(_ task: BoardTask) {
                id = task.id
                title = task.title
                notes = task.notes
                dueAt = task.dueAt
                isCompleted = task.isCompleted
            }

            var boardTask: BoardTask {
                BoardTask(title: title, notes: notes, dueAt: dueAt, source: .local,
                          isDemo: false, id: id, isCompleted: isCompleted)
            }
        }
    }

    public private(set) var tasks: [BoardTask]
    private var lastDeletion: (task: BoardTask, index: Int)? = nil

    public var canUndoDeletion: Bool { lastDeletion != nil }
    public var localSnapshot: LocalSnapshot { LocalSnapshot(tasks: tasks) }

    public static func demo(
        now: Date = .now, calendar: Calendar = .autoupdatingCurrent, localSnapshot: LocalSnapshot? = nil
    ) -> Self {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        func time(_ hour: Int, _ minute: Int, on date: Date) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
        }

        return Self(
            tasks: (localSnapshot?.tasks.map(\.boardTask) ?? []) + [
                BoardTask(title: "整理本周项目进展", dueAt: time(16, 30, on: yesterday), source: .reminders),
                BoardTask(
                    title: "复核侧屏窗口方案",
                    notes: "检查紧凑与半屏的切换。\n\n用键盘打开简报，再回到原来的任务位置。",
                    dueAt: time(10, 30, on: now),
                    source: .reminders
                ),
                BoardTask(
                    title: "补齐发布验收条目",
                    notes: "为文字放大和减少透明度各准备一个验收场景。",
                    dueAt: time(14, 0, on: now),
                    source: .notion
                ),
                BoardTask(title: "整理设计评审纪要", dueAt: time(16, 30, on: now), source: .reminders),
                BoardTask(title: "更新下次讨论提纲", dueAt: time(17, 30, on: now), source: .reminders),
                BoardTask(title: "准备下一轮演示", dueAt: time(9, 30, on: tomorrow), source: .reminders),
                BoardTask(title: "梳理可改进的键盘操作", dueAt: nil, source: .local),
            ]
        )
    }

    public func tasks(
        in group: TaskGroup,
        now: Date,
        calendar: Calendar = .autoupdatingCurrent,
        including imported: [BoardTask] = [],
        showDemo: Bool = true
    ) -> [BoardTask] {
        (visibleTasks(showDemo: showDemo) + imported).filter {
            TaskGroup(dueAt: $0.dueAt, relativeTo: now, calendar: calendar) == group
        }
    }

    public func visibleTasks(showDemo: Bool) -> [BoardTask] {
        showDemo ? tasks : tasks.filter { !$0.isDemo }
    }

    @discardableResult
    public mutating func add(title: String, notes: String, now: Date) -> UUID? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 120, notes.count <= 1_200 else { return nil }

        let task = BoardTask(title: title, notes: notes, dueAt: now, source: .local, isDemo: false)
        tasks.insert(task, at: 0)
        lastDeletion?.index += 1
        return task.id
    }

    public mutating func deleteLocalTask(_ id: UUID) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id && $0.canDeleteLocally }) else { return false }
        lastDeletion = (tasks.remove(at: index), index)
        return true
    }

    public mutating func undoDeletion() -> UUID? {
        guard let deletion = lastDeletion else { return nil }
        tasks.insert(deletion.task, at: deletion.index)
        lastDeletion = nil
        return deletion.task.id
    }

    @discardableResult
    public mutating func setCompleted(_ completed: Bool, for id: UUID) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return false }
        tasks[index].isCompleted = completed
        return true
    }

    @discardableResult
    public mutating func edit(_ update: TodoUpdate, for id: UUID) -> Bool {
        guard update.isValid, let index = tasks.firstIndex(where: { $0.id == id }) else { return false }
        if let title = update.title { tasks[index].title = title }
        if let notes = update.notes { tasks[index].notes = notes }
        if let completed = update.isCompleted { tasks[index].isCompleted = completed }
        return true
    }
}
