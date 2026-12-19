import Foundation

public enum TaskSearch {
    public static func matching(_ tasks: [BoardTask], query: String, locale: Locale = .current) -> [BoardTask] {
        func folded(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
        }

        let phrase = folded(query).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let terms = phrase.split(separator: " ")
        guard !terms.isEmpty else { return tasks }

        return tasks.enumerated().compactMap { index, task -> (task: BoardTask, index: Int, rank: Int)? in
            let title = folded(String(task.displayTitle.characters))
            let rawTitle = folded(task.title)
            let notes = folded(task.notes)
            let source = folded(task.sourceTitle)
            guard terms.allSatisfy({ rawTitle.contains($0) || title.contains($0) || notes.contains($0) || source.contains($0) })
            else { return nil }

            let rank: Int
            if title == phrase { rank = 0 }
            else if title.hasPrefix(phrase) { rank = 1 }
            else if terms.allSatisfy({ title.contains($0) }) { rank = 2 }
            else { rank = 3 }
            return (task, index, rank)
        }
        .sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            if $0.task.isCompleted != $1.task.isCompleted { return !$0.task.isCompleted }
            return $0.index < $1.index
        }
        .map(\.task)
    }
}
