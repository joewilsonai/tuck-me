import Foundation
import AppKit
import SwiftUI
import Carbon

// MARK: - Spatial Edge & Wiggle Modes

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

// MARK: - Transparent Floating Panels (Zero Box-in-a-Box!)

final class TuckEdgePanel: NSPanel {
    var allowKeyFocus: Bool = false

    override var canBecomeKey: Bool { allowKeyFocus }
    override var canBecomeMain: Bool { false }
}

final class WiggleCursorPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Spatial Edge Panel, Global Hotkeys (⌥V + ⇧⌘4) & Onboarding Orchestrator

@MainActor
final class EdgePanelController: ObservableObject {
    static let shared = EdgePanelController()

    @Published var mode: EdgeMode = .handle
    @Published var panelSize: CGSize = CGSize(width: 24, height: 118)
    @Published var lastTransitionWasKeyboard: Bool = false
    @Published var revealToken: Int = 0
    @Published var isHoveringPanel: Bool = false
    @Published var isSettingsPresented: Bool = false
    @Published var isSearchFocused: Bool = false
    @Published var isSearchExpanded: Bool = false
    @Published var isCaptureBarExpanded: Bool = false
    @Published var isDropTargeted: Bool = false
    @Published var isDraggingOut: Bool = false
    @Published var edgeProximity: CGFloat = 0 // 0..1 magnetic anticipation as cursor nears the screen edge!

    @Published var wiggleMode: WigglePillMode = .hidden
    @Published var isHoveringWigglePill: Bool = false

    private var edgePanel: TuckEdgePanel?
    private var edgeHost: NSHostingView<EdgeRootView>?

    private var wigglePanel: WiggleCursorPanel?
    private var wiggleHost: NSHostingView<WigglePillView>?
    private var wiggleShownAt: TimeInterval = 0

    private var onboardingPanel: NSPanel?

    private var currentScreen: NSScreen?
    private var peekDismissWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var shrinkPanelWork: DispatchWorkItem?
    private var wiggleDismissWork: DispatchWorkItem?
    private var mouseMonitorTimer: Timer?
    private var edgeBumpStart: TimeInterval?

    private var hotKeyOptionV: EventHotKeyRef?
    private var hotKeyShiftCmd4: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?

    // Spatial canvas dimensions (transparent NSPanel hosting detached floating Liquid Glass artifacts!)
    private let handleCanvasSize = NSSize(width: 26, height: 120)
    private let peekCanvasSize = NSSize(width: 396, height: 162)
    private let deskCanvasWidth: CGFloat = 392
    private let edgeInset: CGFloat = 10

    func start() {
        setupEdgePanel()
        setupWigglePanel()
        installHotKeyHandler()
        registerOptionVHotKey()
        applyShiftCmd4Takeover(TuckPrefs.shared.takeOverShiftCmd4, updateSystemPlist: true)
        startMouseEdgeMonitor()
        startKeyAndClickMonitors()
        registerDebugNotifications()

        if TuckPrefs.shared.isDeskPinnedOpen {
            transition(to: .desk, animated: false, fromKeyboard: true)
        } else {
            transition(to: .handle, animated: false, fromKeyboard: true)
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

    // MARK: - Transparent Spatial Panels (Each Card Is Its Own Floating Liquid Glass Tile!)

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
        panel.hasShadow = false // Individual floating Liquid Glass tiles cast their own optical depth!
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let host = NSHostingView(rootView: EdgeRootView())
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: initialFrame.size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        panel.orderFrontRegardless()
        self.edgePanel = panel
        self.edgeHost = host
    }

    private func setupWigglePanel() {
        let size = NSSize(width: 432, height: 112)
        let panel = WiggleCursorPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let host = NSHostingView(rootView: WigglePillView())
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        self.wigglePanel = panel
        self.wiggleHost = host
    }

    // MARK: - First-Run Setup & Appearance Guide

    func showOnboarding() {
        onboardingPanel?.close()
        let size = NSSize(width: 548, height: 560)
        let screen = activeScreen()
        let origin = NSPoint(
            x: screen.visibleFrame.midX - size.width / 2,
            y: screen.visibleFrame.midY - size.height / 2
        )

        let p = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        p.isMovableByWindowBackground = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = OnboardingSheetView { [weak self, weak p] in
            TuckPrefs.shared.hasCompletedOnboarding = true
            p?.close()
            self?.onboardingPanel = nil
            TuckHaptics.tap(.generic)
            self?.showDesk(animated: true)
        } onDismiss: { [weak self, weak p] in
            TuckPrefs.shared.hasCompletedOnboarding = true
            p?.close()
            self?.onboardingPanel = nil
        }
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        p.contentView = host

        onboardingPanel = p
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Public Cross-File Hooks

    func handleNewCapture(item: ClipItem, isBurst: Bool) {
        TuckHaptics.tap(.alignment)
        if mode == .desk {
            return
        }
        if isBurst {
            transition(to: .desk, animated: true, fromKeyboard: false)
            scheduleAutoCollapseIfNeeded(delay: 5.5)
        } else if TuckPrefs.shared.autoPeekOnCopy {
            transition(to: .peek, animated: true, fromKeyboard: false)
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
            // Emil Kowalski's hard rule: keyboard shortcut (⌥V) is instantaneous (0ms)!
            transition(to: .desk, animated: !fromKeyboard, fromKeyboard: fromKeyboard)
            if fromKeyboard {
                enableKeyFocusForTyping(activateApp: false)
            }
        }
    }

    func showDesk(animated: Bool = true) {
        transition(to: .desk, animated: animated, fromKeyboard: false)
    }

    func collapseToHandle(animated: Bool = true) {
        guard !TuckPrefs.shared.isDeskPinnedOpen else { return }
        ClipStore.shared.editingID = nil
        isSettingsPresented = false
        isSearchFocused = false
        isSearchExpanded = false
        isCaptureBarExpanded = false
        edgePanel?.allowKeyFocus = false
        edgePanel?.resignKey()
        transition(to: .handle, animated: animated, fromKeyboard: !animated)
    }

    func hideForCapture() {
        hideWigglePill()
        edgePanel?.orderOut(nil)
    }

    func restorePanelVisibility() {
        edgePanel?.orderFrontRegardless()
    }

    func setEdgeSide(_ side: EdgeSide) {
        TuckPrefs.shared.edgeSide = side
        transition(to: mode, animated: true, fromKeyboard: false)
    }

    func togglePinDeskOpen() {
        TuckPrefs.shared.isDeskPinnedOpen.toggle()
        TuckHaptics.tap(.alignment)
        if TuckPrefs.shared.isDeskPinnedOpen {
            collapseWork?.cancel()
            transition(to: .desk, animated: true, fromKeyboard: false)
            ClipStore.shared.flashStatus("Spatial Deck pinned open")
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
        TuckHaptics.tap(.alignment)
        wiggleMode = .dragDrop
        presentWigglePill(size: NSSize(width: 244, height: 84), near: point, autoHideDelay: 5.5)
        if mode != .desk {
            transition(to: .desk, animated: true, fromKeyboard: false)
            scheduleAutoCollapseIfNeeded(delay: 4.8)
        }
    }

    func showSelectionWigglePill(for item: ClipItem, near point: NSPoint) {
        TuckHaptics.tap(.alignment)
        wiggleMode = .selectionActions(item)
        presentWigglePill(size: NSSize(width: 444, height: 112), near: point, autoHideDelay: 6.5)
    }

    func showQuickSummonPill(near point: NSPoint) {
        TuckHaptics.tap(.alignment)
        wiggleMode = .quickSummon
        presentWigglePill(size: NSSize(width: 432, height: 96), near: point, autoHideDelay: 5.5)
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

        var x = point.x - size.width * 0.5
        var y = point.y + 18
        if y + size.height > vis.maxY - 12 {
            y = point.y - size.height - 18
        }
        x = min(max(vis.minX + 10, x), vis.maxX - size.width - 10)
        y = min(max(vis.minY + 10, y), vis.maxY - size.height - 10)

        wiggleShownAt = ProcessInfo.processInfo.systemUptime

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
            wiggleHost?.frame = NSRect(origin: .zero, size: size)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            panel.setFrame(NSRect(origin: NSPoint(x: x, y: y - 8), size: size), display: true)
            wiggleHost?.frame = NSRect(origin: .zero, size: size)
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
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

    // MARK: - Spatial Hover & Liquid Glass Morph Choreography

    func handleDragOutBegan() {
        isDraggingOut = true
        collapseWork?.cancel()
        peekDismissWork?.cancel()
    }

    func handleDragOutEnded(succeeded: Bool) {
        isDraggingOut = false
        if succeeded {
            TuckHaptics.tap(.generic)
            ClipStore.shared.flashStatus("Dropped!")
            if !TuckPrefs.shared.isDeskPinnedOpen {
                collapseToHandle(animated: true)
            }
        } else {
            // Cancelled drag — keep deck calmly open and resume normal hover auto-collapse
            scheduleAutoCollapseIfNeeded(delay: 1.4)
        }
    }

    func panelHoverChanged(_ hovering: Bool) {
        isHoveringPanel = hovering
        if hovering {
            peekDismissWork?.cancel()
            collapseWork?.cancel()
            if mode == .handle {
                TuckHaptics.tap(.alignment)
                transition(to: .desk, animated: true, fromKeyboard: false)
            }
        } else {
            guard !isDraggingOut else { return }
            if mode == .peek {
                schedulePeekDismiss(overrideDelay: 1.0)
            } else if mode == .desk {
                scheduleAutoCollapseIfNeeded(delay: 0.65)
            }
        }
    }

    func transition(to next: EdgeMode, animated: Bool, fromKeyboard: Bool = false) {
        peekDismissWork?.cancel()
        collapseWork?.cancel()
        shrinkPanelWork?.cancel()

        guard let panel = edgePanel else { return }
        let screen = activeScreen()
        let frame = targetFrame(for: next, on: screen)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let shouldAnimate = animated && !reduceMotion && !fromKeyboard

        lastTransitionWasKeyboard = fromKeyboard

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }

        if next == .handle {
            // Smooth fast collapse inside SwiftUI first, then shrink transparent hit-canvas!
            if shouldAnimate {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.94)) {
                    mode = .handle
                }
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.mode == .handle, let p = self.edgePanel else { return }
                    let f = self.targetFrame(for: .handle, on: self.activeScreen())
                    self.panelSize = f.size
                    p.setFrame(f, display: true)
                    self.edgeHost?.frame = NSRect(origin: .zero, size: f.size)
                }
                shrinkPanelWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.19, execute: work)
            } else {
                mode = .handle
                panelSize = frame.size
                panel.setFrame(frame, display: true)
                edgeHost?.frame = NSRect(origin: .zero, size: frame.size)
            }
        } else {
            // Expand transparent canvas immediately (invisible!), then fire liquid spring choreography!
            panelSize = frame.size
            panel.setFrame(frame, display: true)
            edgeHost?.frame = NSRect(origin: .zero, size: frame.size)

            if shouldAnimate {
                revealToken &+= 1
                withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                    mode = next
                }
            } else {
                mode = next
            }
        }
    }

    private func targetFrame(for mode: EdgeMode, on screen: NSScreen) -> NSRect {
        let vis = screen.visibleFrame
        let isRight = TuckPrefs.shared.edgeSide == .right

        switch mode {
        case .handle:
            let x = isRight ? (vis.maxX - handleCanvasSize.width) : vis.minX
            let y = vis.midY - handleCanvasSize.height / 2
            return NSRect(x: x, y: y, width: handleCanvasSize.width, height: handleCanvasSize.height)

        case .peek:
            // Spatially anchored right where the Living Edge Sliver rests (zero clash with Notification Center!)
            let x = isRight ? (vis.maxX - peekCanvasSize.width - 4) : (vis.minX + 4)
            let y = vis.midY - peekCanvasSize.height / 2
            return NSRect(x: x, y: y, width: peekCanvasSize.width, height: peekCanvasSize.height)

        case .desk:
            let h = min(max(560, vis.height - edgeInset * 2), 960)
            let x = isRight ? (vis.maxX - deskCanvasWidth - 4) : (vis.minX + 4)
            let y = vis.midY - h / 2
            return NSRect(x: x, y: y, width: deskCanvasWidth, height: h)
        }
    }

    private func schedulePeekDismiss(overrideDelay: TimeInterval? = nil) {
        peekDismissWork?.cancel()
        let delay = overrideDelay ?? TuckPrefs.shared.peekDuration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.mode == .peek, !self.isHoveringPanel else { return }
            self.transition(to: TuckPrefs.shared.isDeskPinnedOpen ? .desk : .handle, animated: true, fromKeyboard: false)
        }
        peekDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func scheduleAutoCollapseIfNeeded(delay: TimeInterval) {
        collapseWork?.cancel()
        guard !TuckPrefs.shared.isDeskPinnedOpen,
              !isDraggingOut,
              ClipStore.shared.editingID == nil,
              !isSettingsPresented,
              !isSearchFocused,
              !isDropTargeted else { return }

        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.mode == .desk,
                  !self.isHoveringPanel,
                  !self.isDraggingOut,
                  !TuckPrefs.shared.isDeskPinnedOpen,
                  ClipStore.shared.editingID == nil,
                  !self.isSettingsPresented,
                  !self.isSearchFocused,
                  !self.isDropTargeted else { return }

            if let ep = self.edgePanel, ep.frame.insetBy(dx: -16, dy: -16).contains(NSEvent.mouseLocation) {
                return
            }
            self.collapseToHandle(animated: true)
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Lightweight Edge-Bump, Magnetic Anticipation & Multi-Monitor Tracking

    private func startMouseEdgeMonitor() {
        mouseMonitorTimer?.invalidate()
        mouseMonitorTimer = Timer.scheduledTimer(withTimeInterval: 0.10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickMouseMonitor() }
        }
    }

    private func tickMouseMonitor() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? activeScreen()
        let isDragging = (NSEvent.pressedMouseButtons & 1) != 0

        if wiggleMode != .hidden, !isHoveringWigglePill {
            let age = ProcessInfo.processInfo.systemUptime - wiggleShownAt
            if age > 0.9, let wp = wigglePanel {
                let expanded = wp.frame.insetBy(dx: -240, dy: -240)
                if !expanded.contains(mouse) {
                    hideWigglePill()
                }
            }
        }

        if mode == .handle, let panel = edgePanel {
            let desired = targetFrame(for: .handle, on: screen)
            if abs(panel.frame.origin.x - desired.origin.x) > 4 || abs(panel.frame.origin.y - desired.origin.y) > 4 {
                panel.setFrame(desired, display: true)
            }
        }

        let vis = screen.visibleFrame
        let yMargin = vis.height * 0.13
        let inVerticalBand = mouse.y >= (vis.minY + yMargin) && mouse.y <= (vis.maxY - yMargin)
        let isRight = TuckPrefs.shared.edgeSide == .right
        let edgeDist = isRight ? max(0, vis.maxX - mouse.x) : max(0, mouse.x - vis.minX)

        // Subtle magnetic anticipation glow as cursor approaches within 110pt of the handle!
        let nextProx: CGFloat = (mode == .handle && inVerticalBand && edgeDist < 110)
            ? max(0, min(1, (110 - edgeDist) / 110))
            : 0
        if abs(nextProx - edgeProximity) > 0.06 {
            edgeProximity = nextProx
        }

        let threshold: CGFloat = isDragging ? 14.0 : 3.5
        if mode == .handle && inVerticalBand && edgeDist <= threshold {
            let now = ProcessInfo.processInfo.systemUptime
            if let start = edgeBumpStart {
                let dwell: TimeInterval = isDragging ? 0.04 : 0.10
                if now - start >= dwell {
                    edgeBumpStart = nil
                    TuckHaptics.tap(.alignment)
                    transition(to: .desk, animated: true, fromKeyboard: false)
                }
            } else {
                edgeBumpStart = now
            }
        } else {
            edgeBumpStart = nil
        }
    }

    // MARK: - Global Carbon Hotkeys (⌥V + Optional ⇧⌘4 Takeover!)

    private func installHotKeyHandler() {
        var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard status == noErr else { return OSStatus(eventNotHandledErr) }
                let ctrl = Unmanaged<EdgePanelController>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    if hkID.id == 1 {
                        ctrl.toggleDesk(fromKeyboard: true)
                    } else if hkID.id == 2 {
                        CaptureEngine.shared.openUnifiedViewfinder(immediateScrollOnRelease: false)
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &hotKeyHandlerRef
        )
    }

    private func registerOptionVHotKey() {
        let id = EventHotKeyID(signature: OSType(0x5455434B), id: 1) // 'TUCK' #1
        RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &hotKeyOptionV)
    }

    func applyShiftCmd4Takeover(_ enabled: Bool, updateSystemPlist: Bool = true) {
        TuckPrefs.shared.takeOverShiftCmd4 = enabled
        if let ref = hotKeyShiftCmd4 {
            UnregisterEventHotKey(ref)
            hotKeyShiftCmd4 = nil
        }
        if updateSystemPlist {
            SystemHotkeyManager.setShiftCmd4Takeover(enabled)
        }
        if enabled {
            // Brief 180ms settle after symbolic hotkey flip so macOS releases ⇧⌘4 cleanly before we claim it
            DispatchQueue.main.asyncAfter(deadline: .now() + (updateSystemPlist ? 0.25 : 0.0)) { [weak self] in
                guard let self, TuckPrefs.shared.takeOverShiftCmd4, self.hotKeyShiftCmd4 == nil else { return }
                let id = EventHotKeyID(signature: OSType(0x5455434B), id: 2) // 'TUCK' #2
                RegisterEventHotKey(
                    UInt32(kVK_ANSI_4),
                    UInt32(shiftKey | cmdKey),
                    id,
                    GetApplicationEventTarget(),
                    0,
                    &self.hotKeyShiftCmd4
                )
            }
        }
    }

    private func startKeyAndClickMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let self else { return ev }
            if self.mode == .desk {
                if ev.keyCode == 53 { // Esc
                    if ClipStore.shared.editingID != nil {
                        ClipStore.shared.editingID = nil
                        return nil
                    }
                    if self.isSearchExpanded {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                            ClipStore.shared.searchText = ""
                            self.isSearchExpanded = false
                            self.isSearchFocused = false
                        }
                        return nil
                    }
                    self.releaseKeyFocus()
                    self.collapseToHandle(animated: false)
                    return nil
                }
                // '/' or ⌘F opens morphing Search lens instantly
                if !self.isSearchFocused && ClipStore.shared.editingID == nil {
                    let isCmdF = ev.modifierFlags.contains(.command) && ev.charactersIgnoringModifiers?.lowercased() == "f"
                    let isSlash = ev.modifierFlags.intersection([.command, .option, .control]).isEmpty && ev.charactersIgnoringModifiers == "/"
                    if isCmdF || isSlash {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            self.isSearchExpanded = true
                            self.isSearchFocused = true
                        }
                        self.enableKeyFocusForTyping()
                        return nil
                    }
                }
                // 1–9 instant paste when not typing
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

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            let loc = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self else { return }
                if self.wiggleMode != .hidden, let wp = self.wigglePanel, !wp.frame.contains(loc) {
                    self.hideWigglePill()
                }
                if self.mode == .desk, !self.isDraggingOut, !TuckPrefs.shared.isDeskPinnedOpen,
                   ClipStore.shared.editingID == nil, !self.isSettingsPresented,
                   let ep = self.edgePanel, !ep.frame.contains(loc) {
                    self.collapseToHandle(animated: true)
                }
            }
        }
    }

    // MARK: - Local QA / Live Visual Verification Hooks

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
                    self.transition(to: .desk, animated: false, fromKeyboard: true)
                case "desk-capture":
                    self.isCaptureBarExpanded = true
                    self.transition(to: .desk, animated: false, fromKeyboard: true)
                case "peek":
                    self.transition(to: .peek, animated: false, fromKeyboard: true)
                case "handle":
                    self.isCaptureBarExpanded = false
                    self.transition(to: .handle, animated: false, fromKeyboard: true)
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
                case "onboarding":
                    self.showOnboarding()
                case "close-onboarding":
                    self.onboardingPanel?.close()
                    self.onboardingPanel = nil
                case "viewfinder":
                    CaptureEngine.shared.openUnifiedViewfinder(immediateScrollOnRelease: false)
                case "close-viewfinder":
                    CaptureEngine.shared.dismissViewfinder()
                    self.restorePanelVisibility()
                case "theme-airy":
                    TuckPrefs.shared.glassTheme = .airy
                case "theme-obsidian":
                    TuckPrefs.shared.glassTheme = .obsidian
                case "theme-adaptive":
                    TuckPrefs.shared.glassTheme = .adaptive
                default:
                    break
                }
            }
        }
    }
}
