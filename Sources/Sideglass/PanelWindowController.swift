import AppKit
import CoreGraphics
import SwiftUI

enum PanelSize: String {
    case compact
    case half
}

@MainActor
final class PanelWindowController: NSObject, ObservableObject {
    @Published private(set) var mode: PanelSize
    @Published private(set) var isProtected = false
    @Published private(set) var isPanelAvailable = false

    private static let modePreference = "Sideglass.PanelSize"
    private static let placementPreference = "Sideglass.PanelPlacement"
    private let defaults: UserDefaults
    private weak var window: NSWindow?
    private var displayID: String?
    private var placement: PanelPlacement?
    private var titlebarGlass: PanelTitlebarGlass?
    private var titlebarLayoutObservation: NSKeyValueObservation?
    private var privacyCover: PanelPrivacyCover?
    private var gestureCursorRestore: Task<Void, Never>?
    private var isPositioning = false
    private var isSessionInactive = false
    private var areDisplaysAsleep = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = defaults.string(forKey: Self.modePreference).flatMap(PanelSize.init(rawValue:)) ?? .compact
        if let data = defaults.data(forKey: Self.placementPreference),
           let saved = try? JSONDecoder().decode(PanelPlacement.self, from: data), saved.isValid {
            placement = saved
        }
        super.init()

        let notifications = NotificationCenter.default
        notifications.addObserver(
            self,
            selector: #selector(displaysChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        notifications.addObserver(
            self,
            selector: #selector(windowDisplayChanged),
            name: NSWindow.didChangeScreenNotification,
            object: nil
        )
        notifications.addObserver(self, selector: #selector(windowClosed), name: NSWindow.willCloseNotification, object: nil)
        notifications.addObserver(self, selector: #selector(windowVisibilityChanged), name: NSWindow.didMiniaturizeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(windowVisibilityChanged), name: NSWindow.didDeminiaturizeNotification, object: nil)

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sessionDeactivated), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionActivated), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displaysSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displaysWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    func attach(to window: NSWindow, solidSurface: Bool) {
        guard self.window !== window else { return }

        titlebarLayoutObservation?.invalidate()
        titlebarGlass?.removeFromSuperview()
        titlebarGlass = nil
        privacyCover?.removeFromSuperview()
        privacyCover = nil
        self.window = window
        isPanelAvailable = !window.isMiniaturized
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isOpaque = false
        window.backgroundColor = .clear
        updateTitlebar(in: window, solidSurface: solidSurface)
        titlebarLayoutObservation = window.observe(\.contentLayoutRect) { [weak self] window, _ in
            Task { @MainActor [weak self, weak window] in
                if let window { self?.layoutTitlebar(in: window) }
            }
        }

        displayID = displayID ?? placement?.displayID
        let selected = selectedDisplay
        if displayID != nil && selected == nil {
            protect()
        } else if isProtected {
            installPrivacyCover()
        }
        guard let screen = selected ?? defaultDisplay(for: window) else { return }
        if displayID == nil { displayID = identifier(of: screen) }
        position(on: screen)
    }

    func updateTitlebar(in window: NSWindow, solidSurface: Bool) {
        guard self.window === window, let content = window.contentView else { return }

        let glass = titlebarGlass ?? PanelTitlebarGlass()
        if glass.superview !== content {
            glass.autoresizingMask = [.width, content.isFlipped ? .maxYMargin : .minYMargin]
            content.addSubview(glass, positioned: .above, relativeTo: nil)
            titlebarGlass = glass
        }
        glass.isHidden = solidSurface
        let transparent = !solidSurface
        if window.titlebarAppearsTransparent != transparent {
            window.titlebarAppearsTransparent = transparent
        }
        layoutTitlebar(in: window)
    }

    private func layoutTitlebar(in window: NSWindow) {
        guard self.window === window, let content = window.contentView, let titlebarGlass else { return }

        let bounds = content.bounds
        let body = content.convert(window.contentLayoutRect, from: nil)
        let inset = content.isFlipped ? body.minY - bounds.minY : bounds.maxY - body.maxY
        let height = min(max(inset, 0), bounds.height)
        let frame = NSRect(
            x: bounds.minX,
            y: content.isFlipped ? bounds.minY : bounds.maxY - height,
            width: bounds.width,
            height: height
        )
        if titlebarGlass.frame != frame { titlebarGlass.frame = frame }
    }

    func setMode(_ mode: PanelSize) {
        guard self.mode != mode else { return }

        self.mode = mode
        defaults.set(mode.rawValue, forKey: Self.modePreference)
        let selected = selectedDisplay
        guard let window, let screen = window.screen ?? selected ?? defaultDisplay(for: window) else { return }
        if displayID != nil && selected == nil {
            protect()
        } else if !isProtected {
            displayID = identifier(of: screen)
        }

        let workArea = screen.visibleFrame
        guard !workArea.isEmpty else { return }
        let resized = liveResizeFrame(for: window.frame, size: modeSize(in: workArea))
        let frame = PanelPlacement.fit(resized, in: workArea, minimum: window.minSize)
        setFrame(frame, on: window)
        if !isProtected, let placement, placement.displayID == nil || placement.displayID == displayID {
            self.placement = PanelPlacement(frame: window.frame, in: workArea, displayID: displayID)
            savePlacement()
        }
    }

    func dock() -> Bool {
        guard !isProtected, let window, let screen = window.screen else { return false }
        let saved = PanelPlacement(frame: window.frame, in: screen.visibleFrame, displayID: identifier(of: screen))
        guard saved.isValid else { return false }

        displayID = saved.displayID
        placement = saved
        savePlacement()
        return true
    }

    func reveal() {
        guard isProtected, canReveal, let screen = window?.screen else { return }

        displayID = identifier(of: screen)
        isProtected = false
        privacyCover?.removeFromSuperview()
        privacyCover = nil
    }

    func hideCursorForGesture() -> Bool {
        guard let window, window.isVisible, !isProtected, NSEvent.pressedMouseButtons == 0,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
        else { return false }

        NSCursor.setHiddenUntilMouseMoves(true)
        gestureCursorRestore?.cancel()
        gestureCursorRestore = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1200)) }
            catch { return }
            self?.restoreGestureCursor()
        }
        return true
    }

    func restoreGestureCursor() {
        guard let gestureCursorRestore else { return }
        gestureCursorRestore.cancel()
        self.gestureCursorRestore = nil
        NSCursor.setHiddenUntilMouseMoves(false)
    }

    private func defaultDisplay(for window: NSWindow) -> NSScreen? {
        window.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private var selectedDisplay: NSScreen? {
        connectedDisplay(displayID)
    }

    private func connectedDisplay(_ displayID: String?) -> NSScreen? {
        guard let displayID else { return nil }
        return NSScreen.screens.first { identifier(of: $0) == displayID }
    }

    private var canReveal: Bool {
        !isSessionInactive && !areDisplaysAsleep
    }

    private func identifier(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let displayUUID = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, displayUUID) as String
    }

    private func savePlacement() {
        guard let placement, let data = try? JSONEncoder().encode(placement) else { return }
        defaults.set(data, forKey: Self.placementPreference)
    }

    private func position(on screen: NSScreen) {
        guard let window else { return }

        let workArea = screen.visibleFrame
        guard !workArea.isEmpty else { return }
        if let placement {
            setFrame(placement.frame(in: workArea, minimum: window.minSize), on: window)
        } else {
            let size = PanelPlacement.fittedSize(modeSize(in: workArea), in: workArea, minimum: window.minSize)
            setFrame(centeredFrame(in: workArea, size: size), on: window)
        }
    }

    private func modeSize(in workArea: NSRect) -> NSSize {
        let margin = min(12, workArea.width / 8, workArea.height / 8)
        let compact = mode == .compact
        let width = min(compact ? 480 : 560, workArea.width - 2 * margin)
        let height = min(
            max(compact ? 510 : 620, (workArea.height / (compact ? 3 : 2)).rounded(.down)),
            workArea.height - 2 * margin
        )
        return NSSize(width: width, height: height)
    }

    private func centeredFrame(in workArea: NSRect, size: NSSize) -> NSRect {
        NSRect(
            x: workArea.midX - size.width / 2,
            y: workArea.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private func liveResizeFrame(for frame: NSRect, size: NSSize) -> NSRect {
        NSRect(
            x: frame.minX,
            y: frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    private func setFrame(_ frame: NSRect, on window: NSWindow) {
        guard window.frame != frame else { return }

        isPositioning = true
        defer { isPositioning = false }
        window.setFrame(frame, display: true, animate: false)
    }

    private func protect() {
        installPrivacyCover()
        isProtected = true
    }

    private func installPrivacyCover() {
        guard let content = window?.contentView else { return }

        let cover = privacyCover ?? PanelPrivacyCover { [weak self] in self?.reveal() }
        cover.revealButton.isEnabled = canReveal
        if cover.superview !== content {
            cover.frame = content.bounds
            content.addSubview(cover, positioned: .above, relativeTo: nil)
            cover.displayIfNeeded()
        }
        privacyCover = cover
    }

    @objc private func displaysChanged(_ notification: Notification) {
        guard let window else { return }

        if let selectedDisplay {
            if window.screen.flatMap(identifier(of:)) == displayID, !selectedDisplay.visibleFrame.isEmpty {
                let fittedFrame = PanelPlacement.fit(window.frame, in: selectedDisplay.visibleFrame, minimum: window.minSize)
                setFrame(fittedFrame, on: window)
            } else if isProtected {
                position(on: selectedDisplay)
            }
        } else if displayID != nil {
            // The cover is installed synchronously before any relocation we control.
            protect()
            let current = connectedDisplay(window.screen.flatMap(identifier(of:)))
            if let fallback = current ?? defaultDisplay(for: window) {
                position(on: fallback)
            }
        }
    }

    @objc private func windowDisplayChanged(_ notification: Notification) {
        guard !isPositioning, let panel = window, notification.object as? NSWindow === panel,
              let screen = panel.screen else { return }

        if displayID != nil && selectedDisplay == nil {
            protect()
        } else if !isProtected {
            displayID = identifier(of: screen)
        }
    }

    @objc private func windowClosed(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        isPanelAvailable = false
        titlebarLayoutObservation?.invalidate()
        titlebarLayoutObservation = nil
        titlebarGlass?.removeFromSuperview()
        titlebarGlass = nil
        privacyCover?.removeFromSuperview()
        privacyCover = nil
        self.window = nil
    }

    @objc private func windowVisibilityChanged(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        isPanelAvailable = !window.isMiniaturized
    }

    @objc private func sessionDeactivated(_ notification: Notification) {
        isSessionInactive = true
        protect()
    }

    @objc private func sessionActivated(_ notification: Notification) {
        isSessionInactive = false
        privacyCover?.revealButton.isEnabled = canReveal
    }

    @objc private func displaysSlept(_ notification: Notification) {
        areDisplaysAsleep = true
        protect()
    }

    @objc private func displaysWoke(_ notification: Notification) {
        areDisplaysAsleep = false
        privacyCover?.revealButton.isEnabled = canReveal
    }
}

private final class PanelTitlebarGlass: NSVisualEffectView {
    init() {
        super.init(frame: .zero)
        material = .titlebar
        blendingMode = .behindWindow
        state = .followsWindowActiveState
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PanelTitlebarGlass is created in code.")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class PanelPrivacyCover: NSView {
    let revealButton = NSButton()
    private let onReveal: () -> Void

    override var isOpaque: Bool { true }

    init(onReveal: @escaping () -> Void) {
        self.onReveal = onReveal
        super.init(frame: .zero)

        autoresizingMask = [.width, .height]
        let title = NSTextField(labelWithString: "内容已隐藏")
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.isSelectable = true
        revealButton.title = "显示内容"
        revealButton.bezelStyle = .rounded
        revealButton.target = self
        revealButton.action = #selector(reveal)

        let stack = NSStackView(views: [title, revealButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PanelPrivacyCover is created in code.")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.withAlphaComponent(1).setFill()
        dirtyRect.fill()
    }

    @objc private func reveal() {
        onReveal()
    }
}

struct PanelWindowReader: NSViewRepresentable {
    let controller: PanelWindowController
    var solidSurface = false
    var keepsArrowPointer = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeNSView(context: Context) -> WindowProbe {
        let probe = WindowProbe()
        updateNSView(probe, context: context)
        return probe
    }

    func updateNSView(_ view: WindowProbe, context: Context) {
        view.controller = controller
        view.solidSurface = solidSurface || reduceTransparency
        view.keepsArrowPointer = keepsArrowPointer
        if let window = view.window {
            controller.updateTitlebar(in: window, solidSurface: view.solidSurface)
        }
    }

    final class WindowProbe: NSView {
        weak var controller: PanelWindowController?
        var solidSurface = false
        var keepsArrowPointer = false {
            didSet {
                if oldValue != keepsArrowPointer { updateLegacyCursorRects() }
            }
        }
        private var suspendedCursorRects = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateLegacyCursorRects()
            guard let window else { return }
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                controller?.attach(to: window, solidSurface: solidSurface)
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow { restoreCursorRects() }
            super.viewWillMove(toWindow: newWindow)
        }

        private func updateLegacyCursorRects() {
            guard #unavailable(macOS 15.0), let window else { return }

            if keepsArrowPointer {
                guard !suspendedCursorRects, window.areCursorRectsEnabled else { return }
                window.disableCursorRects()
                suspendedCursorRects = true

                let pointer = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if window.isKeyWindow && visibleRect.contains(pointer) {
                    NSCursor.arrow.set()
                }
            } else {
                restoreCursorRects()
            }
        }

        private func restoreCursorRects() {
            guard suspendedCursorRects else { return }
            window?.enableCursorRects()
            suspendedCursorRects = false
        }
    }
}
