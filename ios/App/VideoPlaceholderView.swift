// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import SwiftUI

struct VideoPlaceholderView: View {
    let title: String
    let note: String
    var body: some View {
        ScrollView {
            VStack(spacing: DesignTokens.cardSpacing) {
                VStack(spacing: 10) {
                    Image(systemName: "video.badge.plus")
                        .font(.system(size: DesignTokens.importIconSize))
                        .frame(width: DesignTokens.importIconCircle, height: DesignTokens.importIconCircle)
                        .background(DesignTokens.accentSoft, in: Circle())
                    Text("选择视频").font(.headline)
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .cardStyle()
            }
            .padding(.horizontal, DesignTokens.pagePadding)
            .padding(.bottom, 102)
        }
    }
}
