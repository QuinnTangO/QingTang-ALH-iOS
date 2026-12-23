// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI

/// 照开源移动版样式抽取的设计令牌，数值对齐 docs/swiftui-component-spec.md 第 1 节。
/// color.accent 精确色值待移动版截图取色回填，回填前用系统蓝占位，不得发布。
enum DesignTokens {
    // 间距与布局
    static let pagePadding: CGFloat = 16
    static let contentMaxWidth: CGFloat = 640
    static let bottomReserve: CGFloat = 102
    static let brandPaddingH: CGFloat = 18
    static let cardSpacing: CGFloat = 12
    static let cardPaddingH: CGFloat = 16
    static let cardPaddingV: CGFloat = 14
    static let rowMinHeight: CGFloat = 44
    static let bottomBarHeight: CGFloat = 64
    static let bottomBarMarginH: CGFloat = 14
    static let bottomBarMarginBottom: CGFloat = 12
    static let bottomBarMaxWidth: CGFloat = 420
    static let dockIconSize: CGFloat = 22
    static let dockSelectionHeight: CGFloat = 52
    static let importListMaxHeight: CGFloat = 215
    static let thumbnailSize: CGFloat = 44
    static let importIconCircle: CGFloat = 64
    static let importIconSize: CGFloat = 28
    static let primaryButtonHeight: CGFloat = 52
    static let progressHeight: CGFloat = 8
    // 圆角
    static let cardRadius: CGFloat = 20
    static let sheetRadius: CGFloat = 28
    static let sheetRowRadius: CGFloat = 16
    static let buttonRadius: CGFloat = 16
    static let thumbnailRadius: CGFloat = 10
    // 字号
    static let brandTitleSize: CGFloat = 23
    static let cardTitleSize: CGFloat = 17
    static let labelSize: CGFloat = 15
    static let segmentedSize: CGFloat = 14
    static let tabLabelSize: CGFloat = 11.5
    static let importHintSize: CGFloat = 13
    static let footerBrandSize: CGFloat = 15
    static let footerLinkSize: CGFloat = 14
    static let launchBrandSize: CGFloat = 13
    // 颜色语义令牌（accent 待取色，系统蓝占位）
    static let accent = Color.blue
    static var accentSoft: Color { accent.opacity(0.12) }
    static let destructive = Color(red: 1.0, green: 0.23, blue: 0.19)
    static let success = Color(red: 0.20, green: 0.78, blue: 0.35)
    static let warning = Color(red: 1.0, green: 0.58, blue: 0.0)
    // 动效
    static let cardExpand = Animation.spring(response: 0.34, dampingFraction: 0.86)
    static let segmentedSlide = Animation.spring(response: 0.30, dampingFraction: 0.85)
    static let dockDrag = Animation.spring(response: 0.32, dampingFraction: 0.85)
}
