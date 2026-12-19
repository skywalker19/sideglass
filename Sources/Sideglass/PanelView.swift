import AppKit
import Combine
import SideglassCore
import SwiftUI

@MainActor
struct PanelView: View {
    @ObservedObject var panelWindow: PanelWindowController
    @ObservedObject var appearance: AppearanceSettings
    @ObservedObject var todoSources: TodoSources
    @ObservedObject var briefSource: BriefSource
    @Binding var settingsSection: SettingsSection
    let board: Board
    let saveBoard: (Board) throws -> Void
    @Binding var manuallyHidden: Bool
    let useOpaqueSurface: Bool
    @Environment(\.openSettings) private var openSettings
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(PanelMagnification.preferenceKey) private var useMagnification = true
    @AppStorage("sideglass.resumeTask") private var pinnedTaskKey = ""

    @State private var now = Date.now
    @StateObject private var handInput = PanelHandInput()
    @State private var showsHandDiagnostics = true
    @State private var gestureSelection = GestureTaskSelection()
    @State private var handRepeatPage: HandNavigationPage?
    @State private var pointer = PanelPointer()
    @State private var page = Page.tasks
    @State private var pageBeforeEditor = Page.tasks
    @State private var pageBeforeSearch = Page.tasks
    @State private var searchQuery = ""
    @State private var compactTasksExpanded = false
    @State private var revealSearchResult: UUID?
    @State private var draftTitle = ""
    @State private var draftNotes = ""
    @State private var draftDestination = TodoDestination.local
    @State private var editingTask: BoardTask?
    @State private var savingTask = false
    @State private var taskWriteError: String?
    @State private var formError: String?
    @State private var notice: String?
    @State private var undo: BoardTask?
    @State private var undoing = false
    @State private var revealTask: UUID?
    @State private var revealBrief: String?
    @State private var briefOriginSection: String?
    @State private var briefPreviewExpanded = true
    @State private var expandedBriefPreviewSection: String?
    @State private var expandedBriefIndexSection: String?
    @State private var measuredBriefBody: (id: String, height: CGFloat)?
    @FocusState private var focus: FocusTarget?
    @ScaledMetric(relativeTo: .callout) private var compactRowHeight: CGFloat = 28
    @ScaledMetric(relativeTo: .title2) private var compactHeaderHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .headline) private var briefHeaderHeight: CGFloat = 28
    @ScaledMetric(relativeTo: .callout) private var briefRowHeight: CGFloat = 28
    @ScaledMetric(relativeTo: .caption) private var compactTaskActionsHeight: CGFloat = 28

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private enum Page {
        case tasks
        case briefs
        case search
        indirect case task(UUID, fromSearch: Bool = false, returnPage: Page? = nil)
        case brief(String, fromPreview: Bool)
        case add
    }

    private enum HandGestureResult {
        case applied(String)
        case ignored(String)
    }

    private enum HandNavigationPage: Equatable {
        case tasks, search, brief
    }

    private enum FocusTarget: Hashable {
        case task(UUID)
        case detail(UUID)
        case title
        case notes
        case add
        case undoDeletion
        case search
        case showBriefs
        case resumeTask
        case briefPreview(String)
        case briefIndex(String)
    }

    private var compact: Bool { panelWindow.mode == .compact }
    private var showsCompactTaskList: Bool { compact && !compactTasksExpanded }
    private var protected: Bool { manuallyHidden || panelWindow.isProtected }
    private var canUseHandInput: Bool { isEnabled && panelWindow.isPanelAvailable && !protected }
    private var solidSurface: Bool { reduceTransparency || useOpaqueSurface }
    private var browsingContent: Bool {
        if protected { return true }
        switch page {
        case .search, .add: return false
        default: return true
        }
    }
    private var today: [BoardTask] { tasks(in: .today) }

    private var visibleTasks: [BoardTask] {
        board.visibleTasks(showDemo: !todoSources.configured) + todoSources.imported
    }

    private var resumeTask: BoardTask? {
        if !pinnedTaskKey.isEmpty,
           let pinned = visibleTasks.first(where: { !$0.isCompleted && resumeKey(for: $0) == pinnedTaskKey }) {
            return pinned
        }
        // Use the same priority as the compact task list when nothing is pinned.
        return today.first(where: { !$0.isCompleted })
            ?? tasks(in: .unscheduled).first(where: { !$0.isCompleted })
            ?? tasks(in: .upcoming).first(where: { !$0.isCompleted })
    }

    private var showsResumeCard: Bool {
        switch page {
        case .tasks, .briefs, .brief: true
        default: false
        }
    }

    private func tasks(in group: TaskGroup) -> [BoardTask] {
        board.tasks(in: group, now: now, including: todoSources.imported, showDemo: !todoSources.configured)
    }

    var body: some View {
        VStack(spacing: 0) {
            if panelWindow.isProtected {
                Color.clear.accessibilityHidden(true)
            } else if manuallyHidden {
                protectedPane
            } else {
                panelOverview
                if handInput.state.isOn, showsHandDiagnostics, let diagnostics = handInput.diagnostics {
                    HandInputDiagnosticsView(
                        diagnostics: diagnostics, tint: appearance.theme.actionColor,
                        allowsNavigationRepeat: handNavigationPage != nil
                    )
                    Divider()
                }
                switch page {
                case .tasks:
                    taskPane
                case .briefs:
                    briefPane
                case .search:
                    searchPane
                case .task(let id, let fromSearch, let returnPage):
                    if let task = visibleTasks.first(where: { $0.id == id }) {
                        taskDetail(task, fromSearch: fromSearch) {
                            closeTaskDetail(id, fromSearch: fromSearch, returnPage: returnPage)
                        }
                    } else {
                        VStack(spacing: 10) {
                            pageHeader("待办已更新") {
                                closeTaskDetail(id, fromSearch: fromSearch, returnPage: returnPage)
                            }
                            Text("这条待办已不在当前来源中。").foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(12)
                    }
                case .brief(let id, let fromPreview):
                    briefDetail(id, fromPreview: fromPreview)
                case .add:
                    editor
                }
            }
        }
        .frame(minWidth: 300, minHeight: 320)
        .coordinateSpace(name: PanelMagnification.coordinateSpace)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                if #unavailable(macOS 15.0), browsingContent { NSCursor.arrow.set() }
                // Keep hit areas and text placement steady throughout a click or drag.
                if useMagnification && NSEvent.pressedMouseButtons == 0 { pointer.location = point }
            case .ended:
                pointer.location = nil
            }
        }
        .onChange(of: useMagnification) { _, enabled in
            if !enabled { pointer.location = nil }
        }
        .environment(pointer)
        .environment(\.openURL, PanelWebLink.open)
        .focusedSceneValue(\.panelSearch, PanelSearchCommand(isAvailable: canOpenSearch, open: openSearch))
        .focusedSceneValue(\.panelHandControl, PanelHandCommand(
            isAvailable: canUseHandInput, isOn: handInput.state.isOn, toggle: toggleHandInput
        ))
        .textSelection(.enabled)
        .panelArrowPointer()
        .background {
            ZStack {
                if !solidSurface { PanelMaterial() }
                ThemedPanelSurface(theme: appearance.theme, opaque: solidSurface)
            }
        }
        .background(PanelWindowReader(
            controller: panelWindow, solidSurface: solidSurface, keepsArrowPointer: browsingContent
        ))
        .sheet(isPresented: Binding(
            get: { taskWriteError != nil && !protected },
            set: { if !$0 { taskWriteError = nil } }
        )) {
            VStack(alignment: .leading, spacing: 12) {
                Text("未能更新待办")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(taskWriteError ?? "")
                    .fixedSize(horizontal: false, vertical: true)
                Button("好") { taskWriteError = nil }
                    .keyboardShortcut(.defaultAction)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(20)
            .frame(width: 320, alignment: .leading)
            .textSelection(.enabled)
            .panelArrowPointer()
        }
        .task {
            todoSources.tick()
            briefSource.refreshNow()
        }
        .task(id: notice) {
            guard notice != nil else { return }
            do {
                try await Task.sleep(for: .seconds(4))
                notice = nil
            } catch {}
        }
        .onReceive(clock) { refreshDate($0) }
        .onReceive(handInput.gestures, perform: handleHandGesture)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in stopHandInput() }
        .onDisappear(perform: stopHandInput)
        .onChange(of: canUseHandInput) { _, usable in
            if !usable { stopHandInput() }
        }
        .onChange(of: handInput.state) { _, state in
            if !state.isCapturing {
                gestureSelection = GestureTaskSelection()
                panelWindow.restoreGestureCursor()
            }
        }
        .onChange(of: gestureTaskIDs) { _, ids in
            if showsTaskList { gestureSelection.reconcile(in: ids) }
        }
        .onChange(of: handNavigationPage) { _, _ in handRepeatPage = nil }
        .onChange(of: briefSource.document?.sections.map(\.id)) { _, ids in
            guard let ids, let document = briefSource.document else { return }
            if let expandedBriefIndexSection, !ids.contains(expandedBriefIndexSection) {
                self.expandedBriefIndexSection = nil
            }
            if let expandedBriefPreviewSection,
               !BriefPreviewLayout.sections(in: document).contains(where: { $0.id == expandedBriefPreviewSection }) {
                self.expandedBriefPreviewSection = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshDate(.now)
            } else {
                pointer.location = nil
                panelWindow.restoreGestureCursor()
            }
        }
    }

    private var panelOverview: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                PanelClockHeader()
                settingsButton
            }
            if handInput.state != .off {
                handInputStatus
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if showsResumeCard, let task = resumeTask {
                PanelResumeCard(task: task, now: now, tint: appearance.theme.actionColor) {
                    page = .task(task.id, returnPage: page)
                }
                .focused($focus, equals: .resumeTask)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
    }

    private func resumeKey(for task: BoardTask) -> String {
        guard let importedID = task.importedID else { return "local:\(task.id.uuidString)" }
        return "\(task.source == .notion ? "notion" : "reminders"):\(importedID)"
    }

    private func toggleResumeTask(_ task: BoardTask) {
        let key = resumeKey(for: task)
        pinnedTaskKey = pinnedTaskKey == key ? "" : key
    }

    private var settingsButton: some View {
        PanelHoverRegion(highlightsRow: false) { hover in
            Button {
                settingsSection = .panel
                openSettings()
            } label: {
                PanelActionIcon(symbol: "gearshape", effect: hover)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
            .accessibilityIdentifier("open-panel-settings")
            .help("设置")
        }
    }

    private var handInputStatus: some View {
        HStack(spacing: 5) {
            Label(handInputMessage, systemImage: handInput.state == .ready ? "hand.raised.fill" : "hand.raised")
                .foregroundStyle(handInput.state == .ready ? appearance.theme.actionColor : .secondary)
                .lineLimit(1)
                .help(handInputMessage)
                .accessibilityIdentifier("hand-control-status")
            if handInput.state.isOn, handInput.diagnostics != nil {
                Button(showsHandDiagnostics ? "收起" : "调试") { showsHandDiagnostics.toggle() }
                    .controlSize(.mini)
                    .accessibilityLabel(showsHandDiagnostics ? "收起手势调试" : "显示手势调试")
                    .accessibilityIdentifier("toggle-hand-diagnostics")
            }
            Button(handInput.state.isOn ? "停止" : "关闭", action: stopHandInput)
                .controlSize(.mini)
                .accessibilityLabel(handInput.state.isOn ? "停止摄像头手势" : "关闭手势提示")
        }
        .font(.caption)
    }

    private var handInputMessage: String {
        switch handInput.state {
        case .off: "手势已关闭"
        case .starting: "正在开启摄像头…"
        case .waiting: "把一只手放入画面"
        case .denied: "请在系统设置中允许摄像头"
        case .unavailable: "摄像头暂不可用"
        case .ready:
            switch page {
            case .tasks, .search: "一指 / V 连选 · 捏合打开"
            case .brief: "一指 / V 连翻 · 捏合返回"
            case .task: "松开后再捏合返回"
            default: "打开待办列表或简报正文"
            }
        }
    }

    private var protectedPane: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .accessibilityHidden(true)
            Text("内容已隐藏").font(.headline)
            Button("显示内容") {
                manuallyHidden = false
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            settingsButton
                .padding(12)
        }
    }

    private var taskPane: some View {
        GeometryReader { geometry in
            let available = geometry.size.height
            let previewHeight = briefPreviewHeight(available: available)
            let taskHeight = available - (previewHeight ?? 0)
            VStack(spacing: 0) {
                if previewHeight == nil || taskHeight >= compactHeaderHeight + 12 {
                    taskListPane
                } else if taskHeight >= compactTaskActionsHeight {
                    compactTaskActions
                }
                latestBriefPreview
                    .frame(height: previewHeight, alignment: .top)
            }
        }
    }

    private func briefPreviewHeight(available: CGFloat) -> CGFloat? {
        guard briefPreviewExpanded, let document = briefSource.document else { return nil }
        let sections = BriefPreviewLayout.sections(in: document)
        let taskRowHeight = compact ? compactRowHeight : max(compactRowHeight, 40)
        let showsExpandedSection = sections.contains { $0.id == expandedBriefPreviewSection }
        let outline = BriefPreviewLayout.outlineHeight(
            sectionCount: sections.count, headerHeight: briefHeaderHeight, rowHeight: briefRowHeight
        )
        let height = BriefPreviewLayout.expandedHeight(
            available: available, sectionCount: sections.count,
            headerHeight: briefHeaderHeight, rowHeight: briefRowHeight,
            reservedTaskHeight: compactHeaderHeight + (showsExpandedSection ? 1 : 2) * taskRowHeight + 12,
            minimumTaskHeight: available >= outline + compactTaskActionsHeight ? compactTaskActionsHeight : 0,
            showsExpandedSection: showsExpandedSection
        )
        if showsExpandedSection, let measuredBriefBody, measuredBriefBody.id == expandedBriefPreviewSection {
            return min(height, outline + measuredBriefBody.height)
        }
        return height
    }

    private var compactTaskActions: some View {
        HStack {
            Button("全部待办", action: {
                compactTasksExpanded = true
                briefPreviewExpanded = false
            })
            Spacer(minLength: 4)
            Button("新增待办", systemImage: "plus", action: openEditor)
                .keyboardShortcut("n", modifiers: .command)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var taskListPane: some View {
        Group {
            if showsCompactTaskList {
                GeometryReader { geometry in
                    compactTaskList(height: geometry.size.height)
                }
            } else {
                let headerTasks = compact ? visibleTasks : today
                VStack(spacing: 0) {
                    taskListHeading(.today, completed: headerTasks.filter(\.isCompleted).count, total: headerTasks.count)
                    expandedTaskList
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func compactTaskList(height: CGFloat) -> some View {
        let rowSpace = max(0, height - compactHeaderHeight)
        let capacity = max(1, Int(rowSpace / compactRowHeight))
        let list = compactTasks(capacity: capacity)

        return VStack(spacing: 0) {
            taskListHeading(list.group, completed: list.completed, total: list.total, nextTask: list.next)
                .frame(height: compactHeaderHeight, alignment: .topLeading)

            if list.visible.isEmpty && todoSources.configured && list.next == nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("暂时没有可显示的待办").font(.callout).foregroundStyle(.secondary)
                    Button("查看待办来源", action: openSources).controlSize(.small)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if handInput.state.isCapturing {
                ScrollViewReader { proxy in
                    ScrollView { taskRows(list.ordered) }
                        .task(id: gestureSelectionIndex) { scrollToGestureSelection(with: proxy) }
                }
            } else {
                ViewThatFits(in: .vertical) {
                    taskRows(list.visible).fixedSize(horizontal: false, vertical: true)
                    ScrollView { taskRows(list.visible) }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func compactTasks(capacity: Int) -> CompactTaskList {
        CompactTaskList(today: today, upcoming: tasks(in: .upcoming), unscheduled: tasks(in: .unscheduled), capacity: capacity)
    }

    private func taskListHeading(
        _ group: TaskGroup, completed: Int, total: Int, nextTask: BoardTask? = nil
    ) -> some View {
        let expanded = compact && compactTasksExpanded
        return VStack(alignment: .leading, spacing: 2) {
            PanelHoverRegion(highlightsRow: false) { hover in
                HStack(alignment: .center, spacing: 11) {
                    Text(expanded ? "全部待办" : group.title)
                        .font(.system(.title2, design: appearance.theme.fontDesign, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)

                    Spacer(minLength: 8)
                    if !showsCompactTaskList {
                        Button("查找待办", systemImage: "magnifyingglass", action: openSearch)
                            .labelStyle(.iconOnly)
                            .controlSize(.small)
                            .help("查找待办（⌘F）")
                    }
                    if expanded || nextTask != nil {
                        Button(expanded ? "收起" : "显示全部") {
                            compactTasksExpanded.toggle()
                            if expanded {
                                restoreTaskFocus(.add)
                            } else {
                                revealTask = nextTask?.id
                            }
                        }
                        .controlSize(.small)
                        .lineLimit(1)
                        .scaleEffect(hover.labelScale, anchor: .trailing)
                        .accessibilityLabel(expanded ? "收起待办列表" : "显示全部待办")
                    }
                    Button("新增", systemImage: "plus", action: openEditor)
                        .buttonStyle(.borderedProminent)
                        .tint(appearance.theme.actionColor)
                        .controlSize(.small)
                        .accessibilityLabel("新增待办")
                        .scaleEffect(hover.labelScale, anchor: .trailing)
                        .help("新增待办（⌘N）")
                        .focused($focus, equals: .add)
                        .keyboardShortcut("n", modifiers: .command)
                }
            }

            HStack(spacing: 6) {
                if group == .unscheduled {
                    Text("无截止日期的待办")
                }
                Spacer(minLength: 4)
                if let notice {
                    Text(notice)
                } else if total > 0 && completed == 0 {
                    Text("\(total) 条待办").monospacedDigit()
                } else if total > 0 {
                    Text("已完成 \(completed)/\(total)")
                        .monospacedDigit()
                }
                completionUndoButton
                deletionUndoButton
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(minHeight: 18)
        }
        .padding(.bottom, 4)
    }

    private var expandedTaskList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !compact {
                        taskRows(today)
                    } else if visibleTasks.isEmpty {
                        taskRows([])
                    }
                    ForEach(compact ? TaskGroup.allCases : [.upcoming, .unscheduled], id: \.self) { group in
                        let tasks = tasks(in: group)
                        if !tasks.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(group.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityAddTraits(.isHeader)
                                taskRows(tasks)
                            }
                        }
                    }
                }
            }
            .task(id: revealTask) {
                guard let id = revealTask else { return }
                if visibleTasks.contains(where: { $0.id == id }) {
                    proxy.scrollTo(id, anchor: .center)
                    focus = compact ? .detail(id) : taskFocus(for: id)
                } else {
                    focus = .add
                }
                revealTask = nil
            }
            .task(id: gestureSelectionIndex) { scrollToGestureSelection(with: proxy) }
        }
    }

    private var latestBriefPreview: some View {
        VStack(alignment: .leading, spacing: BriefPreviewLayout.headerSpacing) {
            HStack(spacing: 6) {
                PanelHoverRegion { _ in
                    Button {
                        briefPreviewExpanded.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: briefPreviewExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                            Text("最新简报")
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                        }
                        .frame(minHeight: briefHeaderHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .textSelection(.disabled)
                    .accessibilityValue(briefPreviewExpanded ? "已展开" : "已收起")
                    .accessibilityHint(briefPreviewExpanded ? "收起简报列表" : "展开简报列表")
                }
                Spacer(minLength: 2)
                if briefSource.document != nil {
                    briefMetadata
                        .lineLimit(1)
                }
                if briefPreviewExpanded || briefSource.document != nil {
                    PanelHoverRegion(highlightsRow: false) { hover in
                        Button(briefSource.document == nil ? "简报来源" : "查看全部") {
                            if briefSource.document == nil {
                                openBriefSourceSettings()
                            } else {
                                openBriefIndex()
                            }
                        }
                        .fixedSize()
                        .focused($focus, equals: .showBriefs)
                        .scaleEffect(hover.labelScale, anchor: .trailing)
                    }
                }
            }
            .layoutPriority(1)

            if briefPreviewExpanded {
                if let document = briefSource.document {
                    compactBriefContents(document)
                } else {
                    Text(briefSource.status.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, BriefPreviewLayout.cardVerticalPadding)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(.primary.opacity(0.07))
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, BriefPreviewLayout.outerVerticalPadding)
    }

    private var briefMetadata: some View {
        HStack(spacing: 8) {
            if let modifiedAt = briefSource.modifiedAt {
                Text(modifiedAt, format: .dateTime.hour().minute())
                    .monospacedDigit()
                    .accessibilityLabel("简报更新时间 \(modifiedAt.formatted(date: .omitted, time: .shortened))")
            }
            if !briefSource.sectionChanges.isEmpty {
                Text("\(briefSource.sectionChanges.count) 节有变化")
                    .foregroundStyle(appearance.theme.actionColor)
            }
            if briefSource.status == .updating {
                Text("正在更新")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func compactBriefContents(_ document: BriefDocument) -> some View {
        let sections = BriefPreviewLayout.sections(in: document)
        let title = document.title ?? "简报正文"
        return GeometryReader { geometry in
            if geometry.size.height + 0.5 >= CGFloat(sections.count) * briefRowHeight {
                // Keep chapter controls outside the scrollable body when the outline fits.
                briefPreviewRows(sections, fallbackTitle: title, scrollsBody: true)
                    .task(id: revealBrief) {
                        guard let id = revealBrief else { return }
                        focus = .briefPreview(id)
                        revealBrief = nil
                    }
            } else {
                ScrollViewReader { proxy in
                    ScrollView { briefPreviewRows(sections, fallbackTitle: title, scrollsBody: false) }
                        .onChange(of: expandedBriefPreviewSection) { previous, current in
                            if let id = current ?? previous { proxy.scrollTo(id) }
                        }
                        .task(id: revealBrief) {
                            guard let id = revealBrief else { return }
                            proxy.scrollTo(id)
                            focus = .briefPreview(id)
                            revealBrief = nil
                        }
                }
            }
        }
    }

    private func briefPreviewRows(
        _ sections: [BriefDocument.Section], fallbackTitle: String, scrollsBody: Bool
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(sections) { section in
                briefSectionRow(section, fallbackTitle: fallbackTitle, fromPreview: true, scrollsBody: scrollsBody)
                    .overlay(alignment: .top) {
                        if section.id != sections.first?.id {
                            Divider().allowsHitTesting(false)
                        }
                    }
                    .id(section.id)
            }
        }
    }

    private func briefSectionRow(
        _ section: BriefDocument.Section, fallbackTitle: String = "简报正文",
        fromPreview: Bool = false, scrollsBody: Bool = false
    ) -> some View {
        var title = WebLinkText.inline(section.title ?? fallbackTitle)
        title.link = nil
        let titleText = String(title.characters)
        let expandedID = fromPreview ? $expandedBriefPreviewSection : $expandedBriefIndexSection
        let expanded = expandedID.wrappedValue == section.id
        let target: FocusTarget = fromPreview ? .briefPreview(section.id) : .briefIndex(section.id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                PanelHoverRegion { _ in
                    Button {
                        expandedID.wrappedValue = expanded ? nil : section.id
                    } label: {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(.callout.weight(.medium))
                                .lineLimit(fromPreview ? 1 : nil)
                            if let change = briefSource.sectionChanges[section.id] {
                                Text(change.isNew ? "新增" : "有变化")
                                    .font(.caption2)
                                    .foregroundStyle(appearance.theme.actionColor)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: briefRowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .textSelection(.disabled)
                    .focused($focus, equals: target)
                    .accessibilityValue(expanded ? "已展开" : "已收起")
                    .accessibilityHint(expanded ? "收起正文" : "展开正文")
                }
                if expanded {
                    Button("阅读本节") {
                        briefOriginSection = section.id
                        page = .brief(section.id, fromPreview: fromPreview)
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityLabel("阅读本节：\(titleText)")
                }
            }
            .padding(.horizontal, fromPreview ? 0 : 9)
            .padding(.vertical, fromPreview ? 0 : 4)
            .fixedSize(horizontal: false, vertical: true)

            if expanded {
                if scrollsBody {
                    ScrollView {
                        briefSectionContent(section, fromPreview: fromPreview)
                            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                                measuredBriefBody = (section.id, height)
                            }
                    }
                } else {
                    briefSectionContent(section, fromPreview: fromPreview)
                }
            }
        }
    }

    private func briefSectionContent(_ section: BriefDocument.Section, fromPreview: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            briefChangePreview(for: section.id)
            if section.body.blocks.isEmpty {
                Text("本节暂无内容")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                BriefReader(bodyContent: section.body)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, fromPreview ? 0 : 9)
        .padding(.top, 4)
        .padding(.bottom, 9)
    }

    @ViewBuilder
    private func briefChangePreview(for id: String) -> some View {
        if let change = briefSource.sectionChanges[id] {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(change.isNew ? "新增章节" : "本节有变化")
                        .fontWeight(.semibold)
                    Spacer(minLength: 4)
                    Button("标为已读") { briefSource.markSectionRead(id) }
                        .controlSize(.mini)
                }
                if let previous = change.previousLine {
                    Text(previous)
                        .strikethrough()
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("更新前：\(previous)")
                }
                if let current = change.currentLine {
                    Text(current)
                        .accessibilityLabel("更新后：\(current)")
                }
            }
            .font(.caption)
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appearance.theme.actionColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
        }
    }

    @ViewBuilder
    private func taskRows(_ tasks: [BoardTask], fromSearch: Bool = false) -> some View {
        LazyVStack(spacing: 0) {
            if tasks.isEmpty {
                Text("没有待办").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(tasks) { task in
                if !compact && task.id != tasks.first?.id { Divider() }
                taskRow(task, fromSearch: fromSearch)
                    .overlay(alignment: .top) {
                        if compact && task.id != tasks.first?.id { Divider() }
                    }
                    .id(task.id)
            }
        }
    }

    private func taskRow(_ task: BoardTask, fromSearch: Bool) -> some View {
        let selected = handInput.state.isCapturing && gestureSelection.id == task.id
        return PanelHoverRegion { hover in
            HStack(alignment: .center, spacing: 7) {
                if todoSources.updatingNotion == task.id {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 26, height: 26)
                        .accessibilityLabel("正在同步到 Notion")
                } else {
                    Toggle(isOn: Binding(
                        get: { task.isCompleted },
                        set: { setCompleted($0, task: task) }
                    )) { Text("完成 \(task.title)") }
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .scaleEffect(hover.checkboxScale)
                    .frame(width: 26, height: 26)
                    .focused($focus, equals: .task(task.id))
                    .disabled(!todoSources.canEdit(task))
                }
                if compact {
                    taskTitle(task).lineLimit(1)
                        .panelArrowPointer()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !task.notes.isEmpty {
                        Image(systemName: "text.alignleft")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("有描述")
                            .accessibilityLabel("有描述")
                    }
                    Image(systemName: taskSourceSymbol(task.source))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                        .help(task.sourceTitle)
                        .accessibilityLabel(Text(task.sourceTitle))
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        taskTitle(task).lineLimit(2).panelArrowPointer()
                        Text(task.sourceTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !task.notes.isEmpty {
                            PanelWebLink.text(task.displayNotes)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let dueAt = task.dueAt, task.source != .local || dueAt < Calendar.autoupdatingCurrent.startOfDay(for: now) {
                    dueLabel(dueAt, completed: task.isCompleted)
                        .font(.caption.monospacedDigit())
                        .fixedSize()
                }
                navigationButton(
                    accessibilityLabel: "查看待办详情：\(task.title)", target: .detail(task.id), hover: hover,
                    handSelected: selected && handInput.state == .ready
                ) {
                    page = .task(task.id, fromSearch: fromSearch)
                }
            }
            .padding(.vertical, compact ? 1 : 3)
            .frame(minHeight: compact ? nil : 40)
            .frame(height: compact ? compactRowHeight : nil)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(appearance.theme.actionColor.opacity(handInput.state == .ready ? 0.18 : 0.10))
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func taskSourceSymbol(_ source: TaskSource) -> String {
        switch source {
        case .reminders: "list.bullet.circle"
        case .notion: "n.square"
        case .local: "laptopcomputer"
        }
    }

    private func navigationButton(
        accessibilityLabel: String, target: FocusTarget, hover: PanelMagnification,
        handSelected: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            PanelActionIcon(symbol: "chevron.right", effect: hover, size: 10)
                .foregroundStyle(handSelected ? appearance.theme.actionColor : .secondary)
                .scaleEffect(handSelected && useMagnification && !reduceMotion ? 1.24 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .help(accessibilityLabel)
        .focused($focus, equals: target)
    }

    private func taskTitle(_ task: BoardTask) -> Text {
        PanelWebLink.text(task.displayTitle)
            .font(.callout.weight(.semibold))
            .strikethrough(task.isCompleted)
            .foregroundColor(task.isCompleted ? .secondary : .primary)
    }

    @ViewBuilder
    private func dueLabel(_ date: Date, completed: Bool) -> some View {
        let calendar = Calendar.autoupdatingCurrent
        if !completed && date < calendar.startOfDay(for: now) {
            Text("逾期")
                .fontWeight(.medium)
                .foregroundStyle(appearance.colorScheme == .light
                    ? Color(red: 0.60, green: 0.27, blue: 0.05)
                    : Color(red: 1, green: 0.74, blue: 0.47))
        } else if calendar.isDate(date, inSameDayAs: now) {
            Text(date, format: .dateTime.hour().minute()).foregroundStyle(.secondary)
        } else {
            Text(date, format: .dateTime.month().day()).foregroundStyle(.secondary)
        }
    }

    private var briefPane: some View {
        VStack(spacing: 10) {
            pageHeader("简报") { returnToTasks() }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if let document = briefSource.document {
                            if let title = document.title {
                                PanelWebLink.text(WebLinkText.inline(title)).font(.title3.weight(.semibold))
                                    .accessibilityAddTraits(.isHeader)
                            }
                            briefMetadata
                            ForEach(document.sections) { section in
                                briefSectionRow(section)
                                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                                    .id(section.id)
                            }
                        } else {
                            Text(briefSource.status.message).foregroundStyle(.secondary)
                        }
                    }
                }
                .onChange(of: expandedBriefIndexSection) { previous, current in
                    if let current { proxy.scrollTo(current, anchor: .top) }
                    else if let previous { proxy.scrollTo(previous) }
                }
                .task(id: revealBrief) {
                    guard let id = revealBrief else { return }
                    if briefSource.document?.readingPosition(for: id) != nil {
                        proxy.scrollTo(id, anchor: expandedBriefIndexSection == id ? .top : .center)
                        focus = .briefIndex(id)
                    }
                    revealBrief = nil
                }
            }
        }
        .padding(12)
    }

    private func taskDetail(_ task: BoardTask, fromSearch: Bool, goBack: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            pageHeader("待办详情", goBack: goBack)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    PanelWebLink.text(task.displayTitle)
                        .font(.title3.weight(.semibold))
                        .panelArrowPointer()
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 8) {
                        Text(task.sourceTitle)
                        if let date = task.dueAt {
                            Text(date, format: .dateTime.month().day().hour().minute())
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    if let url = task.attachmentURL {
                        PanelWebLink.text(for: url)
                    }
                    if !task.notes.isEmpty {
                        PanelWebLink.text(task.displayNotes).panelArrowPointer()
                    } else if task.attachmentURL == nil {
                        Text("没有描述").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            HStack {
                if task.canDeleteLocally {
                    Button("删除", systemImage: "trash", role: .destructive) {
                        deleteTask(task, fromSearch: fromSearch)
                    }
                    .accessibilityLabel("删除本机待办")
                    .help("删除本机待办")
                }
                if let url = task.originalURL {
                    Button("打开原件", systemImage: "arrow.up.right") { NSWorkspace.shared.open(url) }
                }
                if !task.isCompleted && !task.isDemo {
                    let pinned = pinnedTaskKey == resumeKey(for: task)
                    Button(pinned ? "取消固定" : "固定到接着做", systemImage: pinned ? "pin.slash" : "pin") {
                        toggleResumeTask(task)
                    }
                    .controlSize(.small)
                }
                Spacer()
                Button("编辑", systemImage: "pencil") { openEditor(editing: task) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!todoSources.canEdit(task))
            }
        }
        .padding(12)
    }

    private var searchPane: some View {
        let results = searchResults
        return ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 10) {
                pageHeader("查找待办") {
                    page = pageBeforeSearch
                    if case .tasks = page { restoreTaskFocus(.add) }
                }

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("搜索标题、描述或来源", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .panelEditingPointer()
                        .focused($focus, equals: .search)
                        .accessibilityIdentifier("panel-task-search")
                        .onSubmit {
                            if let first = results.first { page = .task(first.id, fromSearch: true) }
                        }
                    if !searchQuery.isEmpty {
                        Button("清除搜索", systemImage: "xmark.circle.fill") {
                            searchQuery = ""
                            focus = .search
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))

                if !results.isEmpty || notice != nil || undo != nil || board.canUndoDeletion {
                    HStack(spacing: 6) {
                        Text("\(results.count) 条待办").monospacedDigit()
                        Spacer()
                        if let notice { Text(notice).lineLimit(1) }
                        completionUndoButton
                        deletionUndoButton
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if results.isEmpty {
                    Text(searchQuery.isEmpty ? "没有可查找的待办" : "没有找到匹配的待办")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ScrollView { taskRows(results, fromSearch: true) }
                }
            }
            .padding(12)
            .task {
                if let id = revealSearchResult, results.contains(where: { $0.id == id }) {
                    proxy.scrollTo(id, anchor: .center)
                    focus = .detail(id)
                } else {
                    focus = .search
                }
                revealSearchResult = nil
            }
            .task(id: gestureSelectionIndex) { scrollToGestureSelection(with: proxy) }
        }
    }

    private var searchResults: [BoardTask] { TaskSearch.matching(visibleTasks, query: searchQuery) }

    private var showsTaskList: Bool {
        switch page {
        case .tasks, .search: true
        default: false
        }
    }

    private var gestureTaskIDs: [UUID] {
        guard handInput.state.isCapturing else { return [] }
        switch page {
        case .tasks:
            if showsCompactTaskList { return compactTasks(capacity: 0).ordered.map(\.id) }
            return TaskGroup.allCases.flatMap { tasks(in: $0).map(\.id) }
        case .search:
            return searchResults.map(\.id)
        default:
            return []
        }
    }

    private var gestureSelectionIndex: Int? {
        gestureSelection.id.flatMap { gestureTaskIDs.firstIndex(of: $0) }
    }

    private func scrollToGestureSelection(with proxy: ScrollViewProxy) {
        guard gestureSelectionIndex != nil, let id = gestureSelection.id else { return }
        proxy.scrollTo(id)
    }

    private func toggleHandInput() {
        guard canUseHandInput else { return }
        if handInput.state.isOn {
            stopHandInput()
            return
        }
        showsHandDiagnostics = true
        handInput.toggle()
    }

    private func stopHandInput() {
        handInput.stop()
        handRepeatPage = nil
        panelWindow.restoreGestureCursor()
    }

    private var handNavigationPage: HandNavigationPage? {
        switch page {
        case .tasks: .tasks
        case .search: .search
        case .brief: .brief
        default: nil
        }
    }

    private func handleHandGesture(_ gesture: HandGesture) {
        if gesture.isRepeat {
            guard let handRepeatPage, handRepeatPage == handNavigationPage else { return }
            handInput.diagnostics?.record(gesture)
        } else {
            handRepeatPage = nil
        }
        guard gesture != .resting, let result = applyHandGesture(gesture) else { return }
        switch result {
        case .applied(let message):
            if case .navigate = gesture { handRepeatPage = handNavigationPage }
            if panelWindow.hideCursorForGesture() { pointer.location = nil }
            handInput.diagnostics?.reportResult(message)
        case .ignored(let message):
            handRepeatPage = nil
            handInput.diagnostics?.reportResult(message)
        }
    }

    private func applyHandGesture(_ gesture: HandGesture) -> HandGestureResult? {
        guard canUseHandInput, taskWriteError == nil else { return .ignored("面板暂时无法操作") }
        if gesture == .ready {
            if showsTaskList { gestureSelection.selectFirstIfNeeded(in: gestureTaskIDs) }
            return nil
        }

        switch page {
        case .tasks, .search:
            let ids = gestureTaskIDs
            guard !ids.isEmpty else { return .ignored("当前没有待办") }
            switch gesture {
            case .navigate(let direction, _):
                gestureSelection.reconcile(in: ids)
                let previousID = gestureSelection.id
                gestureSelection.move(direction, in: ids)
                if previousID == nil { return .applied("已选中第一条") }
                if previousID == gestureSelection.id {
                    return .ignored(direction == .previous ? "已在第一条" : "已在最后一条")
                }
                return .applied(direction == .previous ? "已选中上一条" : "已选中下一条")
            case .pinch:
                gestureSelection.reconcile(in: ids)
                guard let id = gestureSelection.id else { return .ignored("请先选中一条待办") }
                if case .search = page { page = .task(id, fromSearch: true) }
                else { page = .task(id) }
                return .applied("已打开待办")
            case .ready, .resting:
                return nil
            }
        case .task(let id, let fromSearch, let returnPage):
            guard gesture == .pinch else { return .ignored("捏合可返回列表") }
            closeTaskDetail(id, fromSearch: fromSearch, returnPage: returnPage)
            return .applied("已返回列表")
        case .brief(let id, let fromPreview):
            if gesture == .pinch {
                closeBriefDetail(id, fromPreview: fromPreview)
                return .applied("已退出简报正文")
            }
            guard case .navigate(let direction, _) = gesture else { return .ignored("一指或 V 可切换章节") }
            guard let position = briefSource.document?.readingPosition(for: id) else { return .ignored("章节不可用") }
            let chapter = direction == .previous ? position.previousID : position.nextID
            guard let chapter else { return .ignored(direction == .previous ? "已在第一节" : "已在最后一节") }
            showBriefChapter(chapter, fromPreview: fromPreview)
            return .applied(direction == .previous ? "已打开上一节" : "已打开下一节")
        default:
            return .ignored("此页面暂无手势操作")
        }
    }

    private var canOpenSearch: Bool {
        guard isEnabled, !protected, taskWriteError == nil else { return false }
        if case .add = page { return false }
        return true
    }

    private func openSearch() {
        guard canOpenSearch else { return }
        switch page {
        case .search:
            focus = .search
        case .task(_, fromSearch: true, _):
            revealSearchResult = nil
            focus = .search
            page = .search
        default:
            pageBeforeSearch = page
            searchQuery = ""
            revealSearchResult = nil
            focus = .search
            page = .search
        }
    }

    private func closeTaskDetail(_ id: UUID, fromSearch: Bool, returnPage: Page?) {
        if let returnPage {
            page = returnPage
            focus = .resumeTask
        } else if fromSearch {
            revealSearchResult = id
            page = .search
        } else if compact && compactTasksExpanded {
            page = .tasks
            revealTask = id
        } else {
            returnToTasks(focusing: .detail(id))
        }
    }

    private func closeBriefDetail(_ id: String, fromPreview: Bool) {
        let returnID = briefOriginSection ?? id
        briefOriginSection = nil
        guard let document = briefSource.document, document.readingPosition(for: returnID) != nil else {
            if fromPreview { returnToTasks() }
            else { page = .briefs }
            return
        }
        if fromPreview, BriefPreviewLayout.sections(in: document).contains(where: { $0.id == returnID }) {
            briefPreviewExpanded = true
            expandedBriefPreviewSection = returnID
            page = .tasks
        } else {
            expandedBriefIndexSection = returnID
            page = .briefs
        }
        revealBrief = returnID
    }

    private func openBriefIndex() {
        if let expandedBriefPreviewSection {
            expandedBriefIndexSection = expandedBriefPreviewSection
        }
        revealBrief = expandedBriefIndexSection
        page = .briefs
    }

    private func briefDetail(_ id: String, fromPreview: Bool) -> some View {
        let document = briefSource.document
        let position = document?.readingPosition(for: id)
        return VStack(alignment: .leading, spacing: 10) {
            pageHeader("简报正文", backTitle: "返回简报") {
                closeBriefDetail(id, fromPreview: fromPreview)
            }

            if let document, let position {
                let section = document.sections[position.index]
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        PanelWebLink.text(WebLinkText.inline(section.title ?? document.title ?? "简报正文"))
                            .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        if briefSource.status == .updating {
                            Text(briefSource.status.message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        briefChangePreview(for: section.id)
                        BriefBrowserButton(section: section)
                            .controlSize(.small)
                        BriefReader(bodyContent: section.body)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(section.id)
                if position.count > 1 {
                    Divider()
                    briefChapterControls(position, fromPreview: fromPreview)
                }
            } else {
                Text(document == nil ? briefSource.status.message : "这个章节已更新。")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(12)
    }

    private func briefChapterControls(_ position: BriefDocument.ReadingPosition, fromPreview: Bool) -> some View {
        HStack {
            Button("上一节", systemImage: "chevron.left") {
                showBriefChapter(position.previousID, fromPreview: fromPreview)
            }
            .keyboardShortcut("[")
            .disabled(position.previousID == nil)
            Spacer(minLength: 6)
            Text("\(position.index + 1) / \(position.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityLabel("第 \(position.index + 1) 节，共 \(position.count) 节")
            Spacer(minLength: 6)
            Button("下一节", systemImage: "chevron.right") {
                showBriefChapter(position.nextID, fromPreview: fromPreview)
            }
            .keyboardShortcut("]")
            .disabled(position.nextID == nil)
        }
        .controlSize(.small)
    }

    private func showBriefChapter(_ id: String?, fromPreview: Bool) {
        if let id { page = .brief(id, fromPreview: fromPreview) }
    }

    private func pageHeader(_ title: String, backTitle: String = "返回", goBack: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
                .font(.system(.headline, design: appearance.theme.fontDesign))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(backTitle, systemImage: "chevron.left", action: goBack)
                .keyboardShortcut(.escape, modifiers: [])
        }
    }

    private var editor: some View {
        let unavailable = editingTask == nil ? todoSources.creationUnavailableReason(for: draftDestination) : nil
        return VStack(alignment: .leading, spacing: 8) {
            pageHeader(editingTask == nil ? "新增待办" : "编辑待办") { closeEditor() }
            if editingTask == nil {
                HStack {
                    Picker("保存到", selection: $draftDestination) {
                        ForEach(TodoDestination.allCases) { destination in
                            Text(destination.label)
                                .tag(destination)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(savingTask)
                    .accessibilityIdentifier("task-create-destination")
                    .onChange(of: draftDestination) { formError = nil }
                    Spacer()
                }
                if let unavailable {
                    Text(unavailable).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("待办标题").font(.caption).foregroundStyle(.secondary)
            TextField("待办标题", text: $draftTitle)
                .textFieldStyle(.roundedBorder)
                .panelEditingPointer()
                .focused($focus, equals: .title)
                .onSubmit(saveTask)
                .disabled(savingTask)
                .accessibilityIdentifier("task-title")
            if editingTask.map(todoSources.canEditNotes) ?? true {
                Text("描述（选填）").font(.caption).foregroundStyle(.secondary)
                if editingTask == nil, draftDestination == .notion, unavailable == nil, todoSources.notionFields?.notes == nil {
                    Text("要保存描述，请先在 Notion 设置中映射「描述」字段。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                TextEditor(text: $draftNotes)
                    .font(.body)
                    .panelEditingPointer()
                    .focused($focus, equals: .notes)
                    .disabled(savingTask)
                    .accessibilityLabel("描述（选填）")
            } else {
                Text("在 Notion 来源设置中映射「描述」字段后，即可在这里编辑。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            if let formError {
                Text(formError).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button(savingTask ? "保存中…" : editingTask == nil ? "添加待办" : "保存修改", action: saveTask)
                    .buttonStyle(.borderedProminent)
                    .disabled(savingTask || unavailable != nil)
            }
        }
        .padding(12)
        .task { focus = .title }
    }

    private func openEditor() {
        openEditor(editing: nil)
    }

    private func openEditor(editing task: BoardTask?) {
        guard !protected else { return }
        pageBeforeEditor = page
        editingTask = task
        draftTitle = task?.title ?? ""
        draftNotes = task?.notes ?? ""
        draftDestination = todoSources.defaultTodoDestination
        formError = nil
        page = .add
    }

    private func openSources() {
        guard !protected else { return }
        settingsSection = todoSources.notionConfiguration == nil && todoSources.reminderListID != nil ? .reminders : .notion
        openSettings()
    }

    private func openBriefSourceSettings() {
        guard !protected else { return }
        settingsSection = .brief
        openSettings()
    }

    private func closeEditor() {
        guard !savingTask else { return }
        draftTitle = ""
        draftNotes = ""
        editingTask = nil
        page = pageBeforeEditor
        if case .tasks = page { restoreTaskFocus(.add) }
    }

    private func saveTask() {
        guard !protected, !savingTask else { return }
        if let editingTask {
            saveEdits(to: editingTask)
            return
        }
        let destination = draftDestination
        guard todoSources.canCreate(in: destination) else { return }
        if destination != .local {
            createTask(in: destination)
            return
        }
        var nextBoard = board
        guard let id = nextBoard.add(title: draftTitle, notes: draftNotes, now: now) else {
            formError = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "请输入待办标题。"
                : "标题最多 120 字，描述最多 1200 字。"
            focus = .title
            return
        }
        guard saveLocalBoard(nextBoard, fromEditor: true) else { return }
        finishTaskCreation(id: id, destination: .local)
    }

    private func createTask(in destination: TodoDestination) {
        let draft = TodoUpdate(title: draftTitle, notes: draftNotes)
        guard let title = draft.title, draft.isValid else {
            formError = "标题必填且最多 120 字，描述最多 1200 字。"
            focus = .title
            return
        }
        let notes = draft.notes ?? ""
        if destination == .notion, !notes.isEmpty, todoSources.notionFields?.notes == nil {
            formError = "请先在 Notion 设置中映射「描述」字段，或清空本次描述。"
            focus = .notes
            return
        }
        savingTask = true
        formError = nil
        Task { @MainActor in
            defer { savingTask = false }
            do {
                let task = try await todoSources.create(in: destination, title: title, notes: notes)
                finishTaskCreation(id: task.id, destination: destination)
            } catch {
                formError = error.localizedDescription
            }
        }
    }

    private func finishTaskCreation(id: UUID, destination: TodoDestination) {
        draftTitle = ""
        draftNotes = ""
        formError = nil
        undo = nil
        notice = destination == .local ? "已添加待办" : "已添加到\(destination.label)"
        if compact && destination != .local { compactTasksExpanded = true }
        if showsCompactTaskList {
            returnToTasks(focusing: taskFocus(for: id))
        } else {
            page = .tasks
            revealTask = id
        }
    }

    private func saveEdits(to task: BoardTask) {
        let changes = TodoUpdate(
            title: draftTitle == task.title ? nil : draftTitle,
            notes: draftNotes == task.notes || !todoSources.canEditNotes(task) ? nil : draftNotes
        )
        guard !changes.isEmpty else { closeEditor(); return }
        guard changes.isValid else {
            formError = "标题必填且最多 120 字，描述最多 1200 字。"
            return
        }
        if task.importedID == nil {
            var nextBoard = board
            guard nextBoard.edit(changes, for: task.id), saveLocalBoard(nextBoard, fromEditor: true) else { return }
            closeEditor()
            return
        }
        savingTask = true
        formError = nil
        Task { @MainActor in
            do {
                try await todoSources.update(task, changes: changes)
                savingTask = false
                closeEditor()
            } catch {
                savingTask = false
                formError = (error as? LocalizedError)?.errorDescription ?? "暂时无法保存，请重试。"
            }
        }
    }

    private func returnToTasks(focusing target: FocusTarget = .showBriefs) {
        page = .tasks
        restoreTaskFocus(target)
    }

    private func restoreTaskFocus(_ target: FocusTarget) {
        Task { @MainActor in
            await Task.yield()
            guard case .tasks = page, !protected else { return }
            focus = target == .showBriefs && !briefPreviewExpanded && briefSource.document == nil ? .add : target
        }
    }

    private func taskFocus(for id: UUID) -> FocusTarget {
        .task(id)
    }

    private func setCompleted(_ completed: Bool, task: BoardTask) {
        guard !protected, completed != task.isCompleted else { return }
        if task.importedID != nil {
            Task { @MainActor in
                do {
                    try await todoSources.update(task, changes: TodoUpdate(isCompleted: completed))
                    if completed && pinnedTaskKey == resumeKey(for: task) { pinnedTaskKey = "" }
                    notice = task.source == .notion ? "已同步到 Notion" : "已同步到提醒事项"
                    undo = task
                } catch {
                    taskWriteError = (error as? LocalizedError)?.errorDescription ?? "暂时无法同步，请重试。"
                }
            }
            return
        }
        var nextBoard = board
        guard nextBoard.setCompleted(completed, for: task.id), saveLocalBoard(nextBoard) else { return }
        if completed && pinnedTaskKey == resumeKey(for: task) { pinnedTaskKey = "" }
        notice = completed ? "已完成待办" : "已恢复待办"
        undo = task
    }

    private func deleteTask(_ task: BoardTask, fromSearch: Bool) {
        guard !protected else { return }
        var nextBoard = board
        guard nextBoard.deleteLocalTask(task.id), saveLocalBoard(nextBoard) else { return }
        if pinnedTaskKey == resumeKey(for: task) { pinnedTaskKey = "" }
        if undo?.id == task.id { undo = nil }
        notice = "已删除待办"
        if fromSearch {
            revealSearchResult = nil
            page = .search
        } else {
            returnToTasks(focusing: .undoDeletion)
        }
    }

    @ViewBuilder
    private var deletionUndoButton: some View {
        if board.canUndoDeletion {
            Button("撤销删除", action: undoDeletion)
                .controlSize(.mini)
                .fixedSize()
                .focused($focus, equals: .undoDeletion)
        }
    }

    private func undoDeletion() {
        guard !protected else { return }
        var nextBoard = board
        guard let id = nextBoard.undoDeletion(), saveLocalBoard(nextBoard) else { return }
        notice = "已恢复待办"
        if case .tasks = page {
            restoreTaskFocus(.detail(id))
        }
    }

    @ViewBuilder
    private var completionUndoButton: some View {
        if let task = undo, task.importedID == nil || todoSources.canUndoCompletion(of: task) {
            Button(undoing ? "撤销中…" : "撤销", action: undoCompletion)
                .controlSize(.mini)
                .disabled(undoing || (task.source == .notion && todoSources.updatingNotion != nil))
        }
    }

    private func undoCompletion() {
        guard !protected, !undoing, let task = undo else { return }
        if task.importedID == nil {
            var nextBoard = board
            guard nextBoard.setCompleted(task.isCompleted, for: task.id), saveLocalBoard(nextBoard) else { return }
            finishUndo(task)
        } else {
            undoing = true
            Task { @MainActor in
                defer { undoing = false }
                do {
                    try await todoSources.undoCompletion(of: task)
                    finishUndo(task)
                } catch {
                    taskWriteError = (error as? LocalizedError)?.errorDescription ?? "暂时无法撤销，请重试。"
                }
            }
        }
    }

    private func finishUndo(_ task: BoardTask) {
        if undo?.id == task.id { undo = nil }
        notice = "已撤销"
        focus = .task(task.id)
    }

    private func saveLocalBoard(_ nextBoard: Board, fromEditor: Bool = false) -> Bool {
        do {
            try saveBoard(nextBoard)
            return true
        } catch {
            if fromEditor { formError = error.localizedDescription }
            else { taskWriteError = error.localizedDescription }
            return false
        }
    }

    private func refreshDate(_ date: Date) {
        now = date
        appearance.refresh(now: date)
        todoSources.tick(now: date)
        briefSource.refreshNow()
    }
}

private struct PanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
