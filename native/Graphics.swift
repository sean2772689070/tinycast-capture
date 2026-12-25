import AppKit
import ImageIO
import UniformTypeIdentifiers

extension CGRect {
    init(_ rect: TCRect) { self.init(x: rect.x, y: rect.y, width: rect.w, height: rect.h) }
    var core: TCRect { TCRect(x: minX, y: minY, w: width, h: height) }
    var selected: Bool { width >= 2 && height >= 2 }
}

extension CGPoint {
    var core: TCPoint { TCPoint(x: x, y: y) }
}

let rgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bgra = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue

func rgba(_ value: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((value >> 24) & 255) / 255,
            green: CGFloat((value >> 16) & 255) / 255,
            blue: CGFloat((value >> 8) & 255) / 255, alpha: CGFloat(value & 255) / 255)
}

func drawImage(_ image: CGImage, in rect: CGRect, into context: CGContext) {
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    context.restoreGState()
}

func drawText(_ text: String, in rect: CGRect, size: CGFloat, color: CGColor,
              context: CGContext, weight: NSFont.Weight = .medium) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
        attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                     .foregroundColor: NSColor(cgColor: color) ?? .white])
    NSGraphicsContext.restoreGraphicsState()
}

func bitmap(_ width: Int, _ height: Int, data: UnsafeMutableRawPointer? = nil) -> CGContext? {
    CGContext(data: data, width: width, height: height, bitsPerComponent: 8,
              bytesPerRow: width * 4, space: rgbSpace, bitmapInfo: bgra)
}

func pixelRect(_ rect: CGRect, canvas: CGSize, image: CGImage) -> CGRect {
    let sx = CGFloat(image.width) / canvas.width
    let sy = CGFloat(image.height) / canvas.height
    return CGRect(x: rect.minX * sx, y: rect.minY * sy,
                  width: rect.width * sx, height: rect.height * sy).integral
        .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
}

final class RenderPass {
    let context: CGContext
    let source: CGImage
    let canvas: CGSize

    init(_ context: CGContext, _ source: CGImage, _ canvas: CGSize) {
        self.context = context
        self.source = source
        self.canvas = canvas
    }

    func mosaic(_ rect: CGRect, width: CGFloat) {
        guard rect.selected, let patch = source.cropping(to: pixelRect(rect, canvas: canvas, image: source)),
              let small = bitmap(max(1, Int(ceil(rect.width / width))),
                                 max(1, Int(ceil(rect.height / width)))) else { return }
        small.interpolationQuality = .medium
        small.draw(patch, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
        guard let image = small.makeImage() else { return }
        context.interpolationQuality = .none
        drawImage(image, in: rect, into: context)
    }

    func mark(_ tool: UInt32, color: CGColor, width: CGFloat, rect: CGRect,
              points: UnsafeBufferPointer<TCPoint>, text: String) {
        let c = context
        c.saveGState()
        defer { c.restoreGState() }
        c.setLineWidth(width)
        c.setStrokeColor(color)
        c.setFillColor(color)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        switch tool {
        case 1: c.stroke(rect)
        case 2: c.strokeEllipse(in: rect)
        case 3:
            guard points.count == 2 else { return }
            let a = points[0], b = points[1]
            let angle = atan2(b.y - a.y, b.x - a.x)
            let length = min(max(width * 4, 9), hypot(b.y - a.y, b.x - a.x))
            c.move(to: CGPoint(x: a.x, y: a.y))
            c.addLine(to: CGPoint(x: b.x, y: b.y))
            c.strokePath()
            c.move(to: CGPoint(x: b.x, y: b.y))
            for offset in [-0.48, 0.48] {
                c.addLine(to: CGPoint(x: b.x - length * cos(angle + offset),
                                      y: b.y - length * sin(angle + offset)))
            }
            c.closePath()
            c.fillPath()
        case 4:
            guard let first = points.first else { return }
            c.move(to: CGPoint(x: first.x, y: first.y))
            for point in points.dropFirst() { c.addLine(to: CGPoint(x: point.x, y: point.y)) }
            c.strokePath()
        case 5: mosaic(rect, width: max(6, width * 3))
        case 6, 7:
            guard let anchor = points.first else { return }
            drawText(text, in: CGRect(x: anchor.x, y: anchor.y,
                width: max(1, canvas.width - anchor.x), height: max(1, canvas.height - anchor.y)),
                size: tool == 7 ? width * 1.65 : width, color: color, context: c, weight: .semibold)
        case 8:
            c.setFillColor(rgba(0x20252dff))
            c.fill(rect.insetBy(dx: -1, dy: -1))
        case 9:
            c.setFillColor(rgba(0xf8fafcff))
            c.fill(rect)
            drawText(text, in: rect.insetBy(dx: 1, dy: 0),
                     size: min(22, max(7, min(rect.height * 0.85,
                         rect.width / max(1, Double(text.count) * 0.62)))),
                     color: rgba(0x182431ff), context: c)
        default: break
        }
    }
}

func renderMarks(_ editor: OpaquePointer, source: CGImage, canvas: CGSize, context: CGContext, preview: Bool) {
    let pass = RenderPass(context, source, canvas)
    tc_editor_render(editor, Unmanaged.passUnretained(pass).toOpaque(), { ref, tool, color, width, rect, points, count, bytes, len in
        let pass = Unmanaged<RenderPass>.fromOpaque(ref!).takeUnretainedValue()
        let text = len == 0 ? "" : String(decoding: UnsafeBufferPointer(start: bytes, count: len), as: UTF8.self)
        pass.mark(tool, color: rgba(color), width: width, rect: CGRect(rect),
                  points: UnsafeBufferPointer(start: points, count: count), text: text)
    }, preview)
}

func png(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
}
