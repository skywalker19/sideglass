import Foundation

public enum WebLinkText {
    public static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        return keepingWebLinks(in: parsed)
    }

    public static func displayingLinks(in text: String) -> AttributedString {
        guard text.range(of: "http", options: .caseInsensitive) != nil else { return AttributedString(text) }
        let formatted = inline(text)
        return formatted.runs.contains { $0.link != nil } ? formatted : AttributedString(text)
    }

    public static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return true
    }

    static func keepingWebLinks(in parsed: AttributedString, trimsDetectedURLs: Bool = true) -> AttributedString {
        var result = parsed
        result.imageURL = nil
        for (link, range) in parsed.runs[\.link] {
            guard let link else { continue }
            guard isWebURL(link) else {
                result[range].link = nil
                continue
            }

            // Markdown's bare URL detection can attach following Chinese prose to a path.
            let label = String(parsed[range].characters)
            guard trimsDetectedURLs, let end = label.firstIndex(where: { "，。；、！？）》」】".contains($0) }),
                  URL(string: label) == link,
                  let url = URL(string: String(label[..<end])), isWebURL(url) else { continue }
            let endIndex = result.index(range.lowerBound, offsetByCharacters: label[..<end].count)
            result[range].link = nil
            result[range.lowerBound..<endIndex].link = url
        }
        return result
    }
}
