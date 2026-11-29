import SwiftUI
import UIKit

/// Preserve the existing portrait shop composition inside a native iPad window.
/// The whole navigation surface shares these bounds, so its bars, hit targets,
/// reader and transitions use the same coordinate space as the artwork.
struct ShopViewport<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            GeometryReader { geometry in
                content
                    .environment(\.horizontalSizeClass, .compact)
                    .frame(width: ShopViewportLayout.contentWidth(
                        in: geometry.size, safeArea: geometry.safeAreaInsets))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background { ShopNowPage.base.ignoresSafeArea() }
        } else {
            content
        }
    }
}

@MainActor enum ShopViewportLayout {
    static func contentWidth(in size: CGSize, safeArea: EdgeInsets = .init()) -> CGFloat {
        let fullHeight = size.height + safeArea.top + safeArea.bottom
        return min(size.width, fullHeight * ShopPlates.plateWidth / ShopPlates.plateHeight)
    }
}
