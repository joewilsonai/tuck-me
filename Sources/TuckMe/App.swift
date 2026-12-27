import Foundation
import AppKit
import SwiftUI
import TuckMeCore

@main
@MainActor
final class TuckMeApp: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?

    static func main() {
        let app = NSApplication.shared
        let delegate = TuckMeApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isStudioDemo = CommandLine.arguments.contains("--studio-demo")
        let myBundleID = Bundle.main.bundleIdentifier ?? "com.joewilson.tuckme"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: myBundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if !isStudioDemo && !others.isEmpty {
            NSApp.terminate(nil)
            return
        }

        _ = ClipStore.shared
        _ = AmbientChromaSampler.shared
        _ = LaunchAtLoginManager.shared
        if !isStudioDemo {
            ClipboardWatcher.shared.start()
            WiggleDetector.shared.start()
            if CloudEntitlementCheck.hasCloudKitEntitlement {
                NSApp.registerForRemoteNotifications()
            }
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { _ in
                Task { @MainActor in
                    await CloudSyncEngine.shared.fetchChangesNow()
                }
            }
        }
        EdgePanelController.shared.start()
        if !isStudioDemo {
            setupStatusBarMenu()
        }

        #if DEBUG
        if isStudioDemo {
            // Pre-stage first 2 clips in Queue so the Floating Deal & Merge Queue Capsule shines in the studio shot!
            let ids = ClipStore.shared.items.filter { !$0.isSecret && !$0.isPinned }.prefix(2).map(\.id)
            ClipStore.shared.queueIDs = Array(ids)
            TuckPrefs.shared.glassTheme = .airy
            TuckPrefs.shared.glassTintMode = .custom
            TuckPrefs.shared.glassTintHex = "#38BDF8"
            TuckPrefs.shared.glassTintIntensity = 0.24
            EdgePanelController.shared.showDesk(animated: false)
            return
        }
        #endif

        if CommandLine.arguments.contains("--show-desk") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                EdgePanelController.shared.showDesk(animated: false)
            }
        } else if !TuckPrefs.shared.hasCompletedOnboarding && !CommandLine.arguments.contains("--skip-onboarding") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                EdgePanelController.shared.showOnboarding()
            }
        }
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        CloudSyncEngine.shared.handleRemoteNotification(userInfo)
    }

    private func setupStatusBarMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            let img = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Tuck Me")
            img?.isTemplate = true
            btn.image = img
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }
}

extension TuckMeApp: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let openItem = NSMenuItem(title: "Open Spatial Deck", action: #selector(openDesk), keyEquivalent: "v")
        openItem.keyEquivalentModifierMask = [.option]
        openItem.target = self
        menu.addItem(openItem)

        let pinItem = NSMenuItem(
            title: TuckPrefs.shared.isDeskPinnedOpen ? "Unpin Spatial Deck" : "Pin Spatial Deck Open",
            action: #selector(togglePinDesk),
            keyEquivalent: ""
        )
        pinItem.target = self
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let captureItem = NSMenuItem(title: "Unified Capture (Snap · Scroll · OCR · Markup)", action: #selector(runRegion), keyEquivalent: "4")
        captureItem.keyEquivalentModifierMask = AppDistribution.isAppStore ? [.shift, .option] : [.shift, .command]
        captureItem.target = self
        menu.addItem(captureItem)

        let captures: [(String, Selector)] = [
            ("Scrolling Capture…", #selector(runScroll)),
            ("Capture Window…", #selector(runWindow)),
            ("Grab Screen Text (OCR)…", #selector(runOCR)),
            ("Pick Screen Color…", #selector(runColor)),
            ("New Quick Note", #selector(runNote))
        ]
        for (title, sel) in captures {
            let mi = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            mi.target = self
            menu.addItem(mi)
        }

        menu.addItem(.separator())

        let setupItem = NSMenuItem(title: "Setup & Glass Appearance…", action: #selector(openOnboarding), keyEquivalent: ",")
        setupItem.target = self
        menu.addItem(setupItem)

        let syncTitle = "iCloud Sync: \(CloudSyncEngine.shared.status.label)"
        let syncItem = NSMenuItem(title: syncTitle, action: #selector(syncNow), keyEquivalent: "")
        syncItem.target = self
        menu.addItem(syncItem)

        let pauseTitle = TuckPrefs.shared.isPaused ? "Resume Clipboard Watching" : "Pause Clipboard Watching"
        let pauseItem = NSMenuItem(title: pauseTitle, action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        let edgeTitle = TuckPrefs.shared.edgeSide == .right ? "Move Sliver to Left Edge" : "Move Sliver to Right Edge"
        let edgeItem = NSMenuItem(title: edgeTitle, action: #selector(flipEdge), keyEquivalent: "")
        edgeItem.target = self
        menu.addItem(edgeItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Tuck Me", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func openDesk() { EdgePanelController.shared.toggleDesk(fromKeyboard: false) }
    @objc private func togglePinDesk() { EdgePanelController.shared.togglePinDeskOpen() }
    @objc private func runRegion() { CaptureEngine.shared.openUnifiedViewfinder(immediateMode: .none) }
    @objc private func runWindow() { CaptureEngine.shared.captureWindow() }
    @objc private func runScroll() { CaptureEngine.shared.startScrollingCapture() }
    @objc private func runOCR() { CaptureEngine.shared.captureOCRText() }
    @objc private func runColor() { CaptureEngine.shared.captureColor() }
    @objc private func openOnboarding() { EdgePanelController.shared.showOnboarding() }
    @objc private func runNote() {
        _ = ClipStore.shared.createQuickNote()
        EdgePanelController.shared.showDesk(animated: true)
        EdgePanelController.shared.enableKeyFocusForTyping()
    }
    @objc private func syncNow() {
        Task { @MainActor in
            await CloudSyncEngine.shared.fetchChangesNow()
            ClipStore.shared.flashStatus(CloudSyncEngine.shared.status.label)
        }
    }
    @objc private func togglePause() {
        TuckPrefs.shared.isPaused.toggle()
        ClipStore.shared.flashStatus(TuckPrefs.shared.isPaused ? "Watching paused" : "Watching resumed")
    }
    @objc private func flipEdge() {
        EdgePanelController.shared.setEdgeSide(TuckPrefs.shared.edgeSide == .right ? .left : .right)
    }
    @objc private func quitApp() { NSApp.terminate(nil) }
}
