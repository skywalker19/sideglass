import AppKit
import SideglassCore
import SwiftUI

struct BriefBrowserButton: View {
    let section: BriefDocument.Section

    @State private var openingFailed = false

    var body: some View {
        if BriefBrowserPage.isDailyFable(section) {
            Button("在浏览器中打开", action: openInBrowser)
                .alert("暂时无法在浏览器中打开每日寓言", isPresented: $openingFailed) {
                    Button("好", role: .cancel) {}
                }
        }
    }

    private func openInBrowser() {
        // Launch Services looks up the HTTPS handler without visiting the URL.
        let workspace = NSWorkspace.shared
        guard let httpsURL = URL(string: "https://example.invalid/"),
              let browser = workspace.urlForApplication(toOpen: httpsURL),
              let file = try? BriefBrowserPage.write(section) else {
            openingFailed = true
            return
        }

        Task {
            do {
                _ = try await workspace.open([file], withApplicationAt: browser, configuration: .init())
            } catch {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                openingFailed = true
            }
        }
    }
}
