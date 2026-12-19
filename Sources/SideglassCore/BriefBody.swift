import Foundation

public struct BriefBody: Sendable {
    public enum Style: Equatable, Sendable {
        case paragraph
        case heading(Int)
        case code
        case rule
    }

    public struct Passage: Sendable {
        public let style: Style
        public let text: AttributedString
        public let quoteDepth: Int
        public let listDepth: Int
        public let marker: String?
    }

    public struct Row: Sendable {
        public let isHeader: Bool
        public fileprivate(set) var cells: [AttributedString]
    }

    public enum Block: Sendable {
        case passage(Passage)
        case table([Row])
    }

    public let blocks: [Block]

    public init(markdown: String) {
        guard let parsed = try? AttributedString(markdown: markdown) else {
            blocks = [.passage(Passage(style: .paragraph, text: AttributedString(markdown), quoteDepth: 0, listDepth: 0, marker: nil))]
            return
        }

        var result: [Block] = []
        var currentTable: Int?
        var currentRow: Int?
        var rows: [Row] = []
        var seenListItems = Set<Int>()

        for (intent, range) in parsed.runs[\.presentationIntent] {
            let components = intent?.components ?? []
            var text = WebLinkText.keepingWebLinks(in: AttributedString(parsed[range]))
            text.presentationIntent = nil

            if let table = components.last, case .table(let columns) = table.kind,
               components.count >= 3, case .tableCell(let column) = components[0].kind,
               columns.indices.contains(column) {
                if currentTable != table.identity {
                    if !rows.isEmpty { result.append(.table(rows)) }
                    rows = []
                    currentTable = table.identity
                    currentRow = nil
                }
                let row = components[1]
                if currentRow != row.identity {
                    rows.append(Row(isHeader: row.kind == .tableHeaderRow,
                                    cells: Array(repeating: AttributedString(), count: columns.count)))
                    currentRow = row.identity
                }
                rows[rows.count - 1].cells[column].append(text)
                continue
            }
            if !rows.isEmpty {
                result.append(.table(rows))
                rows = []
                currentTable = nil
            }

            let style: Style
            switch components.first?.kind {
            case .header(let level): style = .heading(level)
            case .codeBlock: style = .code
            case .thematicBreak: style = .rule
            default: style = .paragraph
            }
            var quoteDepth = 0
            var listDepth = 0
            var marker: String?
            var foundListItem = false
            for (index, component) in components.enumerated() {
                switch component.kind {
                case .blockQuote:
                    quoteDepth += 1
                case .listItem(let ordinal):
                    listDepth += 1
                    if !foundListItem, seenListItems.insert(component.identity).inserted {
                        marker = components.dropFirst(index + 1).first?.kind == .orderedList ? "\(ordinal)." : "•"
                    }
                    foundListItem = true
                default: break
                }
            }
            if marker == "•" {
                let prefix = String(text.characters.prefix(4))
                if ["[ ] ", "[x] ", "[X] "].contains(prefix) {
                    marker = prefix == "[ ] " ? "☐" : "☑"
                    text = AttributedString(text[text.index(text.startIndex, offsetByCharacters: 4)...])
                }
            }
            result.append(.passage(Passage(
                style: style, text: text, quoteDepth: quoteDepth, listDepth: listDepth, marker: marker
            )))
        }
        if !rows.isEmpty { result.append(.table(rows)) }
        blocks = result
    }
}
