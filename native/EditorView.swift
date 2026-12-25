import AppKit

@MainActor
final class EditorView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    let editor: OpaquePointer
    let screenshot: CGImage
    let windowRects: [CGRect]
    var action: ((Action) -> Void)?
    private var tools = NSVisualEffectView()
    private var style = NSVisualEffectView()
    private var buttons: [NSButton] = []
    private var cursor: CGPoint?
    private var hover = CGRect.zero
    private var mouseDownPoint: CGPoint?
    private var candidate = CGRect.zero
    private var activeTool: UInt32 = 0
    private var ink: UInt32 = 0xef4444ff
    private var weight = 3.0
    private var lastPaletteWidth = 0.0
    private let recognitionStatus = NSTextField(labelWithString: "")

    enum Action {
        case copy, save, pin, share, text, translate, redact, scroll, close, nextDisplay
    }

    init(frame: CGRect, screenshot: CGImage, windowRects: [CGRect]) {
        self.screenshot = screenshot
        self.windowRects = windowRects
        editor = tc_editor_new(frame.width, frame.height)!
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved,
            .mouseEnteredAndExited, .inVisibleRect], owner: self))
        makeToolbar()
        recognitionStatus.font = .systemFont(ofSize: 13, weight: .semibold)
        recognitionStatus.alignment = .center
        recognitionStatus.textColor = .white
        recognitionStatus.backgroundColor = NSColor(cgColor: rgba(0x182431f0)) ?? .black
        recognitionStatus.drawsBackground = true
        recognitionStatus.wantsLayer = true
        recognitionStatus.layer?.cornerRadius = 7
        recognitionStatus.layer?.masksToBounds = true
        recognitionStatus.isHidden = true
        addSubview(recognitionStatus)
    }

    func setRecognitionStatus(_ label: String?) {
        let width = min(285, bounds.width - 20)
        recognitionStatus.frame = CGRect(x: bounds.midX - width / 2,
                                         y: 16, width: width, height: 24)
        recognitionStatus.stringValue = label ?? ""
        recognitionStatus.isHidden = label == nil
    }

    required init?(coder: NSCoder) { nil }
    deinit { tc_editor_free(editor) }
    var selection: CGRect { CGRect(tc_editor_state(editor)) }

    private func makeToolbar() {
        let icons: [(String, String, String)] = [
            ("cursorarrow", "调整选区", "选"), ("rectangle", "矩形", "框"), ("circle", "椭圆", "圆"),
            ("arrow.up.right", "箭头", "箭"), ("pencil.tip", "画笔", "笔"), ("square.grid.3x3.fill", "马赛克", "码"),
            ("textformat", "文字", "字"), ("face.smiling", "表情", "笑"), ("arrow.uturn.backward", "撤销 ⌘Z", "撤"),
            ("arrow.uturn.forward", "重做 ⇧⌘Z", "重"), ("eye.slash", "识别并遮盖个人信息", "遮"),
            ("text.viewfinder", "提取文字", "识"), ("translate", "原位翻译", "译"), ("scroll", "滚动长截图", "长"),
            ("pin", "置顶", "钉"), ("square.and.arrow.up", "共享", "享"), ("arrow.down.to.line", "保存 PNG ⌘S", "存"),
            ("xmark", "取消 Esc", "退"), ("checkmark", "复制并完成 ↩", "好"),
        ]
        for view in [tools, style] {
            view.blendingMode = .withinWindow
            view.material = .hudWindow
            view.state = .active
            view.wantsLayer = true
            view.layer?.cornerRadius = 11
            view.layer?.masksToBounds = true
            view.layer?.borderWidth = 1
            view.layer?.borderColor = rgba(0x78829288)
            addSubview(view)
        }
        for (index, item) in icons.enumerated() {
            let button = NSButton(title: item.2, target: self, action: #selector(pressed(_:)))
            if let image = NSImage(systemSymbolName: item.0, accessibilityDescription: item.1) {
                button.image = image
                button.imagePosition = .imageOnly
                button.title = ""
                button.symbolConfiguration = .init(pointSize: 14, weight: .semibold)
            }
            button.tag = index
            button.toolTip = item.1
            button.setAccessibilityLabel(item.1)
            button.isBordered = false
            button.contentTintColor = .white
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            tools.addSubview(button)
            buttons.append(button)
        }

        for (index, value) in [0xef4444ff, 0xfacc15ff, 0x34d399ff, 0x38bdf8ff, 0xffffffFF, 0x111827ff].enumerated() {
            let button = NSButton(title: "", target: self, action: #selector(inkPressed(_:)))
            button.tag = Int(value)
            button.isBordered = false
            button.frame = CGRect(x: 10 + index * 23, y: 6, width: 17, height: 17)
            button.wantsLayer = true
            button.layer?.cornerRadius = 8.5
            button.layer?.backgroundColor = rgba(UInt32(value))
            button.toolTip = String(format: "#%06X", value >> 8)
            button.setAccessibilityLabel(button.toolTip)
            style.addSubview(button)
        }
        let picker = NSPopUpButton(frame: CGRect(x: 154, y: 3, width: 66, height: 23), pullsDown: false)
        picker.addItems(withTitles: ["细", "中", "粗"])
        picker.selectItem(at: 1)
        picker.target = self
        picker.action = #selector(weightPressed(_:))
        picker.toolTip = "线条粗细与文字大小"
        style.addSubview(picker)
        updateToolbar()
    }

    @objc private func inkPressed(_ sender: NSButton) {
        ink = UInt32(sender.tag)
        configure()
    }

    @objc private func weightPressed(_ sender: NSPopUpButton) {
        weight = [1.5, 3, 6][sender.indexOfSelectedItem]
        configure()
    }

    @objc private func pressed(_ button: NSButton) {
        switch button.tag {
        case 0...7: activeTool = UInt32(button.tag); configure()
        case 8: history(false)
        case 9: history(true)
        case 10: action?(.redact)
        case 11: action?(.text)
        case 12: action?(.translate)
        case 13: action?(.scroll)
        case 14: action?(.pin)
        case 15: action?(.share)
        case 16: action?(.save)
        case 17: action?(.close)
        case 18: action?(.copy)
        default: break
        }
        window?.makeFirstResponder(self)
    }

    private func configure() {
        tc_editor_config(editor, activeTool, ink, weight)
        updateToolbar()
    }

    private func history(_ redo: Bool) {
        tc_editor_history(editor, redo)
        needsDisplay = true
    }

    private func updateToolbar() {
        let region = selection
        tools.isHidden = !region.selected || tc_editor_dragging(editor)
        style.isHidden = tools.isHidden || activeTool == 0
        guard !tools.isHidden else { return }
        let width = min(680, bounds.width - 20)
        if lastPaletteWidth != width {
            let step = (width - 12) / CGFloat(buttons.count)
            for (index, button) in buttons.enumerated() {
                button.frame = CGRect(x: 6 + CGFloat(index) * step, y: 5, width: step - 2, height: 31)
            }
            lastPaletteWidth = width
        }
        for (index, button) in buttons.enumerated() {
            button.layer?.backgroundColor = rgba(index == Int(activeTool) ? 0x3b82f6b0 :
                index == 18 ? 0x1f69dbff : 0x00000000)
        }
        let x = max(10, min(region.maxX - width, bounds.width - width - 10))
        let y: CGFloat
        if region.maxY + 81 < bounds.height { y = region.maxY + 7 }
        else if region.minY >= 82 { y = region.minY - 78 }
        else { y = max(8, region.maxY - 83) }
        tools.frame = CGRect(x: x, y: y, width: width, height: 41)
        style.frame = CGRect(x: min(x + 6, bounds.width - 230), y: y + 44, width: 226, height: 29)
    }

    private func location(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func invalidate(_ region: CGRect) {
        guard region.selected else { return }
        let decoration = CGRect(x: region.minX - 9, y: region.minY - 28,
                                width: max(109, region.width + 18), height: region.height + 37)
        setNeedsDisplay(decoration)
    }

    override func mouseMoved(with event: NSEvent) {
        guard !selection.selected else { return }
        let position = location(event)
        let previous = hover
        hover = windowRects.first(where: { $0.contains(position) }) ?? .zero
        if previous != hover {
            invalidate(previous)
            invalidate(hover)
        }
        if let cursor { setNeedsDisplay(magnifierFrame(cursor)) }
        cursor = position
        setNeedsDisplay(magnifierFrame(position))
    }

    override func mouseExited(with event: NSEvent) {
        if let cursor { setNeedsDisplay(magnifierFrame(cursor)) }
        invalidate(hover)
        cursor = nil
        hover = .zero
    }

    override func mouseDown(with event: NSEvent) {
        let point = location(event)
        if event.clickCount == 2, selection.contains(point), activeTool == 0 {
            action?(.copy)
            return
        }

        if selection.selected, selection.contains(point), activeTool == 6 || activeTool == 7 {
            insertText(at: point, emoji: activeTool == 7)
            return
        }

        mouseDownPoint = point
        candidate = selection.selected ? .zero : (windowRects.first { $0.contains(point) } ?? .zero)
        tc_editor_event(editor, 0, point.core)
        updateToolbar()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard mouseDownPoint != nil else { return }
        let previous = selection
        tc_editor_event(editor, 1, location(event).core)
        invalidate(previous)
        if previous != selection { invalidate(selection) }
    }

    override func mouseUp(with event: NSEvent) {
        guard mouseDownPoint != nil else { return }
        let point = location(event)
        mouseDownPoint = nil
        tc_editor_event(editor, 2, point.core)
        if !selection.selected, candidate.selected { tc_editor_select(editor, candidate.core) }
        updateToolbar()
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        if selection.selected {
            tc_editor_select(editor, CGRect.zero.core)
            activeTool = 0
            configure()
            needsDisplay = true
        } else {
            action?(.close)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: action?(.close); return
        case 36, 76:
            if !selection.selected, hover.selected { tc_editor_select(editor, hover.core) }
            if selection.selected { action?(.copy) }
            return
        case 48: action?(.nextDisplay); return
        default: break
        }
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "a": tc_editor_select(editor, bounds.core); updateToolbar(); needsDisplay = true
            case "c" where selection.selected: action?(.copy)
            case "c":
                if let point = cursor, let hex = color(at: point) { copyText(hex) }
            case "s" where selection.selected: action?(.save)
            case "z": history(event.modifierFlags.contains(.shift))
            default: super.keyDown(with: event)
            }
            return
        }
        super.keyDown(with: event)
    }

    private func insertText(at point: CGPoint, emoji: Bool) {
        let alert = NSAlert()
        alert.messageText = emoji ? "添加表情" : "添加文字"
        alert.informativeText = emoji ? "输入表情，或按 Fn + E 打开系统表情面板。" : ""
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 290, height: 25))
        alert.accessoryView = field
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        window?.level = .normal
        let accepted = alert.runModal() == .alertFirstButtonReturn
        window?.level = .screenSaver
        window?.makeKeyAndOrderFront(nil)
        if accepted {
            let bytes = Array(field.stringValue.utf8)
            bytes.withUnsafeBufferPointer { tc_editor_text(editor, point.core, $0.baseAddress, $0.count) }
        }
        needsDisplay = true
    }

    private func color(at point: CGPoint) -> String? {
        let loc = pixelRect(CGRect(x: point.x, y: point.y, width: 0.01, height: 0.01),
                            canvas: bounds.size, image: screenshot)
        guard let pixel = screenshot.cropping(to: loc), let sample = bitmap(1, 1),
              let bytes = sample.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        sample.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", bytes[2], bytes[1], bytes[0])
    }

    private func magnifierFrame(_ point: CGPoint) -> CGRect {
        let x = point.x + 151 < bounds.maxX ? point.x + 18 : point.x - 151
        let y = point.y + 161 < bounds.maxY ? point.y + 22 : point.y - 161
        return CGRect(x: x, y: y, width: 130, height: 136)
    }

    private func magnifier(_ c: CGContext, at point: CGPoint) {
        let radius = CGFloat(7)
        let patch = pixelRect(CGRect(x: point.x - radius, y: point.y - radius,
            width: radius * 2, height: radius * 2), canvas: bounds.size, image: screenshot)
        guard let image = screenshot.cropping(to: patch) else { return }
        let card = magnifierFrame(point)
        let x = card.minX
        let y = card.minY
        c.setFillColor(rgba(0x111827f5))
        c.addPath(CGPath(roundedRect: card, cornerWidth: 9, cornerHeight: 9, transform: nil))
        c.fillPath()
        let picture = CGRect(x: x + 6, y: y + 6, width: 118, height: 103)
        c.interpolationQuality = .none
        drawImage(image, in: picture, into: c)
        c.setStrokeColor(rgba(0x60a5faff))
        c.stroke(CGRect(x: picture.midX - 4, y: picture.midY - 4, width: 8, height: 8))
        let px = Int(point.x * CGFloat(screenshot.width) / bounds.width)
        let py = Int(point.y * CGFloat(screenshot.height) / bounds.height)
        drawText("\(px),\(py)  \(color(at: point) ?? "")",
                 in: CGRect(x: x + 8, y: y + 115, width: 116, height: 17),
                 size: 10, color: rgba(0xffffffff), context: c)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        drawImage(screenshot, in: bounds, into: c)
        let region = selection.selected ? selection : hover
        c.setFillColor(rgba(0x1219238a))
        c.addRect(bounds)
        if region.selected { c.addRect(region) }
        c.fillPath(using: .evenOdd)
        if region.selected {
            c.saveGState()
            c.clip(to: region)
            renderMarks(editor, source: screenshot, canvas: bounds.size, context: c, preview: true)
            c.restoreGState()
            let blue = rgba(0x60a5faff)
            c.setStrokeColor(blue)
            c.setLineWidth(1.5)
            c.stroke(region)
            if selection.selected {
                c.setFillColor(blue)
                let handles = [(region.minX, region.minY), (region.midX, region.minY), (region.maxX, region.minY),
                    (region.minX, region.midY), (region.maxX, region.midY),
                    (region.minX, region.maxY), (region.midX, region.maxY), (region.maxX, region.maxY)]
                for (x, y) in handles { c.fillEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)) }
            }
            let pixels = pixelRect(region, canvas: bounds.size, image: screenshot)
            let labelY = region.minY >= 26 ? region.minY - 24 : region.minY + 7
            let label = CGRect(x: min(region.minX + 4, bounds.width - 103), y: labelY, width: 99, height: 20)
            c.setFillColor(rgba(0x111827f5))
            c.addPath(CGPath(roundedRect: label, cornerWidth: 5, cornerHeight: 5, transform: nil))
            c.fillPath()
            drawText("\(Int(pixels.width)) × \(Int(pixels.height))",
                in: label.insetBy(dx: 7, dy: 3), size: 11, color: rgba(0xffffffff), context: c)
        }
        if !selection.selected, !tc_editor_dragging(editor), let cursor,
           magnifierFrame(cursor).intersects(dirtyRect) { magnifier(c, at: cursor) }
    }

    func export() -> CGImage? {
        let region = selection
        guard region.selected else { return nil }
        let pixels = pixelRect(region, canvas: bounds.size, image: screenshot)
        guard let crop = screenshot.cropping(to: pixels) else { return nil }
        guard tc_editor_has_marks(editor) else { return crop }
        guard let context = bitmap(crop.width, crop.height) else { return nil }
        let sx = CGFloat(screenshot.width) / bounds.width
        let sy = CGFloat(screenshot.height) / bounds.height
        context.translateBy(x: -pixels.minX, y: CGFloat(crop.height) + pixels.minY)
        context.scaleBy(x: sx, y: -sy)
        let aligned = CGRect(x: pixels.minX / sx, y: pixels.minY / sy,
                             width: pixels.width / sx, height: pixels.height / sy)
        drawImage(crop, in: aligned, into: context)
        renderMarks(editor, source: screenshot, canvas: bounds.size, context: context, preview: false)
        return context.makeImage()
    }
}

func copyText(_ text: String) {
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(text, forType: .string)
}
