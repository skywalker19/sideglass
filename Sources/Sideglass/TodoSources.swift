import Combine
import Foundation
import SideglassCore

enum TodoDestination: String, CaseIterable, Identifiable {
    case local, reminders, notion

    var id: Self { self }

    var label: String {
        switch self {
        case .local: "本机"
        case .reminders: "Apple 提醒事项"
        case .notion: "Notion"
        }
    }
}

@MainActor
final class TodoSources: ObservableObject {
    @Published private(set) var reminderListID: String?
    @Published private(set) var reminderLists: [ReminderList] = []
    @Published private(set) var reminderAccess: ReminderAccess
    @Published private(set) var reminderStatus = "未选择清单"
    @Published private(set) var reminderUpdatedAt: Date?

    @Published private(set) var notionConfiguration: NotionTodoConfiguration?
    @Published private(set) var notionStatus = "未接入"
    @Published private(set) var notionUpdatedAt: Date?
    @Published private(set) var notionCheckboxes: [NotionField] = []
    @Published private(set) var notionFields: NotionTaskFields?
    @Published private(set) var updatingNotion: UUID?
    @Published private(set) var creatingNotion = false
    @Published private var notionUndo: NotionCompletion?

    @Published private var reminderTasks: [BoardTask] = []
    @Published private var notionTasks: [BoardTask] = []
    @Published private(set) var requestingPermission = false
    @Published private(set) var showCompleted: Bool
    @Published private(set) var defaultTodoDestination: TodoDestination

    private let defaults: UserDefaults
    private let reminders = RemindersTodoClient()
    private let notion: NotionTodoClient
    private let readNotionCredential: () throws -> String?
    private let reminderKey = "sideglass.sources.reminderList"
    private let notionKey = "sideglass.sources.notion"
    private let completedKey = "sideglass.sources.showCompleted"
    private let destinationKey = "sideglass.sources.defaultTodoDestination"
    private var reminderObserver: AnyCancellable?
    private var reminderRequest: Task<Void, Never>?
    private var notionRequest: Task<Void, Never>?
    private var reminderRevision = 0
    private var notionRevision = 0
    private var notionNextRefresh = Date.distantPast
    private var notionBlockedUntil = Date.distantPast
    private var reminderChanged = false

    private struct NotionCompletion {
        let taskID: UUID
        let pageID: String
        let dataSourceID: String
        let checkboxID: String

        func matches(_ fields: NotionTaskFields) -> Bool {
            dataSourceID == fields.dataSourceID && checkboxID == fields.completion.id
        }
    }

    init(
        defaults: UserDefaults = .standard, notion: NotionTodoClient = NotionTodoClient(),
        readNotionCredential: @escaping () throws -> String? = NotionCredentialStore.read
    ) {
        self.defaults = defaults
        self.notion = notion
        self.readNotionCredential = readNotionCredential
        reminderAccess = reminders.access
        reminderListID = defaults.string(forKey: reminderKey)
        showCompleted = defaults.bool(forKey: completedKey)
        defaultTodoDestination = defaults.string(forKey: destinationKey).flatMap(TodoDestination.init(rawValue:)) ?? .local
        if reminderAccess == .granted { reminderLists = reminders.lists() }
        if let stored = defaults.data(forKey: notionKey),
           var configuration = try? JSONDecoder().decode(NotionTodoConfiguration.self, from: stored) {
            configuration.dataSourceID = NotionTodoClient.compactID(configuration.dataSourceID) ?? configuration.dataSourceID
            notionConfiguration = configuration
        }
        reminderObserver = reminders.changes.sink { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshReminders()
            }
        }
    }

    var configured: Bool { reminderListID != nil || notionConfiguration != nil }

    var imported: [BoardTask] {
        (reminderTasks.filter { showCompleted || !$0.isCompleted } + notionTasks).sorted { lhs, rhs in
            if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
            let lhsDue = lhs.dueAt ?? .distantFuture
            let rhsDue = rhs.dueAt ?? .distantFuture
            if lhsDue != rhsDue { return lhsDue < rhsDue }
            let order = lhs.title.localizedStandardCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    func tick(now: Date = .now) {
        refreshReminders()
        refreshNotion(now: now)
    }

    @discardableResult
    func refreshNow() -> Task<Void, Never>? {
        refreshReminders()
        refreshNotion(force: true)
        return notionRequest
    }

    func setShowCompleted(_ value: Bool) {
        showCompleted = value
        defaults.set(value, forKey: completedKey)
    }

    func setDefaultTodoDestination(_ destination: TodoDestination) {
        guard canCreate(in: destination) else { return }
        defaultTodoDestination = destination
        defaults.set(destination.rawValue, forKey: destinationKey)
    }

    func canCreate(in destination: TodoDestination) -> Bool {
        creationUnavailableReason(for: destination) == nil
    }

    func creationUnavailableReason(for destination: TodoDestination) -> String? {
        switch destination {
        case .local:
            return nil
        case .reminders:
            guard reminderAccess == .granted else { return "请先在设置的「提醒事项」中授权。" }
            guard let reminderListID else { return "请先在设置的「提醒事项」中选择清单。" }
            guard let list = reminderLists.first(where: { $0.id == reminderListID }) else {
                return "所选提醒事项清单已不可用，请重新选择。"
            }
            return list.allowsContentModifications ? nil : "所选清单为只读，请在设置中选择可编辑的清单。"
        case .notion:
            guard notionConfiguration != nil else { return "请先在设置的「Notion」中连接任务库。" }
            return notionFields == nil ? "请先在设置的「Notion」中完成任务库同步。" : nil
        }
    }

    func create(in destination: TodoDestination, title: String, notes: String) async throws -> BoardTask {
        let draft = TodoUpdate(title: title, notes: notes)
        guard let title = draft.title, draft.isValid else {
            throw TodoCreationError.unavailable("标题必填且最多 120 字，描述最多 1200 字。")
        }
        if let reason = creationUnavailableReason(for: destination) {
            throw TodoCreationError.unavailable(reason)
        }
        let notes = draft.notes ?? ""
        switch destination {
        case .reminders:
            guard let list = reminderListID else { throw RemindersTodoError.listUnavailable }
            reminderRevision &+= 1
            reminderRequest?.cancel()
            reminderRequest = nil
            reminderChanged = false
            defer { refreshReminders() }
            let created = try reminders.create(title: title, notes: notes, in: list)
            let task = BoardTask(importing: created, source: .reminders)
            reminderTasks.removeAll { $0.importedID == created.id }
            reminderTasks.append(task)
            return task
        case .notion:
            return try await createNotion(title: title, notes: notes)
        case .local:
            throw TodoCreationError.unavailable("本机待办由晨页在本机保存。")
        }
    }

    func inspectReminderLists() {
        reminderAccess = reminders.access
        if reminderAccess == .granted {
            reminderLists = reminders.lists()
            if let selected = reminderListID, !reminderLists.contains(where: { $0.id == selected }) {
                resetReminders()
                reminderStatus = "清单已不可用，请重新选择"
            }
        } else {
            reminderLists = []
            if reminderListID != nil {
                resetReminders()
                reminderStatus = reminderPermissionStatus
            }
        }
    }

    func authorizeReminders() async {
        guard !requestingPermission, reminderAccess == .notDetermined else { return }
        requestingPermission = true
        defer { requestingPermission = false }

        do {
            reminderAccess = try await reminders.requestAccess()
            inspectReminderLists()
            if reminderAccess == .granted {
                reminderStatus = reminderListID == nil ? "已授权，请选择要显示的清单" : "已授权"
                refreshReminders()
            } else {
                reminderStatus = reminderPermissionStatus
            }
        } catch {
            inspectReminderLists()
            reminderStatus = (error as? RemindersTodoError)?.errorDescription ?? "暂时无法请求提醒事项授权"
        }
    }

    func selectReminderList(_ id: String?) {
        if id != nil { inspectReminderLists() }
        if let id, !reminderLists.contains(where: { $0.id == id }) {
            reminderStatus = "清单已不可用，请重新选择"
            return
        }
        resetReminders()
        reminderListID = id
        if let id {
            defaults.set(id, forKey: reminderKey)
            refreshReminders()
        } else {
            defaults.removeObject(forKey: reminderKey)
            reminderStatus = "未选择清单"
        }
    }

    @discardableResult
    func configureNotion(_ configuration: NotionTodoConfiguration, credential: String) -> Bool {
        guard updatingNotion == nil, !creatingNotion else { return false }
        guard let dataSourceID = NotionTodoClient.compactID(configuration.dataSourceID) else {
            notionStatus = "请输入有效的 Notion 数据源或数据库 ID"
            return false
        }
        var trimmed = configuration
        trimmed.dataSourceID = dataSourceID
        trimmed.dueProperty = configuration.dueProperty.trimmingCharacters(in: .whitespacesAndNewlines)
        trimmed.notesProperty = configuration.notesProperty.trimmingCharacters(in: .whitespacesAndNewlines)
        trimmed.completionProperty = configuration.completionProperty.trimmingCharacters(in: .whitespacesAndNewlines)

        guard [trimmed.dueProperty, trimmed.notesProperty, trimmed.completionProperty]
            .allSatisfy({ $0.count <= 200 }) else {
            notionStatus = "字段名最多 200 字"
            return false
        }

        let token = credential.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.utf8.count <= 4_096, token.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else {
            notionStatus = "Notion 凭据的格式不正确"
            return false
        }

        do {
            if !token.isEmpty {
                try NotionCredentialStore.save(token)
            } else if try readNotionCredential() == nil {
                notionStatus = "请先填写 Notion 集成凭据"
                return false
            }
            let stored = try JSONEncoder().encode(trimmed)
            if notionConfiguration != trimmed || !token.isEmpty { resetNotion() }
            defaults.set(stored, forKey: notionKey)
            notionConfiguration = trimmed
            refreshNotion(force: true)
            return true
        } catch {
            notionStatus = "暂时无法保存连接，请检查系统钥匙串"
            return false
        }
    }

    func disconnectNotion() {
        guard updatingNotion == nil, !creatingNotion else { return }
        resetNotion()
        notionConfiguration = nil
        defaults.removeObject(forKey: notionKey)
        do {
            try NotionCredentialStore.remove()
            notionStatus = "已断开"
        } catch {
            notionStatus = "已停用，未能删除钥匙串中的凭据，可再次点断开"
        }
    }

    func canEdit(_ task: BoardTask) -> Bool {
        guard task.importedID != nil else { return true }
        switch task.source {
        case .notion: return notionFields != nil && updatingNotion == nil && !creatingNotion
        case .reminders: return reminderAccess == .granted && reminderListID != nil
        case .local: return false
        }
    }

    func canEditNotes(_ task: BoardTask) -> Bool {
        task.importedID == nil || task.source != .notion || notionFields?.notes != nil
    }

    func update(_ task: BoardTask, changes: TodoUpdate) async throws {
        guard let importedID = task.importedID, changes.isValid, !changes.isEmpty else { return }
        switch task.source {
        case .notion:
            guard notionTasks.contains(where: { $0.id == task.id && $0.importedID == importedID }) else {
                throw NotionTodoError.writeRejected
            }
            try await updateNotion(taskID: task.id, pageID: importedID, changes: changes)
        case .reminders:
            guard let list = reminderListID, reminderTasks.contains(where: { $0.id == task.id }) else {
                throw RemindersTodoError.itemUnavailable
            }
            reminderRevision &+= 1
            reminderRequest?.cancel()
            reminderRequest = nil
            reminderChanged = false
            defer { refreshReminders() }
            let updated = try reminders.update(id: importedID, in: list, changes: changes)
            if let index = reminderTasks.firstIndex(where: { $0.id == task.id }) {
                reminderTasks[index] = BoardTask(importing: updated, source: .reminders, id: task.id)
            }
        case .local:
            return
        }
    }

    func canUndoCompletion(of task: BoardTask) -> Bool {
        switch task.source {
        case .notion:
            guard let notionUndo, let fields = notionFields else { return false }
            return notionUndo.taskID == task.id && notionUndo.pageID == task.importedID && notionUndo.matches(fields)
        case .reminders:
            return canEdit(task) && reminderTasks.contains { $0.id == task.id }
        case .local:
            return false
        }
    }

    func undoCompletion(of task: BoardTask) async throws {
        if task.source == .notion {
            guard canUndoCompletion(of: task), let pageID = task.importedID else {
                throw NotionTodoError.writeRejected
            }
            try await updateNotion(taskID: task.id, pageID: pageID, changes: TodoUpdate(isCompleted: false))
        } else {
            try await update(task, changes: TodoUpdate(isCompleted: task.isCompleted))
        }
    }

    private func createNotion(title: String, notes: String) async throws -> BoardTask {
        guard let fields = notionFields, updatingNotion == nil, !creatingNotion else {
            throw TodoCreationError.unavailable("Notion 正在保存其他待办，请稍后再添加。")
        }
        guard Date() >= notionBlockedUntil else {
            throw TodoCreationError.unavailable("Notion 暂时限制了请求，请稍后再添加。")
        }
        guard let token = try readNotionCredential() else { throw NotionTodoError.invalidCredential }

        notionRevision &+= 1
        notionRequest?.cancel()
        notionRequest = nil
        creatingNotion = true
        do {
            let created = try await notion.create(fields: fields, title: title, notes: notes, token: token)
            let task = BoardTask(importing: created, source: .notion)
            notionTasks.removeAll { $0.importedID == created.id }
            if !created.isCompleted { notionTasks.append(task) }
            notionNextRefresh = Date().addingTimeInterval(45)
            notionStatus = "已添加到 Notion · \(notionTasks.count) 条未完成"
            creatingNotion = false
            return task
        } catch {
            creatingNotion = false
            let failure = error as? NotionTodoError
            if let retry = failure?.retryAfter {
                notionBlockedUntil = Date().addingTimeInterval(max(1, retry))
            }
            notionStatus = failure?.errorDescription ?? "未能添加到 Notion。"
            if case .creationUnconfirmed = failure { refreshNotion(force: true) }
            throw error
        }
    }

    private func updateNotion(taskID: UUID, pageID: String, changes: TodoUpdate) async throws {
        guard let fields = notionFields, updatingNotion == nil, !creatingNotion,
              Date() >= notionBlockedUntil else { throw NotionTodoError.writeRejected }
        guard let token = try readNotionCredential() else { throw NotionTodoError.invalidCredential }

        // A read started before the write must not republish the old checkbox value.
        notionRevision &+= 1
        notionRequest?.cancel()
        notionRequest = nil
        updatingNotion = taskID
        defer { updatingNotion = nil }
        do {
            let updated = try await notion.update(pageID: pageID, fields: fields, changes: changes, token: token)
            let index = notionTasks.firstIndex { $0.importedID == pageID }
            if updated.isCompleted {
                if let index { notionTasks.remove(at: index) }
                if changes.isCompleted == true {
                    notionUndo = NotionCompletion(
                        taskID: taskID, pageID: pageID,
                        dataSourceID: fields.dataSourceID, checkboxID: fields.completion.id
                    )
                }
            } else {
                if let index {
                    notionTasks[index] = BoardTask(importing: updated, source: .notion, id: notionTasks[index].id)
                } else {
                    notionTasks.append(BoardTask(importing: updated, source: .notion, id: taskID))
                }
                if notionUndo?.pageID == pageID { notionUndo = nil }
            }
            notionNextRefresh = Date().addingTimeInterval(45)
            notionStatus = "已写回 Notion · \(notionTasks.count) 条未完成"
        } catch {
            let failure = error as? NotionTodoError
            if let retry = failure?.retryAfter {
                notionBlockedUntil = Date().addingTimeInterval(max(1, retry))
            }
            notionStatus = failure?.errorDescription ?? "未能确认写回 Notion，请刷新后重试。"
            throw error
        }
    }

    private var reminderPermissionStatus: String {
        switch reminderAccess {
        case .notDetermined: "请在待办来源中授权"
        case .denied, .restricted: "未获得提醒事项访问权限"
        case .granted: "已授权，请选择清单"
        }
    }

    private func refreshReminders() {
        let access = reminders.access
        if reminderAccess != access { reminderAccess = access }
        guard let list = reminderListID else { return }
        guard access == .granted else {
            resetReminders()
            reminderLists = []
            reminderStatus = reminderPermissionStatus
            return
        }
        let lists = reminders.lists()
        if reminderLists != lists { reminderLists = lists }
        guard reminderRequest == nil else {
            reminderChanged = true
            return
        }
        let revision = reminderRevision
        if reminderUpdatedAt == nil { reminderStatus = "正在读取清单…" }
        reminderRequest = Task { [weak self] in
            guard let self, revision == reminderRevision, !Task.isCancelled else { return }
            defer {
                if revision == reminderRevision {
                    reminderRequest = nil
                    if reminderChanged {
                        reminderChanged = false
                        refreshReminders()
                    }
                }
            }

            do {
                let fetched = try await reminders.fetch(listID: list)
                guard !Task.isCancelled, revision == reminderRevision else { return }
                reminderTasks = Self.merge(fetched, previous: reminderTasks, source: .reminders)
                reminderUpdatedAt = .now
                reminderStatus = "已更新 · \(reminderTasks.count) 条"
            } catch {
                guard !Task.isCancelled, revision == reminderRevision else { return }
                let failure = error as? RemindersTodoError
                if failure == .accessRequired || failure == .listUnavailable || reminders.access != .granted {
                    reminderTasks = []
                    reminderUpdatedAt = nil
                    inspectReminderLists()
                }
                reminderStatus = failure?.errorDescription ?? "暂时无法读取提醒事项"
            }
        }
    }

    private func refreshNotion(now: Date = .now, force: Bool = false) {
        guard let configuration = notionConfiguration, notionRequest == nil, updatingNotion == nil, !creatingNotion,
              now >= notionBlockedUntil, force || now >= notionNextRefresh else { return }
        notionNextRefresh = now.addingTimeInterval(45)
        let revision = notionRevision
        if notionUpdatedAt == nil { notionStatus = "正在连接 Notion…" }

        notionRequest = Task { [weak self] in
            guard let self, revision == notionRevision, !Task.isCancelled else { return }
            defer {
                if revision == notionRevision { notionRequest = nil }
            }

            let credential: String
            do {
                guard let stored = try readNotionCredential() else {
                    clearNotionItems()
                    notionStatus = "请在待办来源中填写 Notion 凭据"
                    return
                }
                credential = stored
            } catch {
                clearNotionItems()
                notionStatus = "暂时无法读取钥匙串中的 Notion 凭据"
                return
            }

            do {
                let fetched = try await notion.fetch(configuration: configuration, token: credential)
                guard !Task.isCancelled, revision == notionRevision else { return }
                if let notionUndo, !notionUndo.matches(fetched.fields) { self.notionUndo = nil }
                notionFields = fetched.fields
                notionCheckboxes = fetched.fields.checkboxes
                notionTasks = Self.merge(fetched.tasks, previous: notionTasks, source: .notion)
                notionUpdatedAt = .now
                notionStatus = notionTasks.isEmpty
                    ? "已连接，当前没有未完成待办"
                    : "已读取 \(notionTasks.count) 条未完成待办"
            } catch {
                guard !Task.isCancelled, revision == notionRevision else { return }
                let failure = error as? NotionTodoError
                if case .chooseCheckbox(let options) = failure {
                    notionCheckboxes = options
                }
                if failure?.invalidatesCache == true {
                    clearNotionItems()
                }
                if let retry = failure?.retryAfter {
                    notionBlockedUntil = Date().addingTimeInterval(max(1, retry))
                }
                notionStatus = failure?.errorDescription ?? "暂时无法连接 Notion"
            }
        }
    }

    private func resetReminders() {
        reminderRevision &+= 1
        reminderRequest?.cancel()
        reminderRequest = nil
        reminderChanged = false
        reminderTasks = []
        reminderUpdatedAt = nil
    }

    private func resetNotion() {
        notionRevision &+= 1
        notionRequest?.cancel()
        notionRequest = nil
        clearNotionItems()
        notionCheckboxes = []
        notionNextRefresh = .distantPast
        notionBlockedUntil = .distantPast
    }

    private func clearNotionItems() {
        notionTasks = []
        notionFields = nil
        notionUpdatedAt = nil
        notionUndo = nil
    }

    private static func merge(_ fetched: [ImportedTodo], previous: [BoardTask], source: TaskSource) -> [BoardTask] {
        var existing: [String: UUID] = [:]
        for task in previous {
            if let id = task.importedID { existing[id] = task.id }
        }
        var seen = Set<String>()
        return fetched.compactMap { task in
            guard seen.insert(task.id).inserted else { return nil }
            return BoardTask(importing: task, source: source, id: existing[task.id] ?? UUID())
        }
    }

}

private enum TodoCreationError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): message
        }
    }
}
