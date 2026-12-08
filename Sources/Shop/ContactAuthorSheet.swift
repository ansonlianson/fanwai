import SwiftUI
import MessageUI

struct ContactAuthorSheet: View {
    /// Supplied only by U31's future public-ID contract. Never derive from auth or private installation IDs.
    var publicUsageID: String? = nil
    @State private var access = TrialAccess.shared
    private var usageID: String? { publicUsageID ?? access.publicUsageID }
    var onClose: () -> Void
    @State private var includeUsage = false
    @State private var copied = false
    @State private var composing = false
    @State private var mailUnavailable = false
    @Environment(\.openURL) private var openURL
    private var bodyText: String {
        "你好 anson，\n\n\n\n番外 " + SettingsView.version
        + (includeUsage ? usageID.map { "\n使用编号：" + $0 } ?? "" : "")
    }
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
                                Toggle("附上使用编号", isOn: $includeUsage).tint(FanwaiPalette.cobalt)
                                    .accessibilityIdentifier("contact-usage")
                                if includeUsage {
                                    HStack(spacing: 8) {
                                        Text(publicUsageID).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                        Spacer()
                                        Button {
                                            UIPasteboard.general.string = publicUsageID
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        } label: {
                                            Image(systemName: "doc.on.doc").font(.system(size: 12)).foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("复制使用编号")
                                    }
                                }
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
                            Label(copied ? "已复制" : "复制网址", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 15, weight: .medium)).frame(minHeight: 50).padding(.horizontal, 14)
                        }.buttonStyle(.glass).tint(copied ? FanwaiPalette.pine : FanwaiPalette.ink)
                            .accessibilityIdentifier("contact-copy")
                        Button {
                            openURL(URL(string: "https://fanwai.xyz/support")!)
                        } label: {
                            Label("打开支持页", systemImage: "safari").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(FanwaiPalette.paperInk).frame(maxWidth: .infinity, minHeight: 50)
                        }.buttonStyle(.glassProminent).tint(FanwaiPalette.paperTop).accessibilityIdentifier("contact-mail")
                    }
                }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 6)
            }
        }
        .foregroundStyle(FanwaiPalette.ink).tint(FanwaiPalette.ink).preferredColorScheme(.dark)
        .presentationDetents([.fraction(usageID == nil ? 0.58 : 0.67), .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $composing) { AuthorMailComposer(body: bodyText) }
        .confirmationDialog("这台设备还没设置系统邮箱", isPresented: $mailUnavailable, titleVisibility: .visible) {
            Button("复制邮箱", action: copy)
            Button("打开邮箱 App") {
                var parts = URLComponents(); parts.scheme = "mailto"; parts.path = FanwaiPalette.email
                parts.queryItems = [.init(name: "subject", value: "聊聊番外"), .init(name: "body", value: bodyText)]
                if let url = parts.url { openURL(url) }
            }
            Button("取消", role: .cancel) {}
        }
    }
    private func copy() { UIPasteboard.general.string = "https://fanwai.xyz/support"; withAnimation(.snappy(duration: 0.24)) { copied = true } }
}

private struct AuthorMailComposer: UIViewControllerRepresentable {
    let body: String
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }
    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let composer = MFMailComposeViewController()
        composer.setToRecipients([FanwaiPalette.email]); composer.setSubject("聊聊番外")
        composer.setMessageBody(body, isHTML: false); composer.mailComposeDelegate = context.coordinator
        return composer
    }
    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}
    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let finish: () -> Void
        init(finish: @escaping () -> Void) { self.finish = finish }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) { finish() }
    }
}
