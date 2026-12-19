import SwiftUI

struct NotionSourceIDField: View {
    @Binding var id: String
    @State private var isRevealed = false
    @FocusState private var isEditing: Bool

    var body: some View {
        Group {
            disclosure
            if isRevealed {
                TextField("数据源或数据库 ID", text: $id, prompt: Text("粘贴 Notion ID"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .monospaced()
                    .focused($isEditing)
                    .accessibilityIdentifier("notion-source-id")
                    .onAppear { isEditing = true }
            }
        }
        .onDisappear { isRevealed = false }
    }

    private var disclosure: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if !isRevealed {
                    Text(id.isEmpty ? "未配置" : "已配置")
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Button(isRevealed ? "隐藏" : id.isEmpty ? "填写…" : "显示…") {
                    isRevealed.toggle()
                }
                .accessibilityLabel(isRevealed ? "隐藏 Notion ID" : "显示并编辑 Notion ID")
                .accessibilityIdentifier("notion-id-disclosure")
            }
        } label: {
            Text("数据源或数据库 ID").textSelection(.enabled)
        }
    }
}
