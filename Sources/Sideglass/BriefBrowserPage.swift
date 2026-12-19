import Foundation
import SideglassCore

enum BriefBrowserPage {
    static func isDailyFable(_ section: BriefDocument.Section) -> Bool {
        guard let title = section.title else { return false }
        let visibleTitle = String(WebLinkText.inline(title).characters)
        guard let match = visibleTitle.range(of: "每日寓言") else { return false }
        return !visibleTitle[..<match.lowerBound].contains(where: \.isLetter)
    }

    static func write(_ section: BriefDocument.Section) throws -> URL {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appending(path: "Sideglass-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])

        let file = directory.appending(path: "每日寓言.html", directoryHint: .notDirectory)
        do {
            try html(for: section).write(to: file, atomically: true, encoding: .utf8)
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
        return file
    }

    static func html(for section: BriefDocument.Section) -> String {
        let title = escape(String(WebLinkText.inline(section.title ?? "每日寓言").characters))
        let content = section.body.blocks.map(blockHTML).joined(separator: "\n")
        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
          <title>\(title)</title>
          <style>
            :root { color-scheme: light dark; }
            body { background: Canvas; color: CanvasText; margin: 0; font: 1.0625rem/1.8 system-ui, sans-serif; }
            main { max-width: 42rem; margin: auto; padding: clamp(1rem, 6vw, 4rem); overflow-wrap: anywhere; }
            h1, h2, h3, h4, h5, h6 { line-height: 1.4; }
            h1 { margin-top: 0; font-size: clamp(1.65rem, 4vw, 2.3rem); }
            a { text-underline-offset: .18em; }
            blockquote { margin: 1rem 0; padding-inline-start: 1rem; border-inline-start: 3px solid GrayText; }
            .list-item { display: flex; gap: .6rem; align-items: baseline; }
            .list-item > :last-child { min-width: 0; margin: 0; }
            pre { white-space: pre-wrap; padding: .75rem; border: 1px solid GrayText; border-radius: .4rem; }
            .table { overflow-x: auto; }
            table { border-collapse: collapse; }
            th, td { border: 1px solid GrayText; text-align: start; padding: .3rem .65rem; }
          </style>
        </head>
        <body><main>
          <h1>\(title)</h1>
          \(content)
        </main></body>
        </html>
        """
    }

    private static func blockHTML(_ block: BriefBody.Block) -> String {
        switch block {
        case .passage(let passage):
            return passageHTML(passage)
        case .table(let rows):
            let content = rows.map { row in
                let cellTag = row.isHeader ? "th" : "td"
                let cells = row.cells.map { "<\(cellTag)>\(inlineHTML($0))</\(cellTag)>" }.joined()
                return "<tr>\(cells)</tr>"
            }.joined()
            return "<div class=\"table\"><table>\(content)</table></div>"
        }
    }

    private static func passageHTML(_ passage: BriefBody.Passage) -> String {
        var content: String
        switch passage.style {
        case .paragraph:
            content = "<p>\(inlineHTML(passage.text))</p>"
        case .heading(let level):
            let tag = "h\(max(2, level))"
            content = "<\(tag)>\(inlineHTML(passage.text))</\(tag)>"
        case .code:
            content = "<pre><code>\(escape(String(passage.text.characters)))</code></pre>"
        case .rule:
            content = "<hr>"
        }

        if passage.listDepth > 0 {
            let inset = min(passage.listDepth - 1, 5) * 16
            let marker = escape(passage.marker ?? " ")
            content = "<div class=\"list-item\" style=\"margin-inline-start: \(inset)px\"><span>\(marker)</span>\(content)</div>"
        }
        if passage.quoteDepth > 0 {
            return String(repeating: "<blockquote>", count: passage.quoteDepth)
                + content + String(repeating: "</blockquote>", count: passage.quoteDepth)
        }
        return content
    }

    private static func inlineHTML(_ text: AttributedString) -> String {
        text.runs.map { run in
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.lineBreak) { return "<br>" }
            if intent.contains(.softBreak) { return "\n" }

            var content = escape(String(text[run.range].characters))
            if intent.contains(.code) { content = "<code>\(content)</code>" }
            if intent.contains(.strikethrough) { content = "<s>\(content)</s>" }
            if intent.contains(.emphasized) { content = "<em>\(content)</em>" }
            if intent.contains(.stronglyEmphasized) { content = "<strong>\(content)</strong>" }
            if let url = run.link, WebLinkText.isWebURL(url) {
                return "<a href=\"\(escape(url.absoluteString))\" rel=\"noreferrer\">\(content)</a>"
            }
            return content
        }.joined()
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
