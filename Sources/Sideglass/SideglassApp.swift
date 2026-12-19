import AppKit
import SideglassCore
import SwiftUI

@main
@MainActor
struct SideglassApp: App {
    @StateObject private var panelWindow = PanelWindowController()
    @StateObject private var appearance = AppearanceSettings()
    @StateObject private var todoSources = TodoSources()
    @StateObject private var briefSource = BriefSource()
    @State private var settingsSection: SettingsSection = .panel
    @StateObject private var localTasks = LocalTaskStore()
    @State private var manuallyHidden = false
    @State private var showsLaunchScreen = true
    @AppStorage("sideglass.opaqueSurface") private var useOpaqueSurface = false

    var body: some Scene {
        WindowGroup("晨页", id: "panel", for: PanelWindowValue.self) { _ in
            PanelView(
                panelWindow: panelWindow, appearance: appearance, todoSources: todoSources,
                briefSource: briefSource, settingsSection: $settingsSection,
                board: localTasks.board, saveBoard: localTasks.save,
                manuallyHidden: $manuallyHidden, useOpaqueSurface: useOpaqueSurface
            )
            .disabled(showsLaunchScreen)
            .accessibilityHidden(showsLaunchScreen)
            .overlay {
                if showsLaunchScreen {
                    PanelLaunchScreen { showsLaunchScreen = false }
                        .transition(.opacity)
                }
            }
            .onDisappear { showsLaunchScreen = false }
            .onChange(of: panelWindow.isPanelAvailable) { _, available in
                if !available { showsLaunchScreen = false }
            }
            .preferredColorScheme(appearance.colorScheme)
            .alert("无法读取本机待办", isPresented: Binding(
                get: { !showsLaunchScreen && localTasks.hasLoadError },
                set: { localTasks.hasLoadError = $0 }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text("请检查本机待办文件的权限和格式。")
            }
        } defaultValue: {
            .panel
        }
        .defaultSize(width: 480, height: 510)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)
        .commands { PanelWindowCommands() }

        Settings {
            SideglassSettings(
                sources: todoSources, briefSource: briefSource, panelWindow: panelWindow,
                appearance: appearance, selection: $settingsSection,
                manuallyHidden: $manuallyHidden, useOpaqueSurface: $useOpaqueSurface
            )
        }
    }
}

private enum PanelWindowValue: String, Codable {
    case panel
}

private struct PanelWindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.panelSearch) private var search
    @FocusedValue(\.panelHandControl) private var handControl

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于晨页", action: showAbout)
        }
        CommandGroup(replacing: .newItem) {
            Button("打开面板") { openWindow(id: "panel", value: PanelWindowValue.panel) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button(handControl?.isOn == true ? "停止摄像头手势" : "开启摄像头手势") { handControl?.toggle() }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(handControl?.isAvailable != true)
        }
        CommandGroup(after: .textEditing) {
            Button("查找待办…") { search?.open() }
                .keyboardShortcut("f")
                .disabled(search?.isAvailable != true)
        }
    }

    private func showAbout() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 3
        let description = NSAttributedString(
            string: """
                晨页把今日待办、每日简报和寓言放在同一个 macOS 看板，让你在开工前随手看一眼。

                可接入提醒事项、Notion 和自己的 Markdown 简报。
                """,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]
        )
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: "晨页 · Sideglass",
            .credits: description,
        ])
    }
}

struct PanelSearchCommand {
    let isAvailable: Bool
    let open: () -> Void
}

struct PanelHandCommand {
    let isAvailable: Bool
    let isOn: Bool
    let toggle: () -> Void
}

extension FocusedValues {
    private struct PanelSearchKey: FocusedValueKey {
        typealias Value = PanelSearchCommand
    }

    var panelSearch: PanelSearchCommand? {
        get { self[PanelSearchKey.self] }
        set { self[PanelSearchKey.self] = newValue }
    }

    private struct PanelHandKey: FocusedValueKey {
        typealias Value = PanelHandCommand
    }

    var panelHandControl: PanelHandCommand? {
        get { self[PanelHandKey.self] }
        set { self[PanelHandKey.self] = newValue }
    }
}
