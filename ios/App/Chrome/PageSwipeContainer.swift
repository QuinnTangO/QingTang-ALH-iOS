// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI

/// 页面左右滑动切页：对齐 flutter_ui/lib/page_slide.dart。
/// - 仅当 settings.swipePages 为 true 时生效（上游默认关）。
/// - 竖直取消：abs(dy) > 14 且 abs(dy) * 1.7 > abs(dx) 时取消本次横滑（page_slide.dart:97）。
/// - 切页判定：abs(dx) > clamp(width * 0.22, 56, 102)
///   或 (abs(dx) >= 36 且 abs(velocity) > 650 且速度方向与位移方向一致)（page_slide.dart:117-119）。
/// - 方向：向左滑（dx < 0）切到下一页 `index - dx.sign`（page_slide.dart:112-116）。
struct PageSwipeContainer<Content: View>: View {
    let index: Int
    let count: Int
    let isEnabled: Bool
    let animationsEnabled: Bool
    let onSelect: (Int) -> Void
    @ViewBuilder let content: Content

    @State private var startLocation: CGPoint? = nil
    @State private var distanceX: CGFloat = 0
    @State private var dragOffset: CGFloat = 0
    @State private var cancelled = false

    init(
        index: Int,
        count: Int,
        isEnabled: Bool,
        animationsEnabled: Bool,
        onSelect: @escaping (Int) -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.index = index
        self.count = count
        self.isEnabled = isEnabled
        self.animationsEnabled = animationsEnabled
        self.onSelect = onSelect
        self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            content
                .frame(width: width, height: proxy.size.height)
                .offset(x: dragOffset)
                .simultaneousGesture(
                    pageGesture(width: width),
                    including: isEnabled ? .all : .none
                )
        }
        .clipped()
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { resetSwipe() }
        }
    }

    private func pageGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .onChanged { value in
                guard isEnabled else { return }
                if startLocation == nil {
                    startLocation = value.startLocation
                    distanceX = 0
                    cancelled = false
                }
                if cancelled { return }

                let dx = value.translation.width
                let dy = value.translation.height

                // page_slide.dart:95-98 —— 竖向滚动优先时立即取消本次横滑跟踪。
                if abs(dy) > 14 && abs(dy) * 1.7 > abs(dx) {
                    cancelled = true
                    withAnimation(nil) { dragOffset = 0 }
                    return
                }

                // 等水平占优后再跟随手指，避免干扰行内滑杆。
                guard abs(dx) >= 8, abs(dx) > abs(dy) else { return }
                distanceX = dx

                if animationsEnabled {
                    // page_slide.dart:108 —— 与上游一致的阻尼曲线（边缘加大阻尼）。
                    let target = index - (dx < 0 ? -1 : (dx > 0 ? 1 : 0))
                    let edge = target < 0 || target >= count
                    let amount = dx / width
                    let damped = amount / (1 + abs(amount) * (edge ? 20 : 3.4))
                    withAnimation(nil) {
                        dragOffset = damped * width
                    }
                }
            }
            .onEnded { value in
                defer { resetSwipe() }
                guard isEnabled, !cancelled, startLocation != nil else { return }

                let dx = distanceX != 0 ? distanceX : value.translation.width
                // SwiftUI 无直接 velocity 字段，由 predictedEnd 位移差换算速度（约 0.1s 惯性窗口）。
                let velocity = (value.predictedEndTranslation.width - value.translation.width) / 0.1
                let dxSign: CGFloat = dx < 0 ? -1 : (dx > 0 ? 1 : 0)
                let velocitySign: CGFloat = velocity < 0 ? -1 : (velocity > 0 ? 1 : 0)
                let next = index - Int(dxSign)

                // page_slide.dart:117-119 —— 距离阈值与快速甩动阈值。
                let distanceThreshold = min(max(width * 0.22, 56), 102)
                let deliberate = abs(dx) > distanceThreshold
                    || (abs(dx) >= 36 && abs(velocity) > 650 && velocitySign == dxSign)

                if deliberate, next >= 0, next < count {
                    onSelect(next)
                }
            }
    }

    private func resetSwipe() {
        startLocation = nil
        distanceX = 0
        cancelled = false
        if animationsEnabled {
            withAnimation(.timingCurve(0.22, 0.68, 0.24, 1, duration: 0.22)) {
                dragOffset = 0
            }
        } else {
            withAnimation(nil) { dragOffset = 0 }
        }
    }
}
