import XCTest
import SwiftUI
@testable import Manent

final class TypographyTests: XCTestCase {
    func testTokensKeepTheirDefaultSizes() {
        XCTAssertEqual(Typography.title1.size, 28)
        XCTAssertEqual(Typography.headline.size, 17)
        XCTAssertEqual(Typography.body.size, 16)
        XCTAssertEqual(Typography.subheadline.size, 14)
        XCTAssertEqual(Typography.caption.size, 12)
    }

    func testOneOffSizesFollowTheNearestTextStyle() {
        XCTAssertEqual(Typography.textStyle(forPointSize: 9), .caption2)
        XCTAssertEqual(Typography.textStyle(forPointSize: 12), .caption)
        XCTAssertEqual(Typography.textStyle(forPointSize: 15), .subheadline)
        XCTAssertEqual(Typography.textStyle(forPointSize: 17), .body)
        XCTAssertEqual(Typography.textStyle(forPointSize: 22), .title2)
        XCTAssertEqual(Typography.textStyle(forPointSize: 28), .title)
        XCTAssertEqual(Typography.textStyle(forPointSize: 44), .largeTitle)
    }
}
