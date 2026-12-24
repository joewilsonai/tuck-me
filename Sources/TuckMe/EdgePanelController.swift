import Foundation
import AppKit
import SwiftUI
import Carbon

// MARK: - Edge Strip & Wiggle Cursor Pill Modes

enum EdgeMode: Equatable {
    case handle
    case peek
    case desk
}

enum WigglePillMode: Equatable {
    case hidden
    case dragDrop
    case selectionActions(ClipItem)
    case quickSummon
}

// MARK: - Custom Non-Activating Floating Glass Panel

final class TuckEdgePanel: NSPanel {
    var allowKeyFocus: Bool = false

    override var canBecomeKey: Bool { allowKeyFocus }
    override var canBecomeMain: Bool { false }
}

final class WiggleCursorPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Edge Panel & Wiggle Pill Orchestrator

@MainActor
final class EdgePanelController: ObservableObject {
    static let shared = EdgePanelController()

    @Published var mode: EdgeMode = .handle
    @Published var panelSize: CGSize = CGSize(width: 12, height: 96)
    @Published var isHoveringPanel: Bool = false
    @Published var isSettingsPresented: Bool = false
    @Published var isSearchFocused: Bool = false
    @Published var isDropTargeted: Bool = false

    @Published var wiggleMode: WigglePillMode = .hidden
    @Published var isHoveringWigglePill: Bool = false

    private var edgePanel: TuckEdgePanel?
    private var edgeGlass: NSGlassEffectView?
    private var edgeHost: NSHostingView<EdgeRootView>?

    private var wigglePanel: WiggleCursorPanel?
    private var wiggleGlass: NSGlassEffectView?
    private var wiggleHost: NSHostingView<WigglePillView>?
    private var wiggleAnchorPoint: NSPoint = .zero
    private var wiggleShownAt: TimeInterval = 0

    private var currentScreen: NSScreen?
    private var peekDismissWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var wiggleDismissWork: DispatchWorkItem?
    private var mouseMonitorTimer: Timer?
    private var edgeBumpStart: TimeInterval?

    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?

    // Geometry constants (macOS 26 HIG spacing & proportions)
    private let handleSize = NSSize(width: 12, height: 96)
    private let peekSize = NSSize(width: 372, height: 134)
    private let deskWidth: CGFloat = 368
    private let deskInset: CGFloat = 14

    func start() {
        setupEdgePanel()
        setupWigglePanel()
        registerGlobalOptionVHotKey()
        startMouseEdgeMonitor()
        startKeyAndClickMonitors()
        registerDebugNotifications()

        if TuckPrefs.shared.isDeskPinnedOpen {
            transition(to: .desk, animated: false)
        } else {
            transition(to: .handle, animated: false)
        }
    }

    func activeScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let hit = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            currentScreen = hit
            return hit
        }
        return currentScreen ?? NSScreen.main ?? NSScreen.screens.first!
    }

    // MARK: - Setup Panels (Native macOS 26 NSGlassEffectView)

    private func setupEdgePanel() {
        let screen = activeScreen()
        let initialFrame = targetFrame(for: .handle, on: screen)
        let panel = TuckEdgePanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let container = NSView(frame: NSRect(origin: .zero, size: initialFrame.size))
        container.autoresizingMask = [.width, .height]

        let glass = NSGlassEffectView(frame: container.bounds)
        glass.style = .regular
        glass.cornerRadius = 6
        glass.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            glass.topAnchor.constraint(equalTo: container.topAnchor),
            glass.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let host = NSHostingView(rootView: EdgeRootView())
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.contentView = host
        panel.contentView = container

        panel.orderFrontRegardless()
        self.edgePanel = panel
        self.edgeGlass = glass
        self.edgeHost = host
    }

    private func setupWigglePanel() {
        let size = NSSize(width: 240, height: 68)
        let panel = WiggleCursorPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.autoresizingMask = [.width, .height]

        let glass = NSGlassEffectView(frame: container.bounds)
        glass.style = .regular
        glass.cornerRadius = 18
        glass.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            glass.topAnchor.constraint(equalTo: container.topAnchor),
            glass.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let host = NSHostingView(rootView: WigglePillView())
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.contentView = host
        panel.contentView = container

        self.wigglePanel = panel
        self.wiggleGlass = glass
        self.wiggleHost = host
    }

    // MARK: - Public Cross-File Hooks

    func handleNewCapture(item: ClipItem, isBurst: Bool) {
        if mode == .desk {
            // Already open; keep it open smoothly
            return
        }
        if isBurst {
            // 2+ rapid copies -> Gather Burst opens full Living Desk so Deal/Merge Queue is right there!
            transition(to: .desk, animated: true)
            scheduleAutoCollapseIfNeeded(delay: 5.0)
        } else if TuckPrefs.shared.autoPeekOnCopy {
            transition(to: .peek, animated: true)
            schedulePeekDismiss()
        }
    }

    func toggleDesk(fromKeyboard: Bool) {
        if mode == .desk {
            if TuckPrefs.shared.isDeskPinnedOpen {
                TuckPrefs.shared.isDeskPinnedOpen = false
            }
            collapseToHandle(animated: !fromKeyboard)
        } else {
            // Emil Kowalski rule: zero animation on keyboard-initiated toggle (⌥V) for instant feel!
            transition(to: .desk, animated: !fromKeyboard)
            if fromKeyboard {
                // Allow 1-9 quick paste and Esc dismissal immediately
                enableKeyFocusForTyping(activateApp: false)
            }
        }
    }

    func showDesk(animated: Bool = true) {
        transition(to: .desk, animated: animated)
    }

    func collapseToHandle(animated: Bool = true) {
        guard !TuckPrefs.shared.isDeskPinnedOpen else { return }
        ClipStore.shared.editingID = nil
        isSettingsPresented = false
        isSearchFocused = false
        edgePanel?.allowKeyFocus = false
        edgePanel?.resignKey()
        transition(to: .handle, animated: animated)
    }

    func hideForCapture() {
        hideWigglePill()
        edgePanel?.orderOut(nil)
        // Restore handle quietly after interactive capture completes or cancels
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self else { return }
            if self.mode == .handle {
                self.edgePanel?.orderFrontRegardless()
            }
        }
    }

    func restorePanelVisibility() {
        edgePanel?.orderFrontRegardless()
    }

    func setEdgeSide(_ side: EdgeSide) {
        TuckPrefs.shared.edgeSide = side
        transition(to: mode, animated: true)
    }

    func togglePinDeskOpen() {
        TuckPrefs.shared.isDeskPinnedOpen.toggle()
        if TuckPrefs.shared.isDeskPinnedOpen {
            collapseWork?.cancel()
            transition(to: .desk, animated: true)
            ClipStore.shared.flashStatus("Living Desk pinned open")
        } else {
            ClipStore.shared.flashStatus("Auto-tuck enabled")
            scheduleAutoCollapseIfNeeded(delay: 1.4)
        }
    }

    func enableKeyFocusForTyping(activateApp: Bool = true) {
        guard let panel = edgePanel else { return }
        panel.allowKeyFocus = true
        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func releaseKeyFocus() {
        isSearchFocused = false
        ClipStore.shared.editingID = nil
        edgePanel?.allowKeyFocus = false
        edgePanel?.resignKey()
        if NSApp.isActive, let prev = ClipboardWatcher.shared.lastActiveExternalApp {
            prev.activate(options: [])
        }
    }

    func isPointInsideAnyPanel(_ point: NSPoint) -> Bool {
        if let ep = edgePanel, ep.isVisible, ep.frame.insetBy(dx: -12, dy: -12).contains(point) {
            return true
        }
        if let wp = wigglePanel, wp.isVisible, wp.frame.insetBy(dx: -16, dy: -16).contains(point) {
            return true
        }
        return false
    }

    // MARK: - Wiggle Cursor Pill API (FilePane-Style)

    func showDragWiggleDropPill(near point: NSPoint) {
        wiggleMode = .dragDrop
        presentWigglePill(size: NSSize(width: 212, height: 64), near: point, autoHideDelay: 5.5)
        // Also bloom the edge strip so Joe can drop on the cursor pill OR flick straight to the edge!
        if mode != .desk {
            transition(to: .desk, animated: true)
            scheduleAutoCollapseIfNeeded(delay: 4.5)
        }
    }

    func showSelectionWigglePill(for item: ClipItem, near point: NSPoint) {
        wiggleMode = .selectionActions(item)
        presentWigglePill(size: NSSize(width: 416, height: 96), near: point, autoHideDelay: 6.5)
    }

    func showQuickSummonPill(near point: NSPoint) {
        wiggleMode = .quickSummon
        presentWigglePill(size: NSSize(width: 404, height: 78), near: point, autoHideDelay: 5.5)
    }

    func hideWigglePill() {
        wiggleDismissWork?.cancel()
        wiggleMode = .hidden
        isHoveringWigglePill = false
        wigglePanel?.orderOut(nil)
    }

    func pauseWiggleDismiss(_ hovering: Bool) {
        isHoveringWigglePill = hovering
        if hovering {
            wiggleDismissWork?.cancel()
        } else if wiggleMode != .hidden {
            scheduleWiggleDismiss(delay: 1.8)
        }
    }

    private func presentWigglePill(size: NSSize, near point: NSPoint, autoHideDelay: TimeInterval) {
        guard let panel = wigglePanel else { return }
        let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? activeScreen()
        let vis = screen.visibleFrame

        // Position slightly above & to the right of cursor, clamped cleanly inside visibleFrame
        var x = point.x - size.width * 0.5
        var y = point.y + 22
        if y + size.height > vis.maxY - 12 {
            y = point.y - size.height - 22
        }
        x = min(max(vis.minX + 12, x), vis.maxX - size.width - 12)
        y = min(max(vis.minY + 12, y), vis.maxY - size.height - 12)

        wiggleAnchorPoint = point
        wiggleShownAt = ProcessInfo.processInfo.systemUptime
        wiggleGlass?.cornerRadius = 18

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
            wiggleHost?.frame = wiggleGlass?.bounds ?? NSRect(origin: .zero, size: size)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            // Never animate from scale(0) — start subtle offset + opacity fade in
            panel.setFrame(NSRect(origin: NSPoint(x: x, y: y - 6), size: size), display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
            wiggleHost?.frame = wiggleGlass?.bounds ?? NSRect(origin: .zero, size: size)
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
                panel.animator().setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
            }
        }
        scheduleWiggleDismiss(delay: autoHideDelay)
    }

    private func scheduleWiggleDismiss(delay: TimeInterval) {
        wiggleDismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isHoveringWigglePill else { return }
            self.hideWigglePill()
        }
        wiggleDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Hover & Transition Choreography

    func panelHoverChanged(_ hovering: Bool) {
        isHoveringPanel = hovering
        if hovering {
            peekDismissWork?.cancel()
            collapseWork?.cancel()
            if mode == .handle {
                transition(to: .desk, animated: true)
            }
        } else {
            if mode == .peek {
                schedulePeekDismiss(overrideDelay: 1.0)
            } else if mode == .desk {
                scheduleAutoCollapseIfNeeded(delay: 0.65)
            }
        }
    }

    func transition(to next: EdgeMode, animated: Bool) {
        peekDismissWork?.cancel()
        collapseWork?.cancel()

        guard let panel = edgePanel else { return }
        let screen = activeScreen()
        let frame = targetFrame(for: next, on: screen)
        mode = next
        panelSize = frame.size

        let targetRadius: CGFloat
        switch next {
        case .handle: targetRadius = 6
        case .peek: targetRadius = 18
        case .desk: targetRadius = 22
        }
        edgeGlass?.cornerRadius = targetRadius

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !animated || reduceMotion {
            panel.setFrame(frame, display: true)
            panel.contentView?.layoutSubtreeIfNeeded()
            edgeHost?.frame = edgeGlass?.bounds ?? NSRect(origin: .zero, size: frame.size)
        } else {
            // Exits slightly faster than enters (Apple / Emil Kowalski motion discipline)
            let dur: TimeInterval = (next == .handle) ? 0.18 : 0.24
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = dur
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(frame, display: true)
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.edgePanel?.contentView?.layoutSubtreeIfNeeded()
                    self.edgeHost?.frame = self.edgeGlass?.bounds ?? NSRect(origin: .zero, size: frame.size)
                }
            }
        }
    }

    private func targetFrame(for mode: EdgeMode, on screen: NSScreen) -> NSRect {
        let vis = screen.visibleFrame
        let isRight = TuckPrefs.shared.edgeSide == .right

        switch mode {
        case .handle:
            let x = isRight ? (vis.maxX - handleSize.width - 2) : (vis.minX + 2)
            let y = vis.midY - handleSize.height / 2
            return NSRect(x: x, y: y, width: handleSize.width, height: handleSize.height)

        case .peek:
            // Anchor vertically right where the Edge Handle lives -> spatial continuity & zero clash with Notification Center!
            let x = isRight ? (vis.maxX - peekSize.width - deskInset) : (vis.minX + deskInset)
            let y = vis.midY - peekSize.height / 2
            return NSRect(x: x, y: y, width: peekSize.width, height: peekSize.height)

        case .desk:
            let h = min(max(520, vis.height - deskInset * 2), 920)
            let x = isRight ? (vis.maxX - deskWidth - deskInset) : (vis.minX + deskInset)
            let y = vis.midY - h / 2
            return NSRect(x: x, y: y, width: deskWidth, height: h)
        }
    }

    private func schedulePeekDismiss(overrideDelay: TimeInterval? = nil) {
        peekDismissWork?.cancel()
        let delay = overrideDelay ?? TuckPrefs.shared.peekDuration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.mode == .peek, !self.isHoveringPanel else { return }
            self.transition(to: TuckPrefs.shared.isDeskPinnedOpen ? .desk : .handle, animated: true)
        }
        peekDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scheduleAutoCollapseIfNeeded(delay: TimeInterval) {
        collapseWork?.cancel()
        guard !TuckPrefs.shared.isDeskPinnedOpen,
              ClipStore.shared.editingID == nil,
              !isSettingsPresented,
              !isSearchFocused,
              !isDropTargeted else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.mode == .desk,
                  !self.isHoveringPanel,
                  !TuckPrefs.shared.isDeskPinnedOpen,
                  ClipStore.shared.editingID == nil,
                  !self.isSettingsPresented,
                  !self.isSearchFocused,
                  !self.isDropTargeted else { return }

            // Double-check cursor really is outside panel bounds
            if let ep = self.edgePanel, ep.frame.insetBy(dx: -16, dy: -16).contains(NSEvent.mouseLocation) {
                return
            }
            self.collapseToHandle(animated: true)
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Lightweight Edge-Bump & Multi-Monitor Tracking

    private func startMouseEdgeMonitor() {
        mouseMonitorTimer?.invalidate()
        mouseMonitorTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickMouseMonitor() }
        }
    }

    private func tickMouseMonitor() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? activeScreen()
        let isDragging = (NSEvent.pressedMouseButtons & 1) != 0

        // 1. Auto-hide Wiggle Pill if cursor moves far away (> 280pt) after brief grace period
        if wiggleMode != .hidden, !isHoveringWigglePill {
            let age = ProcessInfo.processInfo.systemUptime - wiggleShownAt
            if age > 0.9, let wp = wigglePanel {
                let expanded = wp.frame.insetBy(dx: -240, dy: -240)
                if !expanded.contains(mouse) {
                    hideWigglePill()
                }
            }
        }

        // 2. Keep Handle hugging whichever monitor currently holds the cursor
        if mode == .handle, let panel = edgePanel {
            let desired = targetFrame(for: .handle, on: screen)
            if abs(panel.frame.origin.x - desired.origin.x) > 4 || abs(panel.frame.origin.y - desired.origin.y) > 4 {
                panel.setFrame(desired, display: true)
            }
        }

        // 3. Edge-Bump detection (middle 72% vertical band avoids corners & Notification Center!)
        let vis = screen.visibleFrame
        let yMargin = vis.height * 0.14
        let inVerticalBand = mouse.y >= (vis.minY + yMargin) && mouse.y <= (vis.maxY - yMargin)
        let isRight = TuckPrefs.shared.edgeSide == .right
        let edgeDist = isRight ? abs(vis.maxX - mouse.x) : abs(mouse.x - vis.minX)
        let threshold: CGFloat = isDragging ? 14.0 : 3.5

        if mode == .handle && inVerticalBand && edgeDist <= threshold {
            let now = ProcessInfo.processInfo.systemUptime
            if let start = edgeBumpStart {
                // Instant bloom on drag; 110ms dwell on normal pointer so casual overshoots never trigger!
                let dwell: TimeInterval = isDragging ? 0.04 : 0.11
                if now - start >= dwell {
                    edgeBumpStart = nil
                    transition(to: .desk, animated: true)
                }
            } else {
                edgeBumpStart = now
            }
        } else {
            edgeBumpStart = nil
        }
    }

    // MARK: - Global ⌥V Hotkey (Carbon, Zero Delay on ⌘V) & Quick Keys (1-9, Esc)

    private func registerGlobalOptionVHotKey() {
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let ctrl = Unmanaged<EdgePanelController>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    ctrl.toggleDesk(fromKeyboard: true)
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &hotKeyHandlerRef
        )
        let hotKeyID = EventHotKeyID(signature: OSType(0x5455434B), id: 1) // 'TUCK'
        RegisterEventHotKey(
            UInt32(kVK_ANSI_V),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    private func startKeyAndClickMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let self else { return ev }
            if self.mode == .desk {
                // Esc closes desk or stops editing
                if ev.keyCode == 53 {
                    if ClipStore.shared.editingID != nil {
                        ClipStore.shared.editingID = nil
                        return nil
                    }
                    if !ClipStore.shared.searchText.isEmpty {
                        ClipStore.shared.searchText = ""
                        return nil
                    }
                    self.releaseKeyFocus()
                    self.collapseToHandle(animated: false)
                    return nil
                }
                // 1–9 instant paste when NOT typing in search or editing a note
                if !self.isSearchFocused, ClipStore.shared.editingID == nil,
                   ev.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                   let chars = ev.charactersIgnoringModifiers, let num = Int(chars), (1...9).contains(num) {
                    let combined = ClipStore.shared.pinnedItems + ClipStore.shared.liveItems
                    if num - 1 < combined.count {
                        PasteController.shared.pasteItem(combined[num - 1])
                        return nil
                    }
                }
            }
            return ev
        }

        // Clicking outside collapses unpinned Desk or Wiggle Pill cleanly
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            let loc = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self else { return }
                if self.wiggleMode != .hidden, let wp = self.wigglePanel, !wp.frame.contains(loc) {
                    self.hideWigglePill()
                }
                if self.mode == .desk, !TuckPrefs.shared.isDeskPinnedOpen,
                   ClipStore.shared.editingID == nil, !self.isSettingsPresented,
                   let ep = self.edgePanel, !ep.frame.contains(loc) {
                    self.collapseToHandle(animated: true)
                }
            }
        }
    }

    // MARK: - Local QA / Visual Verification Hook

    private func registerDebugNotifications() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.joewilson.tuckme.qa"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let cmd = note.object as? String ?? ""
            Task { @MainActor in
                guard let self else { return }
                switch cmd {
                case "desk":
                    self.transition(to: .desk, animated: false)
                case "peek":
                    self.transition(to: .peek, animated: false)
                case "handle":
                    self.transition(to: .handle, animated: false)
                case "wiggle-selection":
                    if let first = ClipStore.shared.items.first {
                        let s = self.activeScreen().visibleFrame
                        self.showSelectionWigglePill(for: first, near: NSPoint(x: s.midX, y: s.midY))
                    }
                case "wiggle-drop":
                    let s = self.activeScreen().visibleFrame
                    self.showDragWiggleDropPill(near: NSPoint(x: s.midX, y: s.midY))
                case "hide-wiggle":
                    self.hideWigglePill()
                default:
                    break
                }
            }
        }
    }
}
