import SwiftUI
import UserNotifications

@MainActor
final class Push: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    static weak var model: AppModel?
    private static var pending: (sid: String, ws: String)?
    private static var token = ""

    func application(_ application: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Task { await Push.register() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken t: Data) {
        Push.token = t.map { String(format: "%02x", $0) }.joined()
        Push.report()
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Push.model?.metric("уведомления: \(error.localizedDescription)")
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler: @escaping () -> Void) {
        Courier.finished = completionHandler
        Courier.shared.wakeUp()
    }

    static func attach(_ m: AppModel) {
        guard model !== m else { return }
        model = m
        report()
        if let p = pending { pending = nil; m.openPushed(sid: p.sid, ws: p.ws) }
    }

    private static func report() {
        guard !token.isEmpty, let m = model, let id = UIDevice.current.identifierForVendor?.uuidString else { return }
        let t = token
        Task { _ = try? await m.api.again(forever: true) { try await m.api.post("/api/push", ["device": id, "token": t]) } }
    }

    private static func register() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        if s.authorizationStatus == .authorized || s.authorizationStatus == .provisional { UIApplication.shared.registerForRemoteNotifications() }
    }

    static func allow() async -> Bool {
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        if ok { UIApplication.shared.registerForRemoteNotifications() }
        return ok
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        let sid = n.request.content.userInfo["sid"] as? String ?? ""
        return Push.model?.isOpen(sid) == true ? [] : [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let i = r.notification.request.content.userInfo
        guard let sid = i["sid"] as? String, !sid.isEmpty else { return }
        let ws = i["ws"] as? String ?? ""
        if let m = Push.model { m.openPushed(sid: sid, ws: ws) } else { Push.pending = (sid, ws) }
    }
}
