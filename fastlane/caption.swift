// Puts a caption above a screenshot and keeps the picture's size.
// Usage: swift caption.swift <input.png> <output.png> <caption, "\n" between lines>
import AppKit

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data("\(text)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 4 else { fail("Needs input, output and caption") }
guard let source = NSBitmapImageRep(data: (try? Data(contentsOf: URL(filePath: arguments[1]))) ?? Data())?.cgImage
else { fail("Can't read \(arguments[1])") }

let width = CGFloat(source.width), height = CGFloat(source.height)
let colors = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor { CGColor(colorSpace: colors, components: [red, green, blue, 1])! }

// No transparency, which Apple refuses.
guard let context = CGContext(
    data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
    space: colors, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fail("Can't draw") }
context.interpolationQuality = .high

// The backdrop of the Mac pictures.
let backdrop = CGGradient(colorsSpace: colors, colors: [color(0.36, 0.33, 0.80), color(0.18, 0.16, 0.48)] as CFArray, locations: nil)!
context.drawLinearGradient(backdrop, start: CGPoint(x: 0, y: height), end: CGPoint(x: width, y: 0), options: [])

let captionHeight = height * 0.165, bottom = height * 0.025
let scale = (height - captionHeight - bottom) / height
let shown = CGRect(x: width * (1 - scale) / 2, y: bottom, width: width * scale, height: height * scale)
let shape = CGPath(roundedRect: shown, cornerWidth: width * 0.1, cornerHeight: width * 0.1, transform: nil)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -width * 0.01), blur: width * 0.04, color: CGColor(gray: 0, alpha: 0.5))
context.addPath(shape)
context.setFillColor(CGColor(gray: 0, alpha: 1))
context.fillPath()
context.restoreGState()
context.saveGState()
context.addPath(shape)
context.clip()
context.draw(source, in: shown)
context.restoreGState()

let paragraph = NSMutableParagraphStyle()
paragraph.alignment = .center
let caption = NSAttributedString(string: arguments[3].replacingOccurrences(of: "\\n", with: "\n"), attributes: [
    .font: NSFont.systemFont(ofSize: width * 0.1, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: paragraph,
])
let room = CGSize(width: width * 0.92, height: captionHeight)
let needed = caption.boundingRect(with: CGSize(width: room.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin)
guard needed.height <= room.height, needed.width <= room.width else { fail("The caption is too long") }
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
caption.draw(
    with: CGRect(x: (width - room.width) / 2, y: height - (captionHeight + needed.height) / 2, width: room.width, height: needed.height),
    options: .usesLineFragmentOrigin)

guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else { fail("Can't save the picture") }
do { try png.write(to: URL(filePath: arguments[2])) } catch { fail("\(error)") }
