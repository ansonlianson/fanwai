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
    /// The build the external TestFlight group has before this one: 0.5.68 (89), sent to 「外部测试」 on 12-08 (0.5.69 and
    /// 0.5.70 builds 90–98 stayed internal). Rewritten for 0.5.70 (99), anson 12-10: 「本次更新也要根据外部人员的版本差去写，
    /// 写的要求和上次说的一样」 — a few main changes since that build, a picture where one helps.
    static let externalBaseline = "0.5.68"
    static let changes: [Change] = [
        .init(since: "0.5.69", icon: "shazam.logo", title: "可以听歌识曲了",
              detail: "在右上角、控制中心或操作按钮点一下，识别外放或身边正在放的歌，认出来就查它的故事。耳机里放的歌识别不了，可以在音乐 App 里复制链接，回来粘贴。",
              image: "recognition.jpg"),
        .init(since: "0.5.70", icon: "rectangle.portrait.on.rectangle.portrait", title: "作品页和此刻一样",
              detail: "从唱片箱点进去的电影、剧集、游戏和书，立在同一个架子上，字和此刻一样大。豆瓣和维基百科在标题旁边，装了豆瓣会直接打开豆瓣 App。",
              image: "work.jpg"),
        .init(since: "0.5.70", icon: "person.text.rectangle", title: "故事里的名字能点开",
              detail: "划了线的人名和作品，点一下能看到故事里怎么说它、它是谁，再去音乐人页、维基百科或豆瓣。"),
        .init(since: "0.5.70", icon: "textformat.size", title: "字号跟着系统",
              detail: "在系统设置里把文字调大或调小，故事页的字跟着变。"),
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
        // The decoded pictures are kept only while the sheet is up (about 12 MB).
        .onDisappear { Self.pictures.removeAll() }
    }
    private var rule: some View { Rectangle().fill(FanwaiPalette.hairline).frame(height: 0.5) }
    /// Read and decoded once (TF 12-05 「卡顿」 on this sheet): every pass of `body` used to read each picture from disk
    /// again, and the first frame that drew it decoded it on the main thread while the sheet was rising.
    private static var pictures: [String: UIImage] = [:]
    private static func picture(_ name: String) -> UIImage? {
        if let ready = pictures[name] { return ready }
        guard let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "ShopPlates/whatsnew"),
              let raw = UIImage(contentsOfFile: url.path) else { return nil }
        let ready = raw.preparingForDisplay() ?? raw
        pictures[name] = ready
        return ready
    }
    private func change(_ item: Change) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let name = item.image, let picture = Self.picture(name) {
                Image(uiImage: picture)
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
                    .accessibilityHidden(true)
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
