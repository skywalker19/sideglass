import Combine
import EventKit
import Foundation
import SideglassCore

struct ReminderList: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let allowsContentModifications: Bool
}

enum ReminderAccess: Equatable, Sendable {
    case notDetermined, granted, denied, restricted
}

enum RemindersTodoError: LocalizedError {
    case accessRequired, accessRequestFailed, listUnavailable, listReadOnly, fetchFailed, itemUnavailable, saveFailed

    var errorDescription: String? {
        switch self {
        case .accessRequired: "没有读取提醒事项的权限。"
        case .accessRequestFailed: "无法请求提醒事项授权，请检查系统设置。"
        case .listUnavailable: "所选提醒事项清单已不可用，请重新选择。"
        case .listReadOnly: "所选提醒事项清单是只读的，请选择可编辑的清单。"
        case .fetchFailed: "暂时无法读取提醒事项，请重试。"
        case .itemUnavailable: "这条提醒事项已不在所选清单中。"
        case .saveFailed: "无法保存提醒事项，请检查清单权限后重试。"
        }
    }
}

@MainActor
final class RemindersTodoClient {
    private let store = EKEventStore()

    var access: ReminderAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .notDetermined: .notDetermined
        case .fullAccess: .granted
        case .denied: .denied
        case .restricted, .writeOnly: .restricted
        @unknown default: .restricted
        }
    }

    var changes: AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)
            .map { _ in () }
            .eraseToAnyPublisher()
    }

    func requestAccess() async throws -> ReminderAccess {
        let current = access
        guard current == .notDetermined else { return current }

        do {
            _ = try await store.requestFullAccessToReminders()
        } catch {
            let updated = access
            if updated != .notDetermined { return updated }
            throw RemindersTodoError.accessRequestFailed
        }
        return access
    }

    func lists() -> [ReminderList] {
        guard access == .granted else { return [] }
        return store.calendars(for: .reminder)
            .map {
                ReminderList(id: $0.calendarIdentifier, title: $0.title,
                             allowsContentModifications: $0.allowsContentModifications)
            }
            .sorted { lhs, rhs in
                let order = lhs.title.localizedStandardCompare(rhs.title)
                return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
            }
    }

    func fetch(listID: String) async throws -> [ImportedTodo] {
        try Task.checkCancellation()
        guard access == .granted else { throw RemindersTodoError.accessRequired }
        guard let list = accessibleList(id: listID) else { throw RemindersTodoError.listUnavailable }

        let predicate = store.predicateForReminders(in: [list])
        let items: [ImportedTodo]? = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { @Sendable reminders in
                // Snapshot EventKit objects on the callback queue before resuming the caller.
                let matching = reminders?.compactMap { reminder -> ImportedTodo? in
                    guard reminder.calendar?.calendarIdentifier == listID else { return nil }
                    return Self.importedTodo(from: reminder)
                }
                continuation.resume(returning: matching)
            }
        }

        try Task.checkCancellation()
        guard access == .granted else { throw RemindersTodoError.accessRequired }
        guard accessibleList(id: listID) != nil else { throw RemindersTodoError.listUnavailable }
        guard let items else { throw RemindersTodoError.fetchFailed }
        return items
    }

    func update(id: String, in listID: String, changes: TodoUpdate) throws -> ImportedTodo {
        guard access == .granted else { throw RemindersTodoError.accessRequired }
        guard let list = accessibleList(id: listID), list.allowsContentModifications else {
            throw RemindersTodoError.saveFailed
        }
        guard let item = store.calendarItem(withIdentifier: id) as? EKReminder,
              item.calendar.calendarIdentifier == listID else { throw RemindersTodoError.itemUnavailable }
        if let title = changes.title { item.title = title }
        if let notes = changes.notes { item.notes = notes }
        if let completed = changes.isCompleted { item.isCompleted = completed }
        return try save(item)
    }

    func create(title: String, notes: String, in listID: String) throws -> ImportedTodo {
        guard access == .granted else { throw RemindersTodoError.accessRequired }
        guard let list = accessibleList(id: listID) else { throw RemindersTodoError.listUnavailable }
        guard list.allowsContentModifications else { throw RemindersTodoError.listReadOnly }

        let item = EKReminder(eventStore: store)
        item.calendar = list
        item.title = title
        item.notes = notes.isEmpty ? nil : notes
        return try save(item)
    }

    private func save(_ item: EKReminder) throws -> ImportedTodo {
        do {
            try store.save(item, commit: true)
            return Self.importedTodo(from: item)
        } catch {
            throw RemindersTodoError.saveFailed
        }
    }

    private func accessibleList(id: String) -> EKCalendar? {
        store.calendars(for: .reminder).first { $0.calendarIdentifier == id }
    }

    private nonisolated static func importedTodo(from reminder: EKReminder) -> ImportedTodo {
        let dueAt = reminder.dueDateComponents.flatMap { components in
            var calendar = components.calendar ?? Calendar(identifier: .gregorian)
            calendar.timeZone = components.timeZone ?? .autoupdatingCurrent
            return calendar.date(from: components)
        }

        return ImportedTodo(
            id: reminder.calendarItemIdentifier,
            title: reminder.title ?? "",
            notes: reminder.notes ?? "",
            dueAt: dueAt,
            isCompleted: reminder.isCompleted,
            attachmentURL: reminder.url
        )
    }
}
