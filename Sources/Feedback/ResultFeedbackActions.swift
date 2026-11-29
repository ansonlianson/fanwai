import SwiftUI

/// A 30-point native glass control inside a 44-point touch target.
struct ResultFeedbackPill: View {
    let title: String
    var emphasized = false
    var identifier = "now-empty-feedback"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium))
                .foregroundStyle(emphasized ? FanwaiPalette.cobalt : FanwaiPalette.ink)
                .padding(.horizontal, 12).frame(height: 30)
                .glassEffect(.regular.tint(emphasized ? FanwaiPalette.cobalt.opacity(0.20) : nil).interactive(), in: .capsule)
                .frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityIdentifier(identifier)
    }
}

struct ResultFeedbackFooter: View {
    let pages: Int
    var deep = false
    var onDeep: () -> Void = {}
    var onFeedback: (() -> Void)?
    var body: some View {
        if pages > 0 || deep || onFeedback != nil {
            VStack(spacing: 0) {
                Rectangle().fill(ShopStyle.line).frame(height: 0.5).padding(.top, 16)
                HStack(spacing: 10) {
                    if pages > 0 {
                        Text("翻过 \(pages) 个网页").font(.system(size: 13)).foregroundStyle(ShopStyle.tertiary)
                            .accessibilityIdentifier("discovery-pages-read")
                    }
                    Spacer(minLength: 0)
                    if deep {
                        Button("深挖", action: onDeep).buttonStyle(.plain)
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(ShopStyle.accent)
                            .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                            .accessibilityIdentifier("lead-deep")
                    }
                    if let onFeedback {
                        if deep { Rectangle().fill(ShopStyle.line).frame(width: 0.5, height: 12) }
                        ResultFeedbackPill(title: deep ? "反馈" : "反馈这个结果", action: onFeedback)
                    }
                }.frame(minHeight: 44)
            }
        }
    }
}

struct ResultFeedbackRecovery: View {
    var message: String?
    var canRetry = true
    let onRetry: () -> Void
    let onFeedback: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message { Text(message).font(.system(size: 13)).foregroundStyle(ShopStyle.tertiary) }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    if canRetry {
                        ResultFeedbackPill(title: "重查", emphasized: true, identifier: "discovery-retry", action: onRetry)
                    }
                    ResultFeedbackPill(title: "反馈结果", action: onFeedback)
                }
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("discovery-recovery")
    }
}
