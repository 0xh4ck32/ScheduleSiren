import CoreGraphics

/// Cuts iOS's black alarm banner out of a screenshot, along its edge, so that
/// nothing of the screen behind it remains. `row` is any row through its
/// middle, in pixels from the top.
func cutOutBanner(_ image: CGImage, row: Int) -> CGImage? {
    let width = image.width, height = image.height
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)

    /// From the first to the last long stretch of black in a row.
    func black(_ y: Int) -> Range<Int>? {
        func isBlack(_ x: Int) -> Bool { (0..<3).allSatisfy { pixels[(y * width + x) * 4 + $0] < 10 } }
        func edge(_ xs: some Sequence<Int>) -> Int? {
            var length = 0
            for x in xs {
                length = isBlack(x) ? length + 1 : 0
                if length == 24 { return x }
            }
            return nil
        }
        guard let left = edge(0..<width), let right = edge((0..<width).reversed()), right + 24 > left - 23 else { return nil }
        // Two pixels in from the edge, which is blended with the background.
        return left - 23 + 2 ..< right + 24 - 2
    }

    guard let middle = black(row) else { return nil }
    func belongs(_ found: Range<Int>?) -> Bool {
        guard let found else { return false }
        return found.count > middle.count / 2 && found.lowerBound >= middle.lowerBound - 4 && found.upperBound <= middle.upperBound + 4
    }
    var top = row, bottom = row
    while top > 0, belongs(black(top - 1)) { top -= 1 }
    while bottom < height - 1, belongs(black(bottom + 1)) { bottom += 1 }
    top += 2
    bottom -= 2
    for y in 0..<height {
        let kept = (top...bottom).contains(y) ? black(y) ?? 0..<0 : 0..<0
        for x in 0..<width where !kept.contains(x) {
            for channel in 0..<4 { pixels[(y * width + x) * 4 + channel] = 0 }
        }
    }
    return context.makeImage()?.cropping(to: CGRect(x: middle.lowerBound, y: top, width: middle.count, height: bottom - top + 1))
}
