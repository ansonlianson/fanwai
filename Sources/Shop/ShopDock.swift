import SwiftUI
import UIKit

/// The bottom row (0.5.56):
/// - Uses 100% native iOS 27 Liquid Glass components: SwiftUI `.glassEffect(.regular.interactive(), in: .capsule)`
///   for the mini-player on the left, and a real UIKit `UITabBar` on the right (real Metal Liquid Glass pill,
///   real refractive sliding Liquid Lens loupe on tap & drag, zero custom fake gradients).
/// - Concentric with iPhone 17 Pro's 55 pt outer corner: `height = 62` (R = 31 pt), `horizontalMargin = 22`,
///   `bottomGap = 24` on Face ID phones (31 + 24 = 55 pt concentric, cleanly clearing the Home Indicator).
enum ShopDockItem: Hashable { case now, wall }

struct ShopDock<Player: View>: View {
    typealias Item = ShopDockItem
    let selected: Item?
    var onSelect: (Item) -> Void
    @ViewBuilder var player: Player

    static var height: CGFloat { 62 }
    static var horizontalMargin: CGFloat { 22 }
    /// Raw UITabBar width: iOS 27's native Liquid Glass UITabBar insets its capsule by ~21 pt on each side,
    /// so a 172 pt frame yields a ~130 pt visible glass capsule with zero extra gutter.
    static var tabBarRawWidth: CGFloat { 172 }
    static var warmAccent: Color { Color(red: 0.965, green: 0.875, blue: 0.690) }

    /// Sits cleanly above the Home Indicator and concentric with outer screen corners (`31 + 24 = 55 pt`).
    static func bottomGap(safeBottom: CGFloat) -> CGFloat {
        safeBottom > 20 ? 24 : 14
    }
    /// Clearance every scrollable page needs so content never rests behind the floating dock.
    static func contentInset(safeBottom: CGFloat) -> CGFloat {
        max(0, bottomGap(safeBottom: safeBottom) + height - safeBottom) + 12
    }

    var body: some View {
        let _ = PerfAction.body("ShopDock")
        HStack(spacing: 10) {
            player
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                .glassEffect(.regular.interactive(), in: .capsule)
            NativeLiquidGlassTabBar(selected: selected, onSelect: onSelect)
                .frame(width: Self.tabBarRawWidth, height: Self.height)
                // iOS 27's native floating UITabBar shifts its capsule ~10.3 pt upward and insets ~21 pt horizontally.
                .offset(y: 10.3)
                .padding(.horizontal, -21)
        }
    }
}

/// Real UIKit `UITabBar` hosting「此刻」and「唱片墙」so iOS 27 renders its authentic Liquid Glass capsule,
/// Metal refraction, interactive magnifying Liquid Lens drag loupe, and native spring physics.
private struct NativeLiquidGlassTabBar: UIViewRepresentable {
    let selected: ShopDock<EmptyView>.Item?
    let onSelect: (ShopDock<EmptyView>.Item) -> Void

    static let wallTabImage: UIImage = {
        let size = CGSize(width: 24, height: 22)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let s = min(size.width / 26, size.height / 24)
            let ox = (size.width - 26 * s) / 2
            let oy = (size.height - 24 * s) / 2
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
            }
            cg.setStrokeColor(UIColor.white.cgColor)
            cg.setFillColor(UIColor.white.cgColor)
            cg.setLineWidth(1.8 * s)
            cg.stroke(r(2.5, 3, 12, 12))
            cg.setLineWidth(1.6 * s)
            cg.stroke(r(17, 3, 7, 7))
            cg.stroke(r(17, 13, 7, 7))
            cg.setFillColor(UIColor.white.withAlphaComponent(0.62).cgColor)
            cg.fill(r(2.5, 17.5, 12, 3))
        }
        return img.withRenderingMode(.alwaysTemplate)
    }()

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect) }

    func makeUIView(context: Context) -> UITabBar {
        let bar = UITabBar()
        bar.delegate = context.coordinator
        bar.clipsToBounds = false
        bar.overrideUserInterfaceStyle = .dark
        bar.tintColor = UIColor(ShopDock<EmptyView>.warmAccent)
        bar.unselectedItemTintColor = UIColor(red: 0.95, green: 0.93, blue: 0.89, alpha: 0.78)
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        let nowImg = UIImage(systemName: "opticaldisc", withConfiguration: symbolConfig)
        let nowItem = UITabBarItem(title: "此刻", image: nowImg, tag: 0)
        nowItem.accessibilityIdentifier = "tab-now"
        let wallItem = UITabBarItem(title: "唱片墙", image: Self.wallTabImage, tag: 1)
        wallItem.accessibilityIdentifier = "tab-wall"
        bar.items = [nowItem, wallItem]
        bar.selectedItem = selected == .wall ? wallItem : (selected == .now ? nowItem : nil)
        return bar
    }

    func updateUIView(_ bar: UITabBar, context: Context) {
        context.coordinator.onSelect = onSelect
        guard let items = bar.items, items.count == 2 else { return }
        let target: UITabBarItem? = selected == .wall ? items[1] : (selected == .now ? items[0] : nil)
        if bar.selectedItem !== target {
            bar.selectedItem = target
        }
    }

    final class Coordinator: NSObject, UITabBarDelegate {
        var onSelect: (ShopDock<EmptyView>.Item) -> Void
        init(onSelect: @escaping (ShopDock<EmptyView>.Item) -> Void) { self.onSelect = onSelect }
        func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
            let target: ShopDock<EmptyView>.Item = item.tag == 1 ? .wall : .now
            onSelect(target)
        }
    }
}

/// 唱片墙's mark: one large frame and two small ones hung beside it, over a strip of shelf.
struct WallTabGlyph: View {
    var body: some View {
        Canvas { context, size in
            let s = min(size.width / 26, size.height / 24)
            let ox = (size.width - 26 * s) / 2, oy = (size.height - 24 * s) / 2
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s) }
            let ink = GraphicsContext.Shading.foreground
            context.stroke(Path(rect(2.5, 3, 12, 12)), with: ink, lineWidth: 1.8 * s)
            context.stroke(Path(rect(17, 3, 7, 7)), with: ink, lineWidth: 1.6 * s)
            context.stroke(Path(rect(17, 13, 7, 7)), with: ink, lineWidth: 1.6 * s)
            var shelf = context; shelf.opacity = 0.55
            shelf.fill(Path(rect(2.5, 17.5, 12, 3)), with: ink)
        }
        .accessibilityHidden(true)
    }
}
