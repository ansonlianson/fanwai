import SwiftUI
import UIKit

// Adopted from Antigravity U37-ART-DIRECTION; see SPEC §7.8.
enum FanwaiPalette {
    // True record-shop nocturnal backdrop & glass ink
    static let shopVoid = Color(red: 0.075, green: 0.062, blue: 0.048)
    static let ink = Color(red: 0.955, green: 0.942, blue: 0.912)         // #F4F0E8 cotton white
    static let inkSecondary = ink.opacity(0.66)
    static let inkTertiary = ink.opacity(0.42)
    static let hairline = ink.opacity(0.11)

    // Physical Japanese Cotton Paper Stock (inherited from PrintedMaterials.swift)
    static let paperTop = Color(red: 0.948, green: 0.932, blue: 0.892)    // #F2EDE3
    static let paperBottom = Color(red: 0.896, green: 0.872, blue: 0.818) // #E4DEC F
    static let paperInk = Color(red: 0.115, green: 0.098, blue: 0.082)    // #1D1915
    static let paperSubInk = Color(red: 0.305, green: 0.278, blue: 0.244) // #4E473E
    static let paperMuted = Color(red: 0.470, green: 0.438, blue: 0.392)  // #787064

    // Pianwai Iconic Accents (from AppIcon Vinyl + Shop Spotlight)
    static let cobalt = Color(red: 0.282, green: 0.545, blue: 0.985)      // #488BFB blue label
    static let cobaltDeep = Color(red: 0.168, green: 0.365, blue: 0.785)  // #2B5DC8 vinyl label
    static let tungsten = Color(red: 0.910, green: 0.804, blue: 0.588)    // #E8CD96 warm lamp glow
    static let vermilion = Color(red: 0.902, green: 0.294, blue: 0.180)   // #E64B2E vinyl red dot
    static let pine = Color(red: 0.455, green: 0.855, blue: 0.635)        // #74DAA2 crisp mint on dark glass

    static let email = "" // public source: 联系作者 opens https://fanwai.xyz/support
}

@MainActor
enum TactilePaperTexture {
    static let fibres: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: CGSize(width: 140, height: 140), format: format).image { ctx in
            let cg = ctx.cgContext
            for i in 0..<460 {
                let x = CGFloat((i * 73 + 19) % 997) / 997 * 140
                let y = CGFloat((i * 139 + 41) % 991) / 991 * 140
                let w = CGFloat(0.6 + Double(i % 4) * 0.25)
                let h = CGFloat(0.35 + Double((i * 3) % 3) * 0.15)
                UIColor(white: 0.12, alpha: 0.14).setFill()
                cg.fill(CGRect(x: x, y: y, width: w, height: h))
            }
            for i in 0..<180 {
                let x = CGFloat((i * 101 + 7) % 983) / 983 * 140
                let y = CGFloat((i * 173 + 13) % 977) / 977 * 140
                UIColor(white: 1.0, alpha: 0.18).setFill()
                cg.fill(CGRect(x: x, y: y, width: 0.7, height: 0.4))
            }
        }
    }()
}


struct ShopLampHalo: View {
    var tint: Color = FanwaiPalette.tungsten
    var body: some View {
        RadialGradient(
            colors: [
                tint.opacity(0.11),
                tint.opacity(0.03),
                .clear
            ],
            center: UnitPoint(x: 0.25, y: 0.0),
            startRadius: 8,
            endRadius: 260
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}


struct GlassNestedCard<Content: View>: View {
    var cornerMinimum: CGFloat = 20
    var fillOpacity: Double = 0.20
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(cornerMinimum)), isUniform: true)
        content()
            .background(Color.black.opacity(fillOpacity), in: shape)
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [.white.opacity(0.16), .white.opacity(0.05), .white.opacity(0.09)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
            )
            .clipShape(shape)
    }
}


struct ShopCallingCard: View {
    let copied: Bool
    let onCopy: () -> Void

    var body: some View {
        let shape = ConcentricRectangle(corners: .concentric(minimum: .fixed(22)), isUniform: true)
        VStack(alignment: .leading, spacing: 0) {
            // Top bar: Catalog label + Genuine Vinyl Record Stamp
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("PIANWAI · 店主来信")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(FanwaiPalette.paperMuted)

                    Text("写给 anson")
                        .font(.system(size: 27, weight: .bold))
                        .tracking(-0.5)
                        .foregroundStyle(FanwaiPalette.paperInk)
                }

                Spacer(minLength: 12)

                // Genuine studio-lit blue-label vinyl stamped on the calling card
                Image("Vinyl")
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 50, height: 50)
                    .shadow(color: FanwaiPalette.paperInk.opacity(0.22), radius: 6, x: 0, y: 3)
            }

            Text("我是番外的作者。用得多、有额外需求，或只是想聊聊，都可以写信给我。")
                .font(.system(size: 14.5))
                .foregroundStyle(FanwaiPalette.paperSubInk)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .padding(.bottom, 18)

            // Fine letterpress divider rule
            Rectangle()
                .fill(FanwaiPalette.paperInk.opacity(0.12))
                .frame(height: 0.75)

            // Bottom direct email strip — looks like authentic printed stationery (zero redundant UI pill!)
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("公开邮箱")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(FanwaiPalette.paperMuted)
                    Text(FanwaiPalette.email)
                        .font(.system(size: 16.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(FanwaiPalette.paperInk)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 6)

                if copied {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("已复制")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(Color(red: 0.14, green: 0.44, blue: 0.28))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color(red: 0.18, green: 0.56, blue: 0.36).opacity(0.14), in: Capsule())
                } else {
                    Text("FANWAI.XYZ")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.9)
                        .foregroundStyle(FanwaiPalette.paperMuted.opacity(0.75))
                        .padding(.bottom, 2)
                }
            }
            .contentShape(.rect)
            .onTapGesture(perform: onCopy)
            .padding(.top, 14)
        }
        .padding(20)
        .background {
            ZStack {
                LinearGradient(
                    colors: [FanwaiPalette.paperTop, FanwaiPalette.paperBottom],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(uiImage: TactilePaperTexture.fibres)
                    .resizable(resizingMode: .tile)
                    .opacity(0.28)
            }
            .clipShape(shape)
        }
        .overlay(
            shape.stroke(
                LinearGradient(
                    colors: [.white.opacity(0.78), .white.opacity(0.18)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.0
            )
            .clipShape(shape)
        )
        .shadow(color: .black.opacity(0.36), radius: 18, x: 0, y: 10)
    }
}


/// One system-styled control; do not add another glass layer inside a toolbar.
struct ShopSheetCloseButton: View {
    var identifier = "sheet-close"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .tint(FanwaiPalette.ink)
        .accessibilityLabel("关闭")
        .accessibilityIdentifier(identifier)
    }
}
