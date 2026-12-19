import SwiftUI

enum SettingsSection: Hashable {
    case panel, notion, reminders, brief
}

@MainActor
struct SideglassSettings: View {
    @ObservedObject var sources: TodoSources
    @ObservedObject var briefSource: BriefSource
    @ObservedObject var panelWindow: PanelWindowController
    @ObservedObject var appearance: AppearanceSettings
    @Binding var selection: SettingsSection
    @Binding var manuallyHidden: Bool
    @Binding var useOpaqueSurface: Bool
    @State private var draft: NotionTodoConfiguration
    @State private var credential = ""

    init(
        sources: TodoSources, briefSource: BriefSource, panelWindow: PanelWindowController,
        appearance: AppearanceSettings, selection: Binding<SettingsSection>,
        manuallyHidden: Binding<Bool>, useOpaqueSurface: Binding<Bool>
    ) {
        self.sources = sources
        self.briefSource = briefSource
        self.panelWindow = panelWindow
        self.appearance = appearance
        _selection = selection
        _manuallyHidden = manuallyHidden
        _useOpaqueSurface = useOpaqueSurface
        _draft = State(initialValue: sources.notionConfiguration ?? NotionTodoConfiguration())
    }

    var body: some View {
        TabView(selection: $selection) {
            PanelSettings(
                panelWindow: panelWindow, appearance: appearance, sources: sources,
                manuallyHidden: $manuallyHidden, useOpaqueSurface: $useOpaqueSurface
            )
                .tabItem { Label("面板", systemImage: "rectangle") }
                .tag(SettingsSection.panel)
            NotionSettings(sources: sources, draft: $draft, credential: $credential)
                .tabItem { Label("Notion", systemImage: "checkmark.square") }
                .tag(SettingsSection.notion)
            RemindersSettings(sources: sources)
                .tabItem { Label("提醒事项", systemImage: "list.bullet.circle") }
                .tag(SettingsSection.reminders)
            BriefSourceSettings(source: briefSource)
                .tabItem { Label("每日简报", systemImage: "doc.text") }
                .tag(SettingsSection.brief)
        }
        .frame(width: 550, height: 465)
        .textSelection(.enabled)
        .onDisappear { credential = "" }
    }
}

private struct NotionSettings: View {
    @ObservedObject var sources: TodoSources
    @Binding var draft: NotionTodoConfiguration
    @Binding var credential: String

    private var checkboxes: [NotionField] {
        guard NotionTodoClient.compactID(draft.dataSourceID) == sources.notionConfiguration?.dataSourceID else { return [] }
        return sources.notionCheckboxes
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("连接") {
                    NotionSourceIDField(id: $draft.dataSourceID)
                    SettingsField(title: "集成凭据") {
                        SecureField(
                            "集成凭据", text: $credential,
                            prompt: Text(sources.notionConfiguration == nil ? "粘贴内部集成凭据" : "沿用现有凭据可留空")
                        )
                        .labelsHidden()
                        .accessibilityIdentifier("notion-credential")
                    }
                    Text("集成须已加入对应任务库，并具备读取、更新与插入内容权限。凭据保存在钥匙串。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("任务字段") {
                    completionField
                    Text("仅显示这个复选框未勾选的任务，勾选后写回同一字段。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DisclosureGroup("截止日期与描述（选填）") {
                        SettingsTextField(title: "截止日期", placeholder: "Notion 日期属性名", value: $draft.dueProperty)
                        SettingsTextField(title: "描述", placeholder: "Notion 文本属性名", value: $draft.notesProperty)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            VStack(alignment: .leading, spacing: 10) {
                SourceStatus(message: sources.notionStatus, updatedAt: sources.notionUpdatedAt)
                HStack {
                    if sources.notionConfiguration != nil {
                        Button("断开连接") {
                            sources.disconnectNotion()
                            credential = ""
                        }
                        Button("刷新") { sources.refreshNow() }
                    }
                    Spacer()
                    Button("保存并同步", action: save)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                .disabled(sources.updatingNotion != nil || sources.creatingNotion)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var completionField: some View {
        if checkboxes.isEmpty {
            SettingsTextField(title: "完成复选框", placeholder: "唯一复选框可自动识别", value: $draft.completionProperty)
                .accessibilityIdentifier("notion-checkbox-name")
        } else {
            let selection = Binding(
                get: { NotionField.selection(for: draft.completionProperty, in: checkboxes) },
                set: { draft.completionProperty = $0 }
            )
            let defaultTitle = checkboxes.count == 1 ? "自动识别（\(checkboxes[0].name)）" : "请选择复选框"
            let value = checkboxes.first { $0.id == selection.wrappedValue }?.name ?? defaultTitle
            SettingsPicker(title: "完成复选框", value: value, selection: selection) {
                Text(defaultTitle).tag("")
                ForEach(checkboxes) { field in
                    Text(field.name).tag(field.id)
                }
            }
            .accessibilityIdentifier("notion-checkbox-picker")
        }
    }

    private func save() {
        if !checkboxes.isEmpty {
            draft.completionProperty = NotionField.selection(for: draft.completionProperty, in: checkboxes)
        }
        if sources.configureNotion(draft, credential: credential) {
            if let saved = sources.notionConfiguration { draft = saved }
            credential = ""
        }
    }
}

private struct RemindersSettings: View {
    @ObservedObject var sources: TodoSources

    private var listName: String {
        guard let id = sources.reminderListID else { return "不显示提醒事项" }
        return sources.reminderLists.first { $0.id == id }?.title ?? "原清单暂不可用"
    }

    var body: some View {
        Form {
            Section("清单") {
                if sources.reminderAccess == .notDetermined {
                    Button(sources.requestingPermission ? "等待系统授权…" : "授权提醒事项") {
                        Task { await sources.authorizeReminders() }
                    }
                    .disabled(sources.requestingPermission)
                } else if sources.reminderAccess != .granted {
                    Text("请在系统设置的「隐私与安全性 → 提醒事项」中允许晨页，再刷新清单。")
                        .foregroundStyle(.secondary)
                }

                if sources.reminderAccess == .granted || sources.reminderListID != nil {
                    SettingsPicker(
                        title: "显示清单", value: listName,
                        selection: Binding(
                            get: { sources.reminderListID ?? "" },
                            set: { sources.selectReminderList($0.isEmpty ? nil : $0) }
                        )
                    ) {
                        Text("不显示提醒事项").tag("")
                        if let selected = sources.reminderListID,
                           !sources.reminderLists.contains(where: { $0.id == selected }) {
                            Text("原清单暂不可用").tag(selected)
                        }
                        ForEach(sources.reminderLists) { list in
                            Text(list.title).tag(list.id)
                        }
                    }
                    SettingsToggle(title: "显示已完成的提醒事项", isOn: Binding(
                        get: { sources.showCompleted }, set: { sources.setShowCompleted($0) }
                    ))
                }
            }
            Section("同步") {
                SourceStatus(message: sources.reminderStatus, updatedAt: sources.reminderUpdatedAt)
                Button("刷新清单") {
                    sources.inspectReminderLists()
                    sources.refreshNow()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { sources.inspectReminderLists() }
    }
}

struct SourceStatus: View {
    let message: String
    let updatedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(message)
            if let updatedAt {
                Text("最近更新 \(updatedAt.formatted(.dateTime.month().day().hour().minute()))")
            }
        }
        .font(.caption)
        .textSelection(.enabled)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
