import SwiftUI

/// The bell of the app icon (design/app-icon.svg) in one colour. Lines are
/// heavier than in the app icon, to hold up at 18 pt.
enum BellDrawing {
    /// In the coordinates of the app icon's drawing; uses the context's colours.
    static func draw(in context: CGContext, size: CGFloat, isOff: Bool) {
        context.scaleBy(x: size / 580, y: size / 580)
        context.translateBy(x: -222, y: -152)
        context.setLineCap(.round)

        context.addEllipse(in: CGRect(x: 472, y: 182, width: 80, height: 80))
        context.fillPath()
        context.move(to: CGPoint(x: 512, y: 250))
        context.addCurve(to: CGPoint(x: 310, y: 470), control1: CGPoint(x: 400, y: 250), control2: CGPoint(x: 322, y: 330))
        context.addCurve(to: CGPoint(x: 296, y: 620), control1: CGPoint(x: 305, y: 545), control2: CGPoint(x: 300, y: 580))
        context.addLine(to: CGPoint(x: 728, y: 620))
        context.addCurve(to: CGPoint(x: 714, y: 470), control1: CGPoint(x: 724, y: 580), control2: CGPoint(x: 719, y: 545))
        context.addCurve(to: CGPoint(x: 512, y: 250), control1: CGPoint(x: 702, y: 330), control2: CGPoint(x: 624, y: 250))
        context.fillPath()
        // The gap stands in for the base's darker colour.
        context.addPath(CGPath(roundedRect: CGRect(x: 242, y: 652, width: 540, height: 72), cornerWidth: 36, cornerHeight: 36, transform: nil))
        context.fillPath()

        func line(_ points: [CGPoint], width: CGFloat, clears: Bool = false) {
            context.setBlendMode(clears ? .clear : .normal)
            context.setLineWidth(width)
            context.addLines(between: points)
            context.strokePath()
            context.setBlendMode(.normal)
        }
        if isOff {
            let slash = [CGPoint(x: 262, y: 202), CGPoint(x: 762, y: 702)]
            line(slash, width: 130, clears: true)
            line(slash, width: 48)
        } else {
            // Ten past ten, as on the app icon.
            line([CGPoint(x: 428, y: 423), CGPoint(x: 512, y: 472), CGPoint(x: 642, y: 397)], width: 54, clears: true)
            context.setLineWidth(40)
            for (start, end) in [(199.0, 248.0), (292.0, 341.0)] {
                context.addArc(center: CGPoint(x: 512, y: 430), radius: 272, startAngle: start * .pi / 180, endAngle: end * .pi / 180, clockwise: false)
                context.strokePath()
            }
        }
    }
}

/// The app icon as setup shows it.
struct AppBadge: View {
    var body: some View {
        Canvas { context, size in
            let amber = Theme.amber.resolve(in: context.environment).cgColor
            context.withCGContext {
                $0.setFillColor(amber)
                $0.setStrokeColor(amber)
                BellDrawing.draw(in: $0, size: size.width, isOff: false)
            }
        }
        .frame(width: 46, height: 46) // fixed: sits in a fixed badge
        .frame(width: 72, height: 72)
        .background(Theme.armedField, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityHidden(true)
    }
}
