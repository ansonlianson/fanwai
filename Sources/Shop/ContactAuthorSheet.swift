import SwiftUI

struct ContactAuthorSheet: View {
    /// Supplied only by U31's future public-ID contract. Never derive from auth or private installation IDs.
    var publicUsageID: String? = nil
    @State private var access = TrialAccess.shared
    private var usageID: String? { publicUsageID ?? access.publicUsageID }
    var onClose: () -> Void
    @State private var includeUsage = false
    @State private var copied = false
    @Environment(\.openURL) private var openURL
    var body: some View {
        ZStack {
            ShopLampHalo()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("联系作者").font(.system(size: 16, weight: .semibold))
                        Spacer()
                        ShopSheetCloseButton(identifier: "contact-close", action: onClose)
                    }.padding(.top, 18)
                    ShopCallingCard(copied: copied, onCopy: copy)
                    if let publicUsageID = usageID {
                        GlassNestedCard(fillOpacity: 0.18) {
                            VStack(alignment: .leading, spacing: 10) {
                                Toggle("显示使用编号", isOn: $includeUsage).tint(FanwaiPalette.cobalt)
                                    .accessibilityIdentifier("contact-usage")
                                if includeUsage { Text(publicUsageID).font(.system(.caption, design: .monospaced)) }
                            }.padding(16)
                        }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 12)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button(action: copy) {
                            Label(copied ? "已复制" : "复制支持链接", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 15, weight: .medium)).frame(minHeight: 50).padding(.horizontal, 14)
                        }.buttonStyle(.glass).tint(copied ? FanwaiPalette.pine : FanwaiPalette.ink)
                            .accessibilityIdentifier("contact-copy")
                        Button {
                            openURL(FanwaiPalette.supportURL)
                        } label: {
                            Label("打开官网支持", systemImage: "safari").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(FanwaiPalette.paperInk).frame(maxWidth: .infinity, minHeight: 50)
                        }.buttonStyle(.glassProminent).tint(FanwaiPalette.paperTop).accessibilityIdentifier("contact-support")
                    }
                }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 6)
            }
        }
        .foregroundStyle(FanwaiPalette.ink).tint(FanwaiPalette.ink).preferredColorScheme(.dark)
        .presentationDetents([.fraction(usageID == nil ? 0.58 : 0.67), .large])
        .presentationDragIndicator(.visible)
    }

    private func copy() {
        UIPasteboard.general.string = FanwaiPalette.supportURL.absoluteString
        withAnimation(.snappy(duration: 0.24)) { copied = true }
    }
}
