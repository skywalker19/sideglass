import AppKit
import SideglassCore
import SwiftUI

@MainActor
enum PanelWebLink {
    static let open = OpenURLAction { url in
        WebLinkText.isWebURL(url) ? .systemAction : .discarded
    }

    static func text(_ content: AttributedString) -> Text {
        var display = content
        for (link, range) in content.runs[\.link] where link != nil {
            display[range].swiftUI.foregroundColor = Color(nsColor: .linkColor)
            display[range].swiftUI.underlineStyle = .single
        }
        return Text(display)
    }

    static func text(for url: URL) -> Text {
        var content = AttributedString(url.absoluteString)
        if WebLinkText.isWebURL(url) { content.link = url }
        return text(content)
    }
}
