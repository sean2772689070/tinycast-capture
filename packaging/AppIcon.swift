import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func makeIcon(_ size: Int) -> CGImage {
    let canvas = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
        bytesPerRow: size * 4, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    canvas.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let tile = rounded(CGRect(x: 100, y: 108, width: 824, height: 824), radius: 185)
    canvas.saveGState()
    canvas.setShadow(offset: CGSize(width: 0, height: -16), blur: 32, color: color(0x071021, alpha: 0.35))
    canvas.setFillColor(color(0x152544))
    canvas.addPath(tile)
    canvas.fillPath()
    canvas.restoreGState()

    canvas.saveGState()
    canvas.addPath(tile)
    canvas.clip()
    let gradient = CGGradient(colorsSpace: colorSpace, colors: [color(0x26395e), color(0x101d36)] as CFArray,
                              locations: [0, 1])!
    canvas.drawLinearGradient(gradient, start: CGPoint(x: 170, y: 960), end: CGPoint(x: 850, y: 104),
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    canvas.restoreGState()

    canvas.setStrokeColor(color(0x7d9cce, alpha: 0.36))
    canvas.setLineWidth(4)
    canvas.addPath(rounded(CGRect(x: 102, y: 110, width: 820, height: 820), radius: 184))
    canvas.strokePath()

    let sensor = rounded(CGRect(x: 262, y: 334, width: 500, height: 372), radius: 80)
    canvas.setFillColor(color(0x0d1b33, alpha: 0.85))
    canvas.addPath(sensor)
    canvas.fillPath()
    canvas.setStrokeColor(color(0x4675a8, alpha: 0.63))
    canvas.setLineWidth(6)
    canvas.addPath(sensor)
    canvas.strokePath()

    // The open crop corners remain legible when macOS displays the icon at 16 points.
    canvas.setStrokeColor(color(0xc7e9ff))
    canvas.setLineWidth(29)
    canvas.setLineCap(.round)
    canvas.setLineJoin(.round)
    let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (222, 747, 1, -1), (802, 747, -1, -1), (222, 293, 1, 1), (802, 293, -1, 1),
    ]
    for (x, y, dx, dy) in corners {
        canvas.move(to: CGPoint(x: x + dx * 108, y: y))
        canvas.addLine(to: CGPoint(x: x + dx * 32, y: y))
        canvas.addQuadCurve(to: CGPoint(x: x, y: y + dy * 32), control: CGPoint(x: x, y: y))
        canvas.addLine(to: CGPoint(x: x, y: y + dy * 106))
    }
    canvas.strokePath()

    let lens = CGRect(x: 407, y: 415, width: 210, height: 210)
    canvas.setStrokeColor(color(0x4abdfe))
    canvas.setLineWidth(32)
    canvas.strokeEllipse(in: lens)
    canvas.setFillColor(color(0x34d8ea))
    canvas.fillEllipse(in: CGRect(x: 471, y: 479, width: 82, height: 82))
    return canvas.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
}

let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let suffix = scale == 2 ? "@2x" : ""
        try writePNG(makeIcon(size * scale), to: iconset.appending(path: "icon_\(size)x\(size)\(suffix).png"))
    }
}
try writePNG(makeIcon(256), to: URL(fileURLWithPath: CommandLine.arguments[2]))
