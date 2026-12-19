import SwiftUI

struct PanelSettings: View {
    @ObservedObject var panelWindow: PanelWindowController
    @ObservedObject var appearance: AppearanceSettings
    @ObservedObject var sources: TodoSources
    @Binding var manuallyHidden: Bool
    @Binding var useOpaqueSurface: Bool
    @AppStorage(PanelMagnification.preferenceKey) private var useMagnification = true
    @State private var dockStatus: String?

    var body: some View {
        Form {
            Section("外观") {
                SettingsPicker(
                    title: "主题",
                    value: appearance.choice == AppearanceSettings.dailyChoice ? "每日随机" : appearance.theme.label,
                    selection: Binding(get: { appearance.choice }, set: { appearance.select($0) })
                ) {
                    ForEach(PanelTheme.allCases) { theme in
                        Text(theme.label).tag(theme.rawValue)
                    }
                    Text("每日随机").tag(AppearanceSettings.dailyChoice)
                }
                if appearance.choice == AppearanceSettings.dailyChoice {
                    SettingsField(title: "今日主题") { Text(appearance.theme.label) }
                }
                SettingsPicker(
                    title: "日夜模式", value: appearance.colorScheme == .light ? "日间" : "夜间",
                    selection: Binding(get: { appearance.colorScheme == .light }, set: { appearance.select($0 ? .light : .dark) })
                ) {
                    Text("日间").tag(true)
                    Text("夜间").tag(false)
                }
                SettingsToggle(title: "实色面板", isOn: $useOpaqueSurface)
                SettingsToggle(title: "悬停放大", isOn: $useMagnification)
            }

            newTodoSettings

            Section("窗口") {
                SettingsPicker(
                    title: "面板尺寸", value: panelWindow.mode == .compact ? "紧凑" : "半屏",
                    selection: Binding(get: { panelWindow.mode }, set: { panelWindow.setMode($0) })
                ) {
                    Text("紧凑").tag(PanelSize.compact)
                    Text("半屏").tag(PanelSize.half)
                }
                SettingsToggle(title: "手动隐藏内容", isOn: $manuallyHidden)
                Button("停靠当前位置") {
                    dockStatus = panelWindow.dock() ? "已记住面板的位置和大小。" : "请先打开面板并显示内容。"
                }
                if let dockStatus {
                    Text(dockStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { sources.inspectReminderLists() }
    }

    private var newTodoSettings: some View {
        let destination = sources.defaultTodoDestination
        let unavailableReason = sources.creationUnavailableReason(for: destination)
        let options = TodoDestination.allCases.filter { $0 == destination || sources.canCreate(in: $0) }

        return Section("新增待办") {
            Picker(
                "默认保存到",
                selection: Binding(
                    get: { sources.defaultTodoDestination },
                    set: { sources.setDefaultTodoDestination($0) }
                )
            ) {
                ForEach(options) { option in
                    Text(sources.canCreate(in: option) ? option.label : "\(option.label)（暂不可用）")
                        .tag(option)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("default-todo-destination")

            if let unavailableReason {
                Text(unavailableReason).font(.caption).foregroundStyle(.secondary)
            } else if !sources.canCreate(in: .reminders) || !sources.canCreate(in: .notion) {
                Text("可在「提醒事项」和「Notion」标签页设置对应来源。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
