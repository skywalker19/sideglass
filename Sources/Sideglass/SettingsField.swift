import SideglassCore
import SwiftUI

struct SettingsField<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content

    var body: some View {
        LabeledContent(content: content) {
            Text(title).textSelection(.enabled)
        }
        .textSelection(.enabled)
    }
}

struct SettingsTextField: View {
    let title: LocalizedStringKey
    let placeholder: LocalizedStringKey
    @Binding var value: String

    var body: some View {
        SettingsField(title: title) {
            TextField(title, text: $value, prompt: Text(placeholder))
                .labelsHidden()
        }
    }
}

struct SettingsPicker<Selection: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    let value: String
    @Binding var selection: Selection
    @ViewBuilder let options: () -> Options

    var body: some View {
        SettingsField(title: title) {
            HStack(spacing: 10) {
                PanelWebLink.text(WebLinkText.displayingLinks(in: value))
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.openURL, PanelWebLink.open)
                Menu("更改") {
                    Picker(selection: $selection, content: options) { Text(title) }
                        .pickerStyle(.inline)
                }
                .accessibilityLabel(Text("更改\(Text(title))"))
            }
        }
    }
}

struct SettingsToggle: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        SettingsField(title: title) {
            HStack(spacing: 10) {
                Text(isOn ? "开启" : "关闭")
                    .foregroundStyle(.secondary)
                Toggle(title, isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }
}
