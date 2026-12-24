// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
#if os(iOS)
import UIKit
import UserNotifications
import ALHCore
#endif

public final class NotificationActionHandler: NSObject {
    public static let shared = NotificationActionHandler()

    private let lock = NSLock()
    private var stopHandler: (@Sendable () -> Void)?
    private var didInstallDelegate = false

    private override init() {
        super.init()
    }

    func install(stopHandler: @escaping @Sendable () -> Void) {
        lock.lock()
        self.stopHandler = stopHandler
        lock.unlock()
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        if !didInstallDelegate || center.delegate == nil {
            center.delegate = self
            didInstallDelegate = true
        }
        NotificationSupport.registerProgressCategory(on: center)
        #endif
    }

    func triggerStop() {
        lock.lock()
        let handler = stopHandler
        lock.unlock()
        if let handler {
            handler()
        } else {
            #if os(iOS)
            // Default fallback routes to JobCenter cancel when App did not inject a custom closure.
            Task { @MainActor in JobCenter.shared.cancel() }
            #endif
        }
    }
}

#if os(iOS)
extension NotificationActionHandler: UNUserNotificationCenterDelegate {
    public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                       willPresent notification: UNNotification,
                                       withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let isProgress = notification.request.content.categoryIdentifier == NotificationSupport.categoryIdentifier ||
            notification.request.identifier == NotificationSupport.progressNotificationID
        // Progress updates never make sound or foreground banners; completion notices use banner only (sound via content.sound handled by OS when backgrounded; no extra foreground sound flag).
        completionHandler(isProgress ? [] : [.banner])
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                       didReceive response: UNNotificationResponse,
                                       withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == NotificationSupport.stopActionIdentifier {
            triggerStop()
        }
        completionHandler()
    }
}
#endif

private final class ProgressThrottleBox: @unchecked Sendable {
    let lock = NSLock()
    var lastSentAt: Date?
    var lastPaused: Bool?

    func shouldSend(progress: Double, isPaused: Bool, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        defer {
            lastSentAt = now
            lastPaused = isPaused
        }
        // Immediate on first post, pause-state change, or final completion.
        if lastSentAt == nil || lastPaused != isPaused || progress >= 1.0 { return true }
        if now.timeIntervalSince(lastSentAt!) >= 1.0 { return true }
        return false
    }

    func reset() {
        lock.lock()
        lastSentAt = nil
        lastPaused = nil
        lock.unlock()
    }
}

public enum NotificationSupport {
    public static let categoryIdentifier: String = "ALH_JOB_PROGRESS"
    public static let stopActionIdentifier: String = "ALH_STOP_JOB"
    public static let progressNotificationID: String = "ALH_PROGRESS_ACTIVE"

    private static let throttle = ProgressThrottleBox()

    public static func installDelegate(stopHandler: @escaping @Sendable () -> Void) {
        NotificationActionHandler.shared.install(stopHandler: stopHandler)
    }

    public static func requestAuthorization() async -> Bool {
        #if os(iOS)
        NotificationActionHandler.shared.installIfNeededDefault()
        let center = UNUserNotificationCenter.current()
        registerProgressCategory(on: center)
        do {
            return try await center.requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    public static func authorizationStatus() async -> Bool {
        #if os(iOS)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        #else
        return false
        #endif
    }

    public static func openNotificationSettings() {
        #if os(iOS)
        DispatchQueue.main.async {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        #endif
    }

    public static func showProgress(title: String, progress: Double, message: String, isPaused: Bool) {
        let clamped = max(0.0, min(1.0, progress))
        guard throttle.shouldSend(progress: clamped, isPaused: isPaused) else { return }
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil {
            center.delegate = NotificationActionHandler.shared
        }
        registerProgressCategory(on: center)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message.isEmpty ? "\(Int((clamped * 100).rounded()))%" : message
        content.categoryIdentifier = categoryIdentifier
        content.sound = nil
        content.userInfo = ["progress": clamped, "paused": isPaused]
        let request = UNNotificationRequest(identifier: progressNotificationID, content: content, trigger: nil)
        center.add(request, withCompletionHandler: nil)
        #else
        _ = (title, message)
        #endif
    }

    public static func clearProgress() {
        throttle.reset()
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [progressNotificationID])
        center.removeDeliveredNotifications(withIdentifiers: [progressNotificationID])
        #endif
    }

    public static func scheduleCompletionNotice(title: String, body: String) {
        #if os(iOS)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = UNNotificationSound.default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        #else
        _ = (title, body)
        #endif
    }

    #if os(iOS)
    static func registerProgressCategory(on center: UNUserNotificationCenter) {
        let action = UNNotificationAction(identifier: stopActionIdentifier, title: "停止", options: [])
        let category = UNNotificationCategory(identifier: categoryIdentifier, actions: [action], intentIdentifiers: [], options: [])
        center.getNotificationCategories { existing in
            var categories = existing.filter { $0.identifier != categoryIdentifier }
            categories.insert(category)
            center.setNotificationCategories(categories)
        }
    }
    #endif
}

private extension NotificationActionHandler {
    func installIfNeededDefault() {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = self }
        #endif
    }
}

public final class BackgroundTaskGuard: @unchecked Sendable {
    private let lock = NSLock()
    private let onExpire: () -> Void
    #if os(iOS)
    private var taskID: UIBackgroundTaskIdentifier = .invalid
    #endif

    public init(onExpire: @escaping () -> Void = {}) {
        self.onExpire = onExpire
    }

    private func withLock<R>(_ body: () -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public func begin() {
        withLock {
            #if os(iOS)
            guard taskID == .invalid else { return }
            let id = UIApplication.shared.beginBackgroundTask(withName: "QingTangALH.Job") { [weak self] in
                self?.handleExpiration()
            }
            taskID = id
            #endif
        }
    }

    public func end() {
        withLock {
            #if os(iOS)
            guard taskID != .invalid else { return }
            let id = taskID
            taskID = .invalid
            UIApplication.shared.endBackgroundTask(id)
            #endif
        }
    }

    deinit {
        #if os(iOS)
        if taskID != .invalid {
            UIApplication.shared.endBackgroundTask(taskID)
        }
        #endif
    }

    #if os(iOS)
    private func handleExpiration() {
        onExpire()
        end()
    }
    #endif
}
