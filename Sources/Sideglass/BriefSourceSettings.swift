import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct BriefSourceSettings: View {
    @ObservedObject var source: BriefSource
    @State private var choosingSource = false
    @State private var selectionError: String?

    var body: some View {
        Form {
            Section("来源") {
                SettingsField(title: "当前文件") { Text(source.filename ?? "尚未选择") }
                Text("选择 Markdown 文件，或选择每天写入 latest.md 的文件夹。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(source.configured ? "更换来源…" : "选择来源…") {
                    selectionError = nil
                    choosingSource = true
                }
            }
            Section("更新") {
                SourceStatus(message: selectionError ?? source.status.message, updatedAt: source.modifiedAt)
                if source.configured {
                    HStack {
                        Button("立即刷新") {
                            selectionError = nil
                            source.refreshNow()
                        }
                        Button("断开来源") {
                            selectionError = nil
                            source.disconnect()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(
            isPresented: $choosingSource,
            allowedContentTypes: [.folder] + ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }
        ) { result in
            if case .success(let url) = result, source.select(url) { return }
            selectionError = "无法选择这个来源，请选择 Markdown 文件或文件夹。"
        }
    }
}

