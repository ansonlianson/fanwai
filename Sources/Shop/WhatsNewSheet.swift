import SwiftUI

/// Release notes for the testers on the external build. 0.5.65 (anson 12-03: 「不需要更新这么多内容了，只总结几个
/// 相比于外部用户组的几个主要更新就行。有必要的可以配图片和说明」): a handful of the main changes since the external
/// group's 0.5.46, each with a picture where one helps. When the external group moves up, write the next sheet against
/// the new `externalBaseline` the same way — the few things a person coming from there will notice.
struct WhatsNewSheet: View {
    struct Change: Identifiable {
        let since: String
        let icon: String
        let title: String
        let detail: String
        /// A picture from the app (ShopPlates/whatsnew), shown above the title.
        var image: String? = nil
        var id: String { title }
    }
    /// The build the external TestFlight group had before 0.5.68: 0.5.65 (86), sent to the external group on 12-04
    /// (0.5.66 and 0.5.67 stayed internal and added nothing to this sheet).
    static let externalBaseline = "0.5.65"
    static let changes: [Change] = [
        .init(since: "0.5.68", icon: "key", title: "查歌服务",
              detail: "可以用自己的 DeepSeek 或 OpenAI 密钥查歌，在「设置 › 查歌服务」里选。",
              image: "service.jpg"),
        .init(since: "0.5.68", icon: "gearshape", title: "设置",
              detail: "设置按查歌、播放、隐私、关于重新排了。",
              image: "settings.jpg"),
        .init(since: "0.5.65", icon: "rectangle.3.group", title: "唱片墙",
              detail: "收藏和搜索合成了一面墙。架子上是正在放和最近放过的唱片，往左滑一张张往回翻；下面挂着你收藏的歌。墙顶往下拉就能搜。",
              image: "wall.jpg"),
        .init(since: "0.5.65", icon: "hand.draw", title: "左右滑动切换",
              detail: "在此刻往左滑到唱片墙，在唱片墙往右滑回此刻，画面跟着手指走。点底部的此刻和唱片墙也一样。"),
        .init(since: "0.5.65", icon: "arrow.turn.down.right", title: "线索",
              detail: "原来的关系图。点正在放的唱片封套打开：一页是一件作品和它连着的作品，点一行往下走，右滑回上一页，下拉收起。走出来的一条路可以做成卡片分享。",
              image: "clue.jpg"),
        .init(since: "0.5.65", icon: "text.alignleft", title: "故事更好读",
              detail: "第一段先讲最出人意料的那件事。外文原话都有中文，带金色点线的点一下能看原文。可以跨段选中，复制或分享。",
              image: "story.jpg"),
        .init(since: "0.5.65", icon: "bolt", title: "查歌更稳",
              detail: "查的时候离开番外、断了网，回来会接着查完；不开梯子也快一些。每人每天的查歌用量有上限，到了会提示，可以直接联系作者。"),
    ]
    static var shown: [Change] { changes.filter { compare($0.since, externalBaseline) > 0 } }
    static func compare(_ a: String, _ b: String) -> Int {
        let x = a.split(separator: ".").compactMap { Int($0) }, y = b.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }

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
                            ForEach(Array(Self.shown.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { rule }
                                change(item)
                            }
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
    private func change(_ item: Change) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let name = item.image {
                if let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "ShopPlates/whatsnew"),
                   let picture = UIImage(contentsOfFile: url.path) {
                Image(uiImage: picture)
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                    .accessibilityHidden(true)
                }
            }
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: item.icon).font(.system(size: 21, weight: .medium))
                    .foregroundStyle(FanwaiPalette.inkSecondary).frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(.system(size: 17, weight: .semibold))
                    Text(item.detail).font(.system(size: 14)).foregroundStyle(FanwaiPalette.inkSecondary).lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
    }
}
