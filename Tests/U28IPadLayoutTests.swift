import XCTest
import SwiftUI
@testable import Pianwai

@MainActor final class U28IPadLayoutTests: XCTestCase {
    func testPortraitCompositionFits11InchIPadWindowsAndPreservesPhoneWidth() {
        // 11-inch iPad Pro (4th generation), portrait and landscape.
        for size in [CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834),
                     CGSize(width: 640, height: 894), CGSize(width: 402, height: 874)] {
            let width = ShopViewportLayout.contentWidth(in: size)
            XCTAssertLessThanOrEqual(width, size.width)
            XCTAssertLessThanOrEqual(width * 2622 / 1206, size.height + 0.001)
        }
        XCTAssertEqual(ShopViewportLayout.contentWidth(in: CGSize(width: 402, height: 778),
                       safeArea: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)), 402, accuracy: 0.001)
    }
}
