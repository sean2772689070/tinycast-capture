import AppKit

/// The handle and frame buffer are only touched on the stitching queue.
final class ScrollWorker: @unchecked Sendable {
    enum Update: Sendable {
        case idle, appended(CGImage?, Int), limit, unsupported
    }

    private let queue = DispatchQueue(label: "local.tinycast.capture.stitch", qos: .userInitiated)
    private var stitch: OpaquePointer?
    private var scratch: [UInt8] = []
    private var width = 0
    private var lastPreview = ContinuousClock.now

    deinit {
        if let stitch { tc_stitch_free(stitch) }
    }

    func add(_ image: CGImage, direction: Int32) async -> Update {
        await withCheckedContinuation { done in
            queue.async {
                autoreleasepool { done.resume(returning: self.process(image, direction: direction)) }
            }
        }
    }

    private func process(_ image: CGImage, direction: Int32) -> Update {
        if stitch == nil {
            width = image.width
            stitch = tc_stitch_new(width, image.height)
            guard stitch != nil else { return .unsupported }
            scratch = [UInt8](repeating: 0, count: width * image.height * 4)
        }
        guard let stitch, width == image.width, scratch.count == width * image.height * 4 else {
            return .unsupported
        }
        let result = scratch.withUnsafeMutableBytes { raw -> Int32 in
            guard let context = bitmap(width, image.height, data: raw.baseAddress) else { return 0 }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: image.height))
            return tc_stitch_push(stitch, raw.bindMemory(to: UInt8.self).baseAddress, raw.count, direction)
        }
        if result < 0 { return .limit }
        if result == 0 { return .idle }

        let preview = ScrollPreview(width: width, enabled: lastPreview.duration(to: .now) >= .milliseconds(230))
        tc_stitch_preview(stitch, Unmanaged.passUnretained(preview).toOpaque(), { ptr, data, _, height, reversed in
            Unmanaged<ScrollPreview>.fromOpaque(ptr!).takeUnretainedValue().render(data!, height, reversed)
        })
        if preview.image != nil { lastPreview = .now }
        return .appended(preview.image, preview.height)
    }

    func finish() async -> CGImage? {
        await withCheckedContinuation { done in
            queue.async {
                guard let stitch = self.stitch else { done.resume(returning: nil); return }
                self.stitch = nil
                self.scratch = []
                var length = 0, capacity = 0
                guard let ptr = tc_stitch_finish(stitch, &length, &capacity) else {
                    done.resume(returning: nil)
                    return
                }
                guard length > 0, let info = UnsafeMutableRawPointer(bitPattern: capacity),
                      let provider = CGDataProvider(dataInfo: info, data: UnsafeRawPointer(ptr),
                                                   size: length, releaseData: { info, pixels, size in
                    tc_pixels_free(UnsafeMutableRawPointer(mutating: pixels).assumingMemoryBound(to: UInt8.self),
                                   size, Int(bitPattern: info))
                }) else {
                    tc_pixels_free(ptr, length, capacity)
                    done.resume(returning: nil)
                    return
                }
                let image =
                    CGImage(width: self.width, height: length / (self.width * 4),
                        bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: self.width * 4,
                        space: rgbSpace, bitmapInfo: CGBitmapInfo(rawValue: bgra), provider: provider,
                        decode: nil, shouldInterpolate: true, intent: .defaultIntent)
                done.resume(returning: image)
            }
        }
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
