import XCTest

final class UpcomingTitleUITests: MeetingAlarmUITestCase {
    /// iOS 26.0 once drew the title blurred: it was there for every other
    /// test, but nobody could read it. Only a sharp title has black pixels.
    func testTheTitleIsSharp() throws {
        try XCTSkipIf(XCUIDevice.shared.hinge != nil, "Its title has another place")
        try seedAndReconcile()
        tab("Upcoming").tap()
        let title = app.navigationBars.staticTexts["Upcoming"].firstMatch
        XCTAssertTrue(title.appears(within: 5))
        Thread.sleep(forTimeInterval: 1.5)
        let picture = title.screenshot()
        let attachment = XCTAttachment(screenshot: picture)
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThan(try XCTUnwrap(blackShare(picture.image)), 0.05, "The title is blurred or hidden")
    }

    private func blackShare(_ image: UIImage) -> Double? {
        guard let source = image.cgImage else { return nil }
        var pixels = [UInt8](repeating: 255, count: source.width * source.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: source.width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            )?.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height)) != nil
        }
        return drawn ? Double(pixels.count { $0 < 40 }) / Double(pixels.count) : nil
    }
}
