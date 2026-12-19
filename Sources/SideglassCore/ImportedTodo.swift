import Foundation

public struct TodoUpdate: Equatable, Sendable {
    public let title: String?
    public let notes: String?
    public let isCompleted: Bool?

    public init(title: String? = nil, notes: String? = nil, isCompleted: Bool? = nil) {
        self.title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isCompleted = isCompleted
    }

    public var isEmpty: Bool { title == nil && notes == nil && isCompleted == nil }

    public var isValid: Bool {
        (title.map { !$0.isEmpty && $0.count <= 120 } ?? true) &&
            (notes.map { $0.count <= 1_200 } ?? true)
    }
}

public struct ImportedTodo: Sendable, Equatable {
    public let id: String
    public let title: String
    public let notes: String
    public let dueAt: Date?
    public let isCompleted: Bool
    public let originalURL: URL?
    public let attachmentURL: URL?
    public let linkedTitle: AttributedString?
    public let linkedNotes: AttributedString?

    public init(
        id: String,
        title: String,
        notes: String = "",
        dueAt: Date? = nil,
        isCompleted: Bool = false,
        originalURL: URL? = nil,
        attachmentURL: URL? = nil,
        linkedTitle: AttributedString? = nil,
        linkedNotes: AttributedString? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.dueAt = dueAt
        self.isCompleted = isCompleted
        self.originalURL = originalURL
        self.attachmentURL = attachmentURL
        self.linkedTitle = linkedTitle
        self.linkedNotes = linkedNotes
    }
}
