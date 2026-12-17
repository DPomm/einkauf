import SwiftUI
import UIKit
import UserNotifications

/// Einstieg der App „Cockpit“. Eine spätere Einkauf-App für die Familie
/// bekäme einen eigenen Einstieg mit `EinkaufView()` statt `RootView()`.
@main
struct CockpitApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = ShoppingController.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(controller)
                .environmentObject(TabRouter.shared)
        }
    }
}

/// Startet die Laden-Erkennung, auch wenn iOS die App nur im Hintergrund weckt,
/// und reagiert auf den Tipp auf die Mitteilung.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Seit Build 21: Am Laden zuerst Einkaufswünsche aus Todoist holen, dann die Artikel zählen.
        LocationMonitor.beforeCount = { _ in
            await EinkaufEingang.shared.run(silent: true)
        }
        LocationMonitor.shared.start()
        return true
    }

    /// Tipp auf „Globus – 7 Artikel offen“: Laden wählen und Einkauf starten.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        guard let shop = response.notification.request.content.userInfo["shop"] as? String else { return }
        await MainActor.run { TabRouter.shared.tab = .einkauf }
        await ShoppingController.shared.startShopping(at: shop)
    }

    /// Mitteilung auch zeigen, wenn die App gerade offen ist.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
