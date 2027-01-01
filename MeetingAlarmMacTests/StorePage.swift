import AppKit

/// One page of the App Store: a color, a headline and whatever is laid on it,
/// in points from the top left. What the app draws comes in as pictures and is
/// only scaled, cropped, rounded and given a shadow here.
@MainActor
struct StorePage {
    enum Format {
        case phone, pad, duo, closedDuo, mac

        /// What Apple takes, in pixels.
        var pixels: CGSize {
            switch self {
            case .phone: CGSize(width: 1320, height: 2868)
            case .pad: CGSize(width: 2752, height: 2064)
            case .duo: CGSize(width: 2853, height: 2007)
            case .closedDuo: CGSize(width: 1398, height: 2034)
            case .mac: CGSize(width: 2880, height: 1800)
            }
        }
        /// In points: the same width for shapes that share a layout.
        var size: CGSize { CGSize(width: width, height: pixels.height / scale) }
        var scale: CGFloat { pixels.width / width }
        private var width: CGFloat {
            switch self {
            case .phone, .closedDuo: 440
            case .pad, .duo: 1376
            case .mac: 1440
            }
        }
    }

    let format: Format, context: CGContext, ink: NSColor
    var size: CGSize { format.size }

    init(_ format: Format, from: Int, to: Int, light: [(CGPoint, Int)] = [], ink: Int = 0xFFFFFF) {
        self.format = format
        self.ink = Self.color(ink)
        let size = format.size, k = format.scale
        context = CGContext(
            data: nil, width: Int(format.pixels.width), height: Int(format.pixels.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.translateBy(x: 0, y: size.height * k)
        context.scaleBy(x: k, y: -k)
        context.interpolationQuality = .high
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSGradient(starting: Self.color(from), ending: Self.color(to))!.draw(in: CGRect(origin: .zero, size: size), angle: 70)
        for (point, color) in light {
            let light = NSGradient(starting: Self.color(color), ending: Self.color(color).withAlphaComponent(0))!
            light.draw(fromCenter: point, radius: 0, toCenter: point, radius: size.width * 0.5, options: [])
        }
    }

    static func color(_ value: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: alpha)
    }

    // MARK: - Words

    static func text(
        _ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ alignment: NSTextAlignment = .left, leading: CGFloat = 1
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineHeightMultiple = leading
        return NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style,
            .kern: size > 36 ? -size * 0.016 : 0,
        ])
    }

    /// Centered at the top, with lines broken by hand. Returns where it ends.
    @discardableResult
    func headline(_ title: String, _ line: String, top: CGFloat, titleSize: CGFloat, lineSize: CGFloat) -> CGFloat {
        let title = Self.text(title, titleSize, .heavy, ink, .center, leading: 0.9)
        let line = Self.text(line, lineSize, .medium, ink.withAlphaComponent(0.88), .center, leading: 1.04)
        let height = title.size().height, lineTop = top + height + titleSize * 0.22
        precondition(max(title.size().width, line.size().width) < size.width - 24, "The headline is too wide: \(title.string)")
        title.draw(in: CGRect(x: 0, y: top, width: size.width, height: height + 8))
        line.draw(in: CGRect(x: 0, y: lineTop, width: size.width, height: line.size().height + 8))
        return lineTop + line.size().height
    }

    func write(_ text: NSAttributedString, _ x: CGFloat, _ y: CGFloat) { text.draw(at: CGPoint(x: x, y: y)) }

    func symbol(_ name: String, center: CGPoint, height: CGFloat, _ color: NSColor) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 80, weight: .semibold).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        let width = image.size.width * height / image.size.height
        image.draw(in: CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height), from: .zero, operation: .sourceOver,
                   fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: - Shapes

    static func rounded(_ frame: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    func fill(_ shape: CGPath, _ color: NSColor) {
        context.addPath(shape)
        context.setFillColor(color.cgColor)
        context.fillPath()
    }

    /// Everything on the page has the same shadow.
    func shadowed(_ shape: CGPath, _ fill: NSColor = .black, height: CGFloat = 1) {
        for (blur, down, alpha) in [(46.0, 20.0, 0.36), (6.0, 2.0, 0.22)] {
            context.saveGState()
            // Shadows ignore the page's scale.
            context.setShadow(
                offset: CGSize(width: 0, height: -down * format.scale * height), blur: blur * format.scale * height, color: Self.color(0x080D1F, alpha).cgColor)
            self.fill(shape, fill)
            context.restoreGState()
        }
    }

    /// Turned around its middle.
    func turned(_ degrees: CGFloat, _ frame: CGRect, _ draw: () -> Void) {
        context.saveGState()
        context.translateBy(x: frame.midX, y: frame.midY)
        context.rotate(by: degrees * .pi / 180)
        context.translateBy(x: -frame.midX, y: -frame.midY)
        draw()
        context.restoreGState()
    }

    // MARK: - Pictures

    func flat(_ image: CGImage, _ frame: CGRect) {
        context.saveGState()
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: frame.size))
        context.restoreGState()
    }

    func clipped(_ image: CGImage, _ frame: CGRect, radius: CGFloat) {
        context.saveGState()
        context.addPath(Self.rounded(frame, radius))
        context.clip()
        flat(image, frame)
        context.restoreGState()
    }

    func picture(_ image: CGImage, _ frame: CGRect, radius: CGFloat, height: CGFloat = 1) {
        shadowed(Self.rounded(frame.insetBy(dx: 1, dy: 1), radius), height: height)
        clipped(image, frame, radius: radius)
    }

    /// A plain phone around `frame`, which `draw` fills.
    func phone(_ frame: CGRect, _ draw: () -> Void) {
        let width = frame.width, edge = width * 0.026, radius = width * 0.14
        shadowed(Self.rounded(frame.insetBy(dx: -edge, dy: -edge), radius + edge), Self.color(0x9A98A8))
        fill(Self.rounded(frame.insetBy(dx: -edge + 1.5, dy: -edge + 1.5), radius + edge - 1.5), Self.color(0x0B0B10))
        context.saveGState()
        context.addPath(Self.rounded(frame, radius))
        context.clip()
        draw()
        context.restoreGState()
        let island = CGRect(x: frame.midX - width * 0.143, y: frame.minY + width * 0.032, width: width * 0.286, height: width * 0.084)
        fill(Self.rounded(island, island.height / 2), .black)
    }

    /// The same around a picture of a screen. Returns where the screen is.
    @discardableResult
    func phone(_ screen: CGImage, x: CGFloat, y: CGFloat, width: CGFloat) -> CGRect {
        let frame = CGRect(x: x, y: y, width: width, height: width * CGFloat(screen.height) / CGFloat(screen.width))
        phone(frame) { flat(screen, frame) }
        return frame
    }

    /// A plain display around a picture that fills it.
    func display(_ image: CGImage, _ screen: CGRect) {
        let edge = screen.width * 0.014
        shadowed(Self.rounded(screen.insetBy(dx: -edge - 2, dy: -edge - 2), 2 * edge + 1), Self.color(0x77758A))
        fill(Self.rounded(screen.insetBy(dx: -edge, dy: -edge), 2 * edge - 1), Self.color(0x0B0B10))
        clipped(image, screen, radius: edge)
    }

    /// Where a finger taps.
    func touch(_ point: CGPoint, radius: CGFloat) {
        for (scale, alpha) in [(1.75, 0.16), (1.35, 0.24)] {
            let r = radius * scale
            fill(CGPath(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r), transform: nil), Self.color(0xFFFFFF, alpha))
        }
        let circle = CGPath(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius), transform: nil)
        shadowed(circle, Self.color(0xFFFFFF, 0.92), height: 0.25)
    }

    /// The pointer of macOS, with its tip at `tip`.
    func pointer(_ tip: CGPoint, scale: CGFloat) {
        let cursor = NSCursor.pointingHand, size = cursor.image.size
        cursor.image.draw(
            in: CGRect(x: tip.x - cursor.hotSpot.x * scale, y: tip.y - cursor.hotSpot.y * scale, width: size.width * scale, height: size.height * scale),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Sound around something that rings.
    func waves(around frame: CGRect, radius: CGFloat, step: CGFloat, _ color: NSColor) {
        for (index, alpha) in [0.55, 0.32, 0.16].enumerated() {
            let out = step * CGFloat(index + 1)
            context.addPath(Self.rounded(frame.insetBy(dx: -out, dy: -out), radius + out))
            context.setStrokeColor(color.withAlphaComponent(alpha).cgColor)
            context.setLineWidth(step * 0.3)
            context.strokePath()
        }
    }

    /// In another size of the same shape, or as it is.
    func png(width: Int? = nil, height: Int? = nil) -> Data? {
        guard var image = context.makeImage() else { return nil }
        if let width, let height {
            guard let small = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            small.interpolationQuality = .high
            small.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let scaled = small.makeImage() else { return nil }
            image = scaled
        }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
