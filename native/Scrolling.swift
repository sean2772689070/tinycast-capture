import AppKit
import CoreVideo

// A ScreenCaptureKit frame is immutable here and is read only while the pixel buffer is locked.
struct ScrollFrame: @unchecked Sendable {
    let pixels: CVPixelBuffer
}

actor ScrollWorker {
    enum Update: Sendable {
        case idle, appended(CGImage?, Int), limit, unsupported
    }

    private var stitch: OpaquePointer?
    private var width = 0
    private var height = 0
    private var lastPreview: ContinuousClock.Instant?

    isolated deinit {
        if let stitch { tc_stitch_free(stitch) }
    }

    func add(_ frame: ScrollFrame, direction: Int32) -> Update {
        let pixels = frame.pixels
        let frameWidth = CVPixelBufferGetWidth(pixels)
        let frameHeight = CVPixelBufferGetHeight(pixels)
        if stitch == nil {
            width = frameWidth
            height = frameHeight
            stitch = tc_stitch_new(width, height)
        }
        guard let stitch, width == frameWidth, height == frameHeight,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return .unsupported }

        let result: Int32
        if let base = CVPixelBufferGetBaseAddress(pixels)?.assumingMemoryBound(to: UInt8.self) {
            let stride = CVPixelBufferGetBytesPerRow(pixels)
            result = tc_stitch_push(stitch, base, stride * height, stride, direction)
        } else {
            result = 0
        }
        CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
        if result < 0 { return .limit }
        if result == 0 { return .idle }

        let preview = ScrollPreview(width: width, enabled: lastPreview.map { $0.duration(to: .now) >= .milliseconds(230) } ?? true)
        tc_stitch_preview(stitch, Unmanaged.passUnretained(preview).toOpaque(), { ptr, data, _, height, reversed in
            Unmanaged<ScrollPreview>.fromOpaque(ptr!).takeUnretainedValue().render(data!, height, reversed)
        })
        if preview.image != nil { lastPreview = .now }
        return .appended(preview.image, preview.height)
    }

    func finish() -> CGImage? {
        guard let stitch else { return nil }
        self.stitch = nil
        var length = 0
        var capacity = 0
        guard let pixels = tc_stitch_finish(stitch, &length, &capacity) else { return nil }
        guard length > 0, let info = UnsafeMutableRawPointer(bitPattern: capacity),
              let provider = CGDataProvider(dataInfo: info, data: UnsafeRawPointer(pixels),
                                           size: length, releaseData: { info, data, size in
            tc_pixels_free(UnsafeMutableRawPointer(mutating: data).assumingMemoryBound(to: UInt8.self),
                           size, Int(bitPattern: info))
        }) else {
            tc_pixels_free(pixels, length, capacity)
            return nil
        }
        return CGImage(width: width, height: length / (width * 4), bitsPerComponent: 8,
            bitsPerPixel: 32, bytesPerRow: width * 4, space: rgbSpace, bitmapInfo: CGBitmapInfo(rawValue: bgra),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

private final class ScrollPreview {
    let width: Int
    let enabled: Bool
    var height = 0
    var image: CGImage?

    init(width: Int, enabled: Bool) { self.width = width; self.enabled = enabled }

    func render(_ pixels: UnsafePointer<UInt8>, _ height: Int, _ reversed: Bool) {
        self.height = height
        guard enabled, height > 0 else { return }
        let step = max(1, max((width + 159) / 160, (height + 239) / 240))
        let w = (width + step - 1) / step
        let h = (height + step - 1) / step
        guard let context = bitmap(w, h), let data = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return }
        for y in 0..<h {
            let row = reversed ? height - 1 - y * step : y * step
            for x in 0..<w {
                (data + (y * w + x) * 4).update(from: pixels + (row * width + x * step) * 4, count: 4)
            }
        }
        image = context.makeImage()
    }
}

@MainActor
final class ScrollPanel: NSPanel {
    var receive: ((EditorView.Action) -> Void)?
    let message = NSTextField(labelWithString: "缓慢滚动原窗口。")
    let thumbnail = NSImageView()
    let region: CGRect
    private var buttons: [NSButton] = []

    init(region: CGRect, display: Display) {
        self.region = region
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                   backing: .buffered, defer: true)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        isMovableByWindowBackground = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let size = CGSize(width: 231, height: 312)
        let anchor = CGRect(x: display.frame.minX + region.minX,
            y: display.frame.maxY - region.maxY, width: region.width, height: region.height)
        let x = anchor.maxX + size.width + 12 <= display.frame.maxX ? anchor.maxX + 9 :
            max(display.frame.minX + 8, anchor.minX - size.width - 9)
        let y = max(display.frame.minY + 12, min(anchor.maxY - size.height, display.frame.maxY - size.height - 12))
        setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        contentView = view
        let heading = NSTextField(labelWithString: "滚动长截图")
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        heading.frame = CGRect(x: 16, y: 278, width: 195, height: 22)
        view.addSubview(heading)
        message.frame = CGRect(x: 16, y: 246, width: 202, height: 28)
        message.maximumNumberOfLines = 2
        message.font = .systemFont(ofSize: 11)
        view.addSubview(message)
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.frame = CGRect(x: 17, y: 47, width: 197, height: 193)
        view.addSubview(thumbnail)
        for (index, title) in ["取消", "保存", "复制"].enumerated() {
            let button = NSButton(title: title, target: self, action: #selector(pressed(_:)))
            button.tag = index
            button.frame = CGRect(x: 9 + index * 72, y: 10, width: 71, height: 27)
            if index == 2 { button.keyEquivalent = "\r" }
            if index == 0 { button.keyEquivalent = "\u{1b}" }
            view.addSubview(button)
            buttons.append(button)
        }
    }

    @objc private func pressed(_ button: NSButton) {
        receive?(button.tag == 0 ? .close : button.tag == 1 ? .save : .copy)
    }
}
