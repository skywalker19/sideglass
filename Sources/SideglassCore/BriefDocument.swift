import Foundation

public struct BriefDocument: Equatable, Sendable {
    public struct Section: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String?
        public let markdown: String
        public let body: BriefBody

        init(id: String, title: String?, markdown: String) {
            self.id = id
            self.title = title
            self.markdown = markdown
            self.body = BriefBody(markdown: markdown)
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.title == rhs.title && lhs.markdown == rhs.markdown
        }
    }

    public let title: String?
    public let sections: [Section]

    public struct ReadingPosition: Equatable, Sendable {
        public let index: Int
        public let count: Int
        public let previousID: String?
        public let nextID: String?
    }

    public func readingPosition(for id: String) -> ReadingPosition? {
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return nil }
        return ReadingPosition(
            index: index, count: sections.count,
            previousID: index > 0 ? sections[index - 1].id : nil,
            nextID: index + 1 < sections.count ? sections[index + 1].id : nil
        )
    }

    public init(markdown: String) {
        let text = (markdown.first == "\u{FEFF}" ? String(markdown.dropFirst()) : markdown)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var headings = Self.headings(in: lines)

        let firstContentLine = lines.firstIndex { !$0.allSatisfy(\.isWhitespace) } ?? lines.endIndex
        var sectionStart = firstContentLine
        if let first = headings.first, first.line == firstContentLine, first.level == 1,
           !first.title.isEmpty, !headings.dropFirst().contains(where: { $0.level == 1 }) {
            title = first.title
            sectionStart = first.line + 1
            headings.removeFirst()
        } else {
            title = nil
        }

        let topLevel = headings.map(\.level).min()
        let sectionHeadings = headings.filter { $0.level == topLevel }
        let introductionEnd = sectionHeadings.first?.line ?? lines.endIndex
        let introduction = Self.body(lines[sectionStart..<introductionEnd])
        var result: [Section] = []
        if !introduction.isEmpty {
            result.append(Section(id: "intro", title: nil, markdown: introduction))
        }

        var occurrences: [String: Int] = [:]
        for (index, heading) in sectionHeadings.enumerated() {
            let nextLine = index + 1 < sectionHeadings.count ? sectionHeadings[index + 1].line : lines.endIndex
            occurrences[heading.title, default: 0] += 1
            let occurrence = occurrences[heading.title, default: 0]
            result.append(Section(
                id: "heading:\(occurrence):\(heading.title)",
                title: heading.title.isEmpty ? nil : heading.title,
                markdown: Self.body(lines[(heading.line + 1)..<nextLine])
            ))
        }
        sections = result
    }

    private struct Heading {
        let line: Int
        let level: Int
        let title: String
    }

    private struct Fence {
        let marker: Character
        let length: Int
    }

    private static func headings(in lines: [Substring]) -> [Heading] {
        var result: [Heading] = []
        var openFence: Fence?
        for (index, line) in lines.enumerated() {
            let indent = line.prefix { $0 == " " }.count
            guard indent < 4 else { continue }
            let block = line.dropFirst(indent)

            if let marker = block.first, marker == "`" || marker == "~" {
                let length = block.prefix { $0 == marker }.count
                if length >= 3 {
                    let remainder = block.dropFirst(length)
                    if let fence = openFence {
                        if marker == fence.marker, length >= fence.length, remainder.allSatisfy(\.isWhitespace) {
                            openFence = nil
                        }
                    } else if marker != "`" || !remainder.contains("`") {
                        openFence = Fence(marker: marker, length: length)
                    }
                }
            }
            guard openFence == nil else { continue }

            let level = block.prefix { $0 == "#" }.count
            guard (1...6).contains(level) else { continue }
            let remainder = block.dropFirst(level)
            guard remainder.isEmpty || remainder.first == " " || remainder.first == "\t" else { continue }
            let title = remainder.trimmingCharacters(in: .whitespaces)
            let closingCount = title.reversed().prefix { $0 == "#" }.count
            let withoutClosing = title.dropLast(closingCount)
            let hasClosing = closingCount > 0 && (withoutClosing.isEmpty || withoutClosing.last?.isWhitespace == true)
            result.append(Heading(
                line: index,
                level: level,
                title: hasClosing ? withoutClosing.trimmingCharacters(in: .whitespaces) : title
            ))
        }
        return result
    }

    private static func body(_ lines: ArraySlice<Substring>) -> String {
        guard let start = lines.firstIndex(where: { !$0.allSatisfy(\.isWhitespace) }),
              let end = lines.lastIndex(where: { !$0.allSatisfy(\.isWhitespace) }) else { return "" }
        return lines[start...end].joined(separator: "\n")
    }
}
