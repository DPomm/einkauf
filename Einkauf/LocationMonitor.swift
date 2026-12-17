import CoreLocation
import Foundation
import UIKit
import UserNotifications

/// Erkennt die Ankunft an einer Filiale und schickt eine Mitteilung,
/// wenn auf der Liste dieses Ladens etwas offen ist.
/// iOS weckt die App dafür auch, wenn sie geschlossen ist.
final class LocationMonitor: NSObject, CLLocationManagerDelegate {
    static let shared = LocationMonitor()

    /// Seit Build 21: läuft bei der Ankunft am Laden, bevor die offenen Artikel gezählt werden
    /// (das Cockpit holt dort Einkaufswünsche aus Todoist). Der Einkauf selbst kennt Todoist nicht.
    /// Bekommt den Laden-Namen; wird nach etwa 8 Sekunden nicht mehr abgewartet.
    static var beforeCount: ((String) async -> Void)?

    private let manager = CLLocationManager()
    private let center = UNUserNotificationCenter.current()
    private let lastNotifiedKey = "lastNotified"

    /// Nach einer Mitteilung für einen Laden ist so lange Ruhe (gegen doppelte Meldungen).
    private let quietPeriod: TimeInterval = 60 * 60

    private override init() {
        super.init()
        manager.delegate = self
    }

    /// Beim App-Start aufrufen. Fragt einmalig nach den Rechten und richtet die Filialen ein.
    func start() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
        case .authorizedAlways:
            registerRegions()
        default:
            break
        }
    }

    private func registerRegions() {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let wanted = Set(StoreLocation.all.map(\.id))
        for region in manager.monitoredRegions where !wanted.contains(region.identifier) {
            manager.stopMonitoring(for: region)
        }
        let existing = Set(manager.monitoredRegions.map(\.identifier))
        for store in StoreLocation.all where !existing.contains(store.id) {
            manager.startMonitoring(for: store.region)
        }
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
        case .authorizedAlways:
            registerRegions()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        guard let store = StoreLocation.with(id: region.identifier) else { return }
        Task { await arrived(at: store) }
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        guard let store = StoreLocation.with(id: region.identifier) else { return }
        Task {
            // Noch nicht gezeigte Mitteilung verwerfen (nur vorbeigefahren)
            // und die Ruhezeit zurücksetzen, damit der nächste echte Besuch meldet.
            let pending = await center.pendingNotificationRequests()
            if pending.contains(where: { $0.identifier == store.id }) {
                center.removePendingNotificationRequests(withIdentifiers: [store.id])
                clearLastNotified(store.shop)
            }
            await left(store)
        }
    }

    // MARK: Ankunft und Abfahrt

    private func arrived(at store: StoreLocation) async {
        guard Self.isShoppingTime(Date()) else { return }
        guard !LiveActivityManager.isRunning else { return }
        if let last = lastNotified(store.shop), Date().timeIntervalSince(last) < quietPeriod { return }

        let reminders = ReminderStore.shared
        guard reminders.isAuthorized else { return }
        await runBeforeCount(store.shop)
        let count = await reminders.openItems(in: store.shop).count
        guard count > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = store.shop
        content.body = count == 1
            ? "1 Artikel offen – tippen zum Starten"
            : "\(count) Artikel offen – tippen zum Starten"
        content.sound = .default
        content.userInfo = ["shop": store.shop]
        content.interruptionLevel = .timeSensitive

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(store.delay, 1), repeats: false)
        let request = UNNotificationRequest(identifier: store.id, content: content, trigger: trigger)
        try? await center.add(request)
        setLastNotified(store.shop, Date().addingTimeInterval(store.delay))
    }

    /// Führt `beforeCount` aus, höchstens etwa 8 Sekunden lang. iOS gibt der im Hintergrund geweckten
    /// App nur wenig Zeit; eine Hintergrund-Aufgabe verlängert sie etwas.
    private func runBeforeCount(_ shop: String) async {
        guard let hook = Self.beforeCount else { return }
        let token = await MainActor.run {
            UIApplication.shared.beginBackgroundTask(withName: "Einkauf-Eingang", expirationHandler: nil)
        }
        // Was zuerst fertig ist (Abholen oder 8 Sekunden), beendet das Warten.
        // Das Abholen darf danach im Hintergrund weiterlaufen, solange iOS die App lässt.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = ResumeOnce(continuation)
            Task { await hook(shop); once.resume() }
            Task { try? await Task.sleep(nanoseconds: 8_000_000_000); once.resume() }
        }
        await MainActor.run {
            if token != .invalid { UIApplication.shared.endBackgroundTask(token) }
        }
    }

    /// Wegfahren: Läuft gerade der Einkauf für diesen Laden, wird die Live-Aktivität beendet.
    @MainActor
    private func left(_ store: StoreLocation) async {
        let controller = ShoppingController.shared
        guard LiveActivityManager.isRunning, controller.selectedShop == store.shop else { return }
        await controller.stopShopping()
    }

    /// Montag bis Samstag, 6 bis 22 Uhr.
    static func isShoppingTime(_ date: Date) -> Bool {
        let calendar = Calendar(identifier: .gregorian)
        let weekday = calendar.component(.weekday, from: date) // 1 = Sonntag
        let hour = calendar.component(.hour, from: date)
        return weekday != 1 && hour >= 6 && hour < 22
    }

    private func lastNotified(_ shop: String) -> Date? {
        let all = UserDefaults.standard.dictionary(forKey: lastNotifiedKey) as? [String: Double] ?? [:]
        return all[shop].map(Date.init(timeIntervalSince1970:))
    }

    private func clearLastNotified(_ shop: String) {
        var all = UserDefaults.standard.dictionary(forKey: lastNotifiedKey) as? [String: Double] ?? [:]
        all[shop] = nil
        UserDefaults.standard.set(all, forKey: lastNotifiedKey)
    }

    private func setLastNotified(_ shop: String, _ date: Date) {
        var all = UserDefaults.standard.dictionary(forKey: lastNotifiedKey) as? [String: Double] ?? [:]
        all[shop] = date.timeIntervalSince1970
        UserDefaults.standard.set(all, forKey: lastNotifiedKey)
    }
}

/// Setzt eine Fortsetzung genau einmal fort, auch wenn zwei Aufgaben gleichzeitig fertig werden (seit Build 21).
private final class ResumeOnce {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resume() {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume()
    }
}
