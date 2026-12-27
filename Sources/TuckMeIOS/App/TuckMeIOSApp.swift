import SwiftUI
import UIKit
import TuckMeCore

final class TuckMeIOSAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if CloudEntitlementCheck.hasCloudKitEntitlement {
            application.registerForRemoteNotifications()
        }
        return true
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            CloudSyncEngine.shared.handleRemoteNotification(userInfo)
            completionHandler(.newData)
        }
    }
}

@main
struct TuckMeIOSApp: App {
    @UIApplicationDelegateAdaptor(TuckMeIOSAppDelegate.self) var appDelegate
    @StateObject private var store = IOSClipStore.shared
    @StateObject private var prefs = IOSPrefs.shared
    @StateObject private var cloudSync = CloudSyncEngine.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            SpatialShelfView()
                .preferredColorScheme(prefs.glassTheme.preferredColorScheme)
                .tint(prefs.accentColor)
                .onOpenURL { url in
                    store.handleDeepLink(url)
                }
                .onAppear {
                    #if DEBUG
                    store.seedVisualQADemoIfRequested()
                    #endif
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.reloadFromSharedStore()
                Task { await cloudSync.fetchChangesNow() }
            }
        }
    }
}
