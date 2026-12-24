// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI

private let dockItemCount = 4

/// 单值夹紧（文件私有，避免污染全局扩展命名空间）。
private func dockClamp<T: Comparable>(_ value: T, _ lower: T, _ upper: T) -> T {
    min(max(value, lower), upper)
}

/// 悬浮胶囊底栏：复刻 flutter_ui/lib/dock.dart 与 dock_glass.dart。
/// - 高 64、内边距 5、左右外边距 14、底边距 12、最大宽 420（由 RootView 负责外边距与最大宽）。
/// - 拖动开始：水平位移 >= 6 且水平主导（dock.dart:170）。
/// - 竖直取消：未进入拖动前 abs(dy) > 11 且 abs(dy) > abs(dx)（dock.dart:165）。
/// - 标签高亮迟滞阈值：拖动中位移偏离当前高亮槽位 > 0.53 才切高亮（dock.dart:47）。
/// - 松手吸附：round(position) 夹紧到 0...3；sliderBounce 开时 spring(0.32, 0.85)，否则 settleCurve。
struct DockView: View {
    let selected: Int
    var glass: Bool = true
    var animationsEnabled: Bool = true
    var sliderBounce: Bool = true
    var activeJobIndex: Int? = nil
    let onSelect: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme

    @State private var position: Double
    @State private var highlight: Int
    @State private var goal: Int
    @State private var pointerActive = false
    @State private var isDragging = false
    @State private var dragCancelled = false
    @State private var originX: CGFloat = 0
    @State private var grip: Double = 0

    private let inset: CGFloat = 5

    init(
        selected: Int,
        glass: Bool = true,
        animationsEnabled: Bool = true,
        sliderBounce: Bool = true,
        activeJobIndex: Int? = nil,
        onSelect: @escaping (Int) -> Void
    ) {
        self.selected = selected
        self.glass = glass
        self.animationsEnabled = animationsEnabled
        self.sliderBounce = sliderBounce
        self.activeJobIndex = activeJobIndex
        self.onSelect = onSelect
        let initial = dockClamp(selected, 0, dockItemCount - 1)
        _position = State(initialValue: Double(initial))
        _highlight = State(initialValue: initial)
        _goal = State(initialValue: initial)
    }

    private var dark: Bool { colorScheme == .dark }

    /// dock.dart:252-254 —— 实色底栏与实色选中胶囊颜色。
    private var barSurface: Color {
        dark
            ? Color(red: 0x22 / 255, green: 0x23 / 255, blue: 0x28 / 255)
            : Color(red: 0xFD / 255, green: 0xFD / 255, blue: 0xFE / 255)
    }

    private var solidPill: Color {
        dark
            ? Color(red: 0x38 / 255, green: 0x3A / 255, blue: 0x40 / 255)
            : Color(red: 0xE8 / 255, green: 0xEA / 255, blue: 0xEE / 255)
    }

    private var secondaryInk: Color {
        glass
            ? (dark
                ? Color(red: 0xE0 / 255, green: 0xE2 / 255, blue: 0xE8 / 255)
                : Color(red: 0x40 / 255, green: 0x42 / 255, blue: 0x4B / 255))
            : Color(.secondaryLabel)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let step = max(1, (width - 2 * inset) / CGFloat(dockItemCount))
            let centerX = inset + (CGFloat(position) + 0.5) * step
            // dock.dart:366-375 —— 未按压时胶囊高 height - 2*inset = 54，宽 step - 2。
            let pillWidth = max(0, step - 2)
            let pillHeight = DesignTokens.bottomBarHeight - 2 * inset

            ZStack(alignment: .topLeading) {
                barBackground

                // 选中胶囊（非交互绘制层）
                Capsule(style: .continuous)
                    .fill(selectionFill)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                glass
                                    ? Color.white.opacity(dark ? 0.20 : 0.72)
                                    : Color.clear,
                                lineWidth: 0.8
                            )
                    )
                    .shadow(color: .black.opacity(glass ? 0.12 : 0.06), radius: 6, x: 0, y: 2)
                    .frame(width: pillWidth, height: pillHeight)
                    .position(x: centerX, y: DesignTokens.bottomBarHeight / 2)

                // 四个固定槽位（视觉层；点击与拖动统一由顶部手势层处理，避免手势冲突）
                HStack(spacing: 0) {
                    ForEach(Array(AppTab.allCases.enumerated()), id: \.element) { index, item in
                        let isHighlighted = highlight == index
                        VStack(spacing: 4.5) {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: item.icon(isSelected: isHighlighted))
                                    .font(.system(size: DesignTokens.dockIconSize, weight: isHighlighted ? .semibold : .regular))
                                    .foregroundStyle(isHighlighted ? DesignTokens.accent : secondaryInk)
                                    .frame(width: 28, height: DesignTokens.dockIconSize)

                                if activeJobIndex == index {
                                    Circle()
                                        .fill(DesignTokens.accent)
                                        .frame(width: 6, height: 6)
                                        .offset(x: 2, y: -2)
                                }
                            }

                            Text(item.rawValue)
                                .font(.system(size: DesignTokens.tabLabelSize, weight: .medium))
                                .foregroundStyle(isHighlighted ? DesignTokens.accent : secondaryInk)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(item.rawValue)
                        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : [.isButton])
                        .accessibilityAction(.default) {
                            onSelect(index)
                        }
                    }
                }
                .padding(.horizontal, inset)
                .frame(width: width, height: DesignTokens.bottomBarHeight)

                // 统一指针层：对应 dock.dart 的 Listener(onPointerDown/Move/Up/Cancel)。
                Color.clear
                    .frame(width: width, height: DesignTokens.bottomBarHeight)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
                    .gesture(dockGesture(step: step))
            }
        }
        .frame(height: DesignTokens.bottomBarHeight)
        .frame(maxWidth: DesignTokens.bottomBarMaxWidth)
        .onChange(of: selected) { _, newValue in
            guard !pointerActive else { return }
            let clamped = dockClamp(newValue, 0, dockItemCount - 1)
            goal = clamped
            animatePosition(Double(clamped), bounce: sliderBounce)
            highlight = clamped
        }
    }

    @ViewBuilder
    private var barBackground: some View {
        if glass {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: .white.opacity(dark ? 0.08 : 0.76), location: 0.26),
                                    .init(color: .white.opacity(dark ? 0.10 : 0.72), location: 0.63),
                                    .init(color: .white.opacity(dark ? 0.06 : 0.58), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .opacity(dark ? 1.0 : 0.35)
                        )
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    .white.opacity(dark ? 0.28 : 0.9),
                                    .white.opacity(dark ? 0.10 : 0.35),
                                    .black.opacity(dark ? 0.25 : 0.06)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .shadow(color: .black.opacity(0.14), radius: 24, x: 0, y: 8)
        } else {
            Capsule(style: .continuous)
                .fill(barSurface)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.black.opacity(dark ? 0.18 : 0.06), lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(0.14), radius: 24, x: 0, y: 8)
        }
    }

    private var selectionFill: Color {
        glass ? (dark ? Color.white.opacity(0.14) : Color.white.opacity(0.82)) : solidPill
    }

    private func slot(_ x: CGFloat, step: CGFloat) -> Double {
        dockClamp(Double((x - inset) / step - 0.5), 0.0, Double(dockItemCount - 1))
    }

    private func dockGesture(step: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if !pointerActive {
                    beginPointer(at: value.startLocation.x, step: step)
                }

                let deltaX = value.location.x - originX
                let deltaY = value.location.y - value.startLocation.y

                if dragCancelled { return }

                if !isDragging {
                    // dock.dart:164-168 —— 竖直占优且超过 11px 取消本次指针手势，吸附回原页。
                    if abs(deltaY) > 11 && abs(deltaY) > abs(deltaX) {
                        dragCancelled = true
                        isDragging = false
                        goal = selected
                        animatePosition(Double(selected), bounce: sliderBounce)
                        highlight = selected
                        return
                    }
                    // dock.dart:169-171 —— 水平位移达到 6px 且水平不弱于竖直才进入胶囊拖动。
                    if abs(deltaX) < 6 || abs(deltaX) < abs(deltaY) { return }
                    isDragging = true
                }

                // dock.dart:172-178 —— 保留按下点相对胶囊中心的偏移 grip，带轻微平滑。
                let raw = (Double(originX) - Double(inset)) / Double(step) - 0.5
                let start = dockClamp(raw, 0.0, Double(dockItemCount - 1)) - grip
                let to = dockClamp(start + Double(deltaX) / Double(step), 0.0, Double(dockItemCount - 1))
                let error = (to - position) * Double(step)
                guard abs(error) >= 0.65 else { return }

                let nextPosition = position + (to - position) * dockClamp(abs(error) / 3.0, 0.0, 1.0)
                withAnimation(nil) {
                    position = nextPosition
                    // dock.dart:45-48 —— 0.53 槽位高亮迟滞，避免标签在边界抖动。
                    if abs(position - Double(highlight)) > 0.53 || !isDragging {
                        highlight = dockClamp(Int(position.rounded()), 0, dockItemCount - 1)
                    }
                }
            }
            .onEnded { _ in
                endPointer()
            }
    }

    private func beginPointer(at x: CGFloat, step: CGFloat) {
        pointerActive = true
        dragCancelled = false
        isDragging = false
        originX = x
        let initial = slot(x, step: step)
        // dock.dart:161-164 —— 记录偏心抓取的 grip，并把胶囊移向按下的槽位。
        grip = initial - initial.rounded()
        let pressed = dockClamp(Int(initial.rounded()), 0, dockItemCount - 1)
        goal = pressed
        animatePosition(Double(pressed), bounce: sliderBounce)
        highlight = dockClamp(Int(position.rounded()), 0, dockItemCount - 1)
    }

    private func endPointer() {
        guard pointerActive else { return }
        pointerActive = false

        // dock.dart:198-203 —— 取消回 selected；拖动按 position.round()；点按按 goal。
        let target = dragCancelled
            ? selected
            : (isDragging ? dockClamp(Int(position.rounded()), 0, dockItemCount - 1) : goal)
        let shouldCommit = !dragCancelled

        isDragging = false
        dragCancelled = false
        goal = target
        animatePosition(Double(target), bounce: sliderBounce)
        highlight = target

        if shouldCommit {
            onSelect(dockClamp(target, 0, dockItemCount - 1))
        }
    }

    private func animatePosition(_ target: Double, bounce: Bool) {
        guard animationsEnabled else {
            withAnimation(nil) { position = target }
            return
        }
        let distance = abs(position - target)
        if distance < 0.001 {
            withAnimation(nil) { position = target }
            return
        }
        if bounce {
            // ui-mapping-spec motion.dockDrag：spring(response 0.32, damping 0.85)。
            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                position = target
            }
        } else {
            // dock.dart:144-147：settleCurve Cubic(.22, .74, .2, 1)，时长 190...280ms。
            let duration = TimeInterval(dockClamp((188 + 32 * distance).rounded(), 190, 280)) / 1000.0
            withAnimation(.timingCurve(0.22, 0.74, 0.2, 1, duration: duration)) {
                position = target
            }
        }
    }
}
