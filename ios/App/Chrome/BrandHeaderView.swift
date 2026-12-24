// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI
import ALHCore

/// 青棠 ALH 自有品牌标记（三枚沿对角线升高的圆角方块，呼应本应用自绘图标；不使用上游 AP 商标图形）。
struct BrandMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let u = min(rect.width, rect.height) / 128.0
        var p = Path()
        func sq(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ r: CGFloat) {
            p.addRoundedRect(
                in: CGRect(x: rect.minX + x * u, y: rect.minY + y * u, width: side * u, height: side * u),
                cornerSize: CGSize(width: r * u, height: r * u)
            )
        }
        sq(18, 80, 26, 7)
        sq(46, 52, 32, 8)
        sq(80, 18, 32, 8)
        return p
    }
}

struct BrandMarkView: View {
    var size: CGFloat = 28

    private var cornerRadius: CGFloat { size * 0.24 }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.16, green: 0.17, blue: 0.19), Color(red: 0.05, green: 0.055, blue: 0.065)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

            ZStack {
                RoundedRectangle(cornerRadius: size * 0.04, style: .continuous)
                    .fill(Color(red: 0.16, green: 0.64, blue: 0.47))
                    .frame(width: size * 0.22, height: size * 0.22)
                    .offset(x: -size * 0.26, y: size * 0.24)
                RoundedRectangle(cornerRadius: size * 0.045, style: .continuous)
                    .fill(Color(red: 0.72, green: 0.75, blue: 0.79))
                    .frame(width: size * 0.30, height: size * 0.30)
                RoundedRectangle(cornerRadius: size * 0.06, style: .continuous)
                    .fill(Color.white)
                    .frame(width: size * 0.34, height: size * 0.34)
                    .offset(x: size * 0.24, y: -size * 0.24)
            }
        }
        .frame(width: size, height: size)
    }
}

/// 顶部固定品牌行：左自有品牌标记 + 青棠 ALH。
struct BrandHeaderView: View {
    var body: some View {
        HStack(spacing: 10) {
            BrandMarkView(size: 28)
            Text(AppIdentity.appName)
                .font(.system(size: DesignTokens.brandTitleSize, weight: .bold))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DesignTokens.brandPaddingH)
        .padding(.top, 7)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
