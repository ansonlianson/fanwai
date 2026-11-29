import SwiftUI

/// Text-only release notes. The final release owner must match this list to the shipped candidate.
struct WhatsNewSheet: View {
    let onContinue: () -> Void
    let onContact: () -> Void
    private var version: String { SettingsView.version }
    var body: some View {
        ZStack {
            ShopLampHalo()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(version).font(.system(size: 12, weight: .medium)).foregroundStyle(FanwaiPalette.inkSecondary)
                            Text("此次更新").font(.system(size: 28, weight: .semibold)).tracking(-0.4)
                                .accessibilityIdentifier("notice-title")
                        }
                        Spacer(minLength: 16)
                        ShopSheetCloseButton(identifier: "notice-close", action: onContinue)
                    }
                    .padding(.top, 18)

                    GlassNestedCard(cornerMinimum: 22, fillOpacity: 0.17) {
                        VStack(alignment: .leading, spacing: 0) {
                            change("sparkles", "无需体验码，随意使用", "查歌不再填体验码，也不用先配置服务。选好音乐平台就能开始。")
                            rule
                            change("button.programmable", "操作按钮，一按开查", "把「查这首歌」加到操作按钮或小组件，查好后回番外查看。")
                            rule
                            change("square.and.arrow.up", "把故事和关联分享出去", "长按故事选取原文，或在作品卡片、关系图里生成分享图。")
                            rule
                            change("bubble.left", "结果有问题，直接反馈", "点此刻页右上角「···」→「反馈结果」。设置和「联系作者」也搬到了这里。")
                            rule
                            change("checkmark.circle", "收藏可以多选了", "点收藏页右上角「多选」，选好后点垃圾桶，一并移出。")
                            rule
                            change("music.note", "回到原平台听歌", "QQ 音乐、网易云音乐的歌曲、专辑和歌手都有对应入口。")
                            rule
                            change("waveform.path", "查好后，轻轻提醒", "留在 App 里等结果时，完成只轻触一下。")
                        }.padding(.horizontal, 18)
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 16)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button(action: onContact) {
                            Text("联系作者").font(.system(size: 15, weight: .medium))
                                .frame(minWidth: 104, minHeight: 50).padding(.horizontal, 14)
                        }.buttonStyle(.glass).accessibilityIdentifier("notice-contact")
                        Button(action: onContinue) {
                            Text("继续").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(FanwaiPalette.paperInk).frame(maxWidth: .infinity, minHeight: 50)
                        }.buttonStyle(.glassProminent).tint(FanwaiPalette.paperTop).accessibilityIdentifier("notice-continue")
                    }
                }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 6)
            }
        }
        .foregroundStyle(FanwaiPalette.ink).tint(FanwaiPalette.ink).preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.79), .large]).presentationDragIndicator(.visible)
    }
    private var rule: some View { Rectangle().fill(FanwaiPalette.hairline).frame(height: 0.5) }
    private func change(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium))
                .foregroundStyle(FanwaiPalette.inkSecondary).frame(width: 26, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(detail).font(.system(size: 14)).foregroundStyle(FanwaiPalette.inkSecondary).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
    }
}
