// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation
import Combine

public enum JobKind: String, CaseIterable, Sendable {
    case image = "图片放大"
    case interpolation = "视频补帧"
    case videoUpscale = "视频超分"
}

public enum JobPhase: String, Sendable {
    case idle = "空闲"
    case running = "运行中"
    case paused = "已暂停"
    case saving = "保存中"
    case finished = "已完成"
    case failed = "失败"
    case cancelled = "已停止"
}

public struct JobSummary: Equatable, Sendable {
    public var id: UUID?
    public var kind: JobKind?
    public var title: String
    public var phase: JobPhase
    public var progress: Double
    public var message: String
    public var detail: String
    public var isActive: Bool { phase == .running || phase == .paused || phase == .saving }
    public var isPaused: Bool { phase == .paused }

    public static let idle = JobSummary(id: nil, kind: nil, title: "", phase: .idle, progress: 0, message: "", detail: "")
}

public enum JobError: Error, LocalizedError, Equatable {
    case alreadyRunning
    case busySettingsDeferred

    public var errorDescription: String? {
        switch self {
        case .alreadyRunning: return "已有任务在运行，同一时间只能运行一项任务"
        case .busySettingsDeferred: return "任务运行中，设置将在任务结束后生效"
        }
    }
}

/// 单次任务的上下文：暂停门（cooperative gate）、取消、进度与日志回调。
/// 所有方法均可从后台线程调用；回调投递到主线程更新 JobCenter。
public final class JobContext: @unchecked Sendable {
    public let id = UUID()
    public let kind: JobKind
    public let title: String

    private let lock = NSLock()
    private let condition = NSCondition()
    private var paused = false
    private var cancelled = false
    private let onUpdate: @Sendable (JobContext, Double, String, Bool, String) -> Void

    init(id: UUID = UUID(), kind: JobKind, title: String, onUpdate: @escaping @Sendable (JobContext, Double, String, Bool, String) -> Void) {
        self.kind = kind
        self.title = title
        self.onUpdate = onUpdate
    }

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    public var isPaused: Bool {
        lock.lock(); defer { lock.unlock() }
        return paused
    }

    public func throwIfCancelled() throws {
        lock.lock()
        let c = cancelled
        lock.unlock()
        if c { throw CancellationError() }
    }

    func setPaused(_ p: Bool) {
        condition.lock()
        paused = p
        condition.broadcast()
        condition.unlock()
        publish(progressSnapshot(), messageSnapshot(), force: true)
    }

    private var lastProgress: Double = 0
    private var lastMessage: String = ""
    private var lastDetail: String = ""

    private func progressSnapshot() -> Double { lock.lock(); defer { lock.unlock() }; return lastProgress }
    private func messageSnapshot() -> String { lock.lock(); defer { lock.unlock() }; return lastMessage }

    func setCancelled() {
        lock.lock()
        cancelled = true
        lock.unlock()
        condition.lock()
        condition.broadcast()
        condition.unlock()
    }

    /// 暂停门：阻塞当前工作线程直到恢复或取消。在任务块的每个分块/帧之间调用。
    public func checkpoint() throws {
        try throwIfCancelled()
        condition.lock()
        while paused && !cancelled {
            condition.wait()
        }
        let c = cancelled
        condition.unlock()
        if c { throw CancellationError() }
        // 保持亮屏、热节流在 Throttle 内另行调用
    }

    public func report(progress: Double, message: String, detail: String = "") {
        lock.lock()
        lastProgress = progress
        lastMessage = message
        if !detail.isEmpty { lastDetail = detail }
        let d = lastDetail
        lock.unlock()
        publish(progress, message, detail: d)
    }

    private func publish(_ p: Double, _ m: String, detail d: String? = nil, force: Bool = false) {
        condition.lock()
        let isP = paused
        condition.unlock()
        lock.lock()
        let detailText = d ?? lastDetail
        lock.unlock()
        onUpdate(self, p, m, isP, detailText)
    }

    public func log(_ text: String) {
        LogStore.shared.log(text)
        lock.lock()
        lastDetail = String(text.suffix(160))
        let lp = lastProgress
        let lm = lastMessage
        lock.unlock()
        condition.lock()
        let isP = paused
        condition.unlock()
        onUpdate(self, lp, lm, isP, text)
    }
}

/// 全局单任务中心（同一时间只允许一项任务）。对齐上游单任务互斥语义：
/// - 其它工具可导入素材、调参数，开始按钮禁用；
/// - 非任务归属页显示顶部「正在处理 / 已暂停」卡片，点击切回运行页；
/// - 暂停/继续/停止与可抢占的进度与日志更新。
@MainActor
public final class JobCenter: ObservableObject {
    public static let shared = JobCenter()

    @Published public private(set) var summary = JobSummary.idle
    @Published public private(set) var recentLogLines: [String] = []
    @Published public private(set) var bannerMessage: String?

    private var currentContext: JobContext?

    private init() {}

    public func start(kind: JobKind, title: String) throws -> JobContext {
        if summary.isActive {
            throw JobError.alreadyRunning
        }
        let ctx = JobContext(kind: kind, title: title) { [weak self] context, p, msg, paused, detail in
            Task { @MainActor in
                guard let self, self.summary.id == context.id else { return }
                self.summary.progress = min(1.0, max(0.0, p))
                self.summary.message = msg
                self.summary.detail = detail
                if self.summary.phase == .saving {
                    self.summary.phase = .running
                } else {
                    self.summary.phase = paused ? .paused : .running
                }
            }
        }
        currentContext = ctx
        summary = JobSummary(id: ctx.id, kind: kind, title: title, phase: .running, progress: 0, message: "准备", detail: "")
        recentLogLines = []
        LogStore.shared.log("===== 开始任务 \(title) =====")
        updateKeepAwake()
        return ctx
    }

    public func pause() {
        currentContext?.setPaused(true)
        summary.phase = .paused
        summary.message = "已暂停"
        updateKeepAwake()
    }

    public func resume() {
        currentContext?.setPaused(false)
        if summary.phase == .paused { summary.phase = .running }
        updateKeepAwake()
    }

    public func cancel() {
        currentContext?.setCancelled()
        currentContext?.setPaused(false)
        LogStore.shared.log("用户请求停止任务")
    }

    public func markSaving(_ message: String = "正在保存") {
        guard summary.isActive else { return }
        summary.phase = .saving
        summary.message = message
    }

    public func finish(message: String = "完成", detail: String = "") {
        guard let id = currentContext?.id, summary.id == id else { return }
        summary.phase = .finished
        summary.progress = 1.0
        summary.message = message
        if !detail.isEmpty { summary.detail = detail }
        LogStore.shared.log("任务完成：\(message) \(detail)")
        currentContext = nil
        updateKeepAwake()
        postLocalNotification(title: "处理完成", body: "\(summary.title)：\(message)")
    }

    public func fail(message: String) {
        guard let id = currentContext?.id, summary.id == id else { return }
        summary.phase = .failed
        summary.message = message
        LogStore.shared.log("任务失败：\(message)")
        currentContext = nil
        updateKeepAwake()
        postLocalNotification(title: "任务未完成", body: message)
    }

    public func endCancelled(message: String = "已停止") {
        guard let id = currentContext?.id, summary.id == id else { return }
        summary.phase = .cancelled
        summary.message = message
        LogStore.shared.log("任务已停止：\(message)")
        currentContext = nil
        updateKeepAwake()
    }

    public func showBanner(_ text: String) {
        bannerMessage = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self.bannerMessage == text { self.bannerMessage = nil }
        }
    }

    private func updateKeepAwake() {
        #if os(iOS)
        let keep = summary.isActive && SettingsStore.shared.keepScreenOn
        Task { @MainActor in UIApplication.shared.isIdleTimerDisabled = keep }
        #endif
    }

    private func postLocalNotification(title: String, body: String) {
        #if os(iOS)
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await center.add(req)
        }
        #endif
    }
}

#if os(iOS)
import UIKit
import UserNotifications
#endif
