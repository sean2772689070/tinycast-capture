import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class CaptureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class CaptureApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var overlay: CaptureWindow?
    private var view: EditorView?
    private var display: Display?
    private var running = false
    private var busy = false
    private var recognitionTask: Task<Void, Never>?
    private var pins: [NSWindow] = []
    private var auxiliary: NSWindow?
    private var scrollPanel: ScrollPanel?
    private var scrollSource: ScreenSource?
    private var worker: ScrollWorker?
    private var scrollEvents: Any?
    private var scrollTimer: Timer?
    private var pendingScroll: Int32 = 0
    private var captureInFlight = false
    private var fixture = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self,
            andSelector: #selector(captureURL(_:reply:)), forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL))
        let args = CommandLine.arguments
        fixture = args.contains("--fixture") || args.contains("--self-test")
        if args.contains("--self-test") {
            selfTest()
        } else if let index = args.firstIndex(of: "--ocr-self-test"), args.indices.contains(index + 1) {
            testOCR(path: args[index + 1])
        } else if args.contains("--translation-self-test") {
            let line = ReadLine(text: "Hello", rect: CGRect(x: 0, y: 0, width: 60, height: 14))
            guard TranslationViewFactory.view(lines: [line], source: "en", target: "zh-Hans", done: { _ in }) != nil
            else { exit(5) }
            print("On-demand translation component loaded")
            exit(0)
        } else {
            begin()
        }
    }

    @objc private func captureURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let url = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              URL(string: url)?.host == "capture" else { return }
        begin()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        begin()
        return true
    }

    func begin(on chosen: Display? = nil) {
        guard !running else { return }
        running = true
        guard fixture || CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            alert("需要屏幕录制权限", detail: "请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中允许 TinyCast Capture，随后重新启动截图。")
            settle()
            return
        }
        let mouse = NSEvent.mouseLocation
        guard let current = chosen ?? (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)
            .flatMap(Display.init) else {
            report(ScreenshotError.noDisplay)
            settle()
            return
        }
        display = current
        let candidates = current.windowCandidates()
        Task {
            do {
                let image: CGImage
                if fixture {
                    image = makeFixture(current)
                } else {
                    let source = try await ScreenSource(display: current, excludingApp: false)
                    image = try await source.frame()
                }
                showEditor(current, image: image, candidates: candidates)
            } catch {
                report(error)
                settle()
            }
        }
    }

    private func showEditor(_ current: Display, image: CGImage, candidates: [CGRect]) {
        let window = CaptureWindow(contentRect: current.frame, styleMask: .borderless,
                                   backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.backgroundColor = .black
        window.acceptsMouseMovedEvents = true
        window.hasShadow = false
        let editor = EditorView(frame: CGRect(origin: .zero, size: current.frame.size),
                                screenshot: image, windowRects: candidates)
        editor.action = { [weak self] action in self?.handle(action) }
        window.contentView = editor
        overlay = window
        view = editor
        window.makeFirstResponder(editor)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        NSCursor.crosshair.set()
    }

    private func handle(_ action: EditorView.Action) {
        if action == .close { settle(); return }
        guard !busy, let view else { return }
        switch action {
        case .nextDisplay:
            let screens = NSScreen.screens.compactMap(Display.init)
            guard screens.count > 1, let index = screens.firstIndex(where: { $0.id == display?.id })
            else { return }
            clearOverlay()
            running = false
            begin(on: screens[(index + 1) % screens.count])
        case .scroll: startScroll()
        case .copy, .save, .pin, .share:
            guard let image = view.export() else { return }
            output(image, action)
        case .text, .redact, .translate:
            guard let image = view.export() else { return }
            recognize(action, editor: view, image: image)
        case .close: break
        }
    }

    private func recognize(_ action: EditorView.Action, editor: EditorView, image: CGImage) {
        let region = editor.selection
        busy = true
        editor.setRecognitionStatus("百度 OCR 正在读取…  Esc 取消")
        recognitionTask = Task { [weak self, weak editor] in
            do {
                let result = try await ReadLine.recognize(image, in: region, forRedaction: action == .redact)
                try Task.checkCancellation()
                guard let self, let editor, self.view === editor else { return }
                recognitionTask = nil
                editor.setRecognitionStatus(nil)
                guard editor.selection == region else { busy = false; return }
                switch action {
                case .text: showText(result.lines, truncated: result.truncated)
                case .redact:
                    let count = applyOCR(8, to: editor, lines: result.lines)
                    if count == 0 {
                        alert("未检测到可自动遮盖的个人信息", detail: "仍可使用马赛克工具手动遮盖。")
                    } else if result.truncated || result.lines.contains(where: { $0.kind == 0 && !$0.rect.selected }) {
                        alert("打码结果需要复核", detail: "部分文字没有返回位置或超出了单次识别上限，请检查后再共享。")
                    }
                case .translate:
                    let positioned = result.lines.filter { $0.rect.selected }
                    if positioned.isEmpty {
                        alert("无法定位译文", detail: "百度 OCR 返回了文字，但没有返回可用于原位翻译的位置。")
                    } else {
                        startTranslation(positioned, in: editor)
                        return
                    }
                default: break
                }
                busy = false
            } catch {
                guard let self, let editor, self.view === editor else { return }
                recognitionTask = nil
                editor.setRecognitionStatus(nil)
                busy = false
                if !(error is CancellationError) { report(error) }
            }
        }
    }

    private func showText(_ lines: [ReadLine], truncated: Bool) {
        let text = lines.map(\.text).joined(separator: "\n")
        let alert = NSAlert()
        alert.messageText = "提取的文字"
        if truncated { alert.informativeText = "已达到单次识别长度上限。可以缩小选区再识别剩余内容。" }
        alert.addButton(withTitle: "复制文字")
        alert.addButton(withTitle: "返回截图")
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 380, height: 225))
        scroll.hasVerticalScroller = true
        let document = NSTextView(frame: scroll.bounds)
        document.isEditable = false
        document.isVerticallyResizable = true
        document.autoresizingMask = [.width]
        document.textContainer?.widthTracksTextView = true
        document.string = text
        scroll.documentView = document
        alert.accessoryView = scroll
        if present(alert) == .alertFirstButtonReturn { copyText(text) }
    }

    private func startTranslation(_ lines: [ReadLine], in editor: EditorView) {
        overlay?.level = .normal
        guard let (source, target) = translationTarget(for: lines) else {
            overlay?.level = .screenSaver
            overlay?.makeKeyAndOrderFront(nil)
            busy = false
            return
        }
        let panel = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 340, height: 108),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "截图翻译"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        guard let content = TranslationViewFactory.view(lines: lines, source: source, target: target, done: { [weak self, weak editor, weak panel] result in
            guard let self, panel != nil, auxiliary === panel, let editor, view === editor else { return }
            auxiliary = nil
            panel?.close()
            busy = false
            overlay?.level = .screenSaver
            overlay?.makeKeyAndOrderFront(nil)
            switch result {
            case let .success(translated):
                _ = applyOCR(9, to: editor, lines: translated)
            case let .failure(error): report(error)
            }
        }) else {
            busy = false
            overlay?.level = .screenSaver
            alert("无法加载系统翻译组件", detail: "请重新构建或安装 TinyCast Capture。")
            return
        }
        panel.contentView = content
        auxiliary = panel
        panel.center()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func startScroll() {
        guard let display, let editor = view, editor.selection.selected else { return }
        let region = editor.selection
        let panel = ScrollPanel(region: region, display: display)
        panel.receive = { [weak self] action in self?.finishScroll(action) }
        scrollPanel = panel
        overlay?.orderOut(nil)
        panel.orderFrontRegardless()
        let worker = ScrollWorker()
        self.worker = worker
        Task { [self] in
            do {
                let source = try await ScreenSource(display: display, excludingApp: true)
                guard self.worker === worker else { return }
                scrollSource = source
                captureInFlight = true
                let first = try await source.frame(in: region)
                let update = await worker.add(first, direction: 0)
                guard self.worker === worker else { return }
                captureInFlight = false
                updateScroll(update)
                scrollEvents = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    let delta = event.scrollingDeltaY
                    Task { @MainActor in
                        guard let self, delta != 0, let panel = self.scrollPanel else { return }
                        let mouse = NSEvent.mouseLocation
                        let local = CGPoint(x: mouse.x - display.frame.minX, y: display.frame.maxY - mouse.y)
                        guard panel.region.contains(local) else { return }
                        self.pendingScroll = delta < 0 ? 1 : -1
                    }
                }
                let timer = Timer(timeInterval: 0.13, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.captureScrollFrame() }
                }
                scrollTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            } catch {
                guard self.worker === worker else { return }
                closeScroll()
                overlay?.makeKeyAndOrderFront(nil)
                report(error)
            }
        }
    }

    private func captureScrollFrame() {
        guard !captureInFlight, pendingScroll != 0,
              let panel = scrollPanel, let source = scrollSource, let worker else { return }
        let direction = pendingScroll
        pendingScroll = 0
        captureInFlight = true
        Task {
            do {
                let frame = try await source.frame(in: panel.region)
                let update = await worker.add(frame, direction: direction)
                guard self.worker === worker else { return }
                captureInFlight = false
                updateScroll(update)
            } catch {
                guard self.worker === worker else { return }
                captureInFlight = false
                panel.message.stringValue = error.localizedDescription
            }
        }
    }

    private func updateScroll(_ update: ScrollWorker.Update) {
        guard let panel = scrollPanel else { return }
        switch update {
        case .idle: break
        case let .appended(image, height):
            panel.message.stringValue = "\(height) px · 请沿同一方向缓慢滚动"
            if let image { panel.thumbnail.image = NSImage(cgImage: image, size: .zero) }
        case .limit:
            panel.message.stringValue = "已达到长图上限，可复制或保存。"
        case .unsupported:
            closeScroll()
            overlay?.makeKeyAndOrderFront(nil)
            alert("长图选区过大或过窄", detail: "请调整选区后重试。")
        }
    }

    private func finishScroll(_ action: EditorView.Action) {
        guard let worker else { return }
        closeScroll()
        if action == .close {
            overlay?.makeKeyAndOrderFront(nil)
            return
        }
        Task {
            guard let image = await worker.finish() else {
                overlay?.makeKeyAndOrderFront(nil)
                report(ScreenshotError.noImage)
                return
            }
            output(image, action)
        }
    }

    private func closeScroll() {
        scrollTimer?.invalidate()
        scrollTimer = nil
        if let scrollEvents { NSEvent.removeMonitor(scrollEvents) }
        scrollEvents = nil
        scrollPanel?.close()
        scrollPanel = nil
        scrollSource = nil
        worker = nil
        pendingScroll = 0
        captureInFlight = false
    }

    private func output(_ image: CGImage, _ action: EditorView.Action) {
        switch action {
        case .copy, .save:
            busy = true
            overlay?.orderOut(nil)
            Task {
                guard let data = await Task.detached(priority: .userInitiated, operation: { png(image) }).value else {
                    busy = false
                    overlay?.makeKeyAndOrderFront(nil)
                    report(ScreenshotError.exportFailed)
                    return
                }
                if action == .copy {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setData(data, forType: .png)
                    settle()
                } else {
                    let save = NSSavePanel()
                    save.nameFieldStringValue = "截图 \(Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false).timeSeparator(.omitted))).png"
                    save.allowedContentTypes = [.png]
                    save.canCreateDirectories = true
                    NSApp.activate()
                    if save.runModal() == .OK, let url = save.url {
                        do { try data.write(to: url, options: .atomic); settle() }
                        catch { busy = false; overlay?.makeKeyAndOrderFront(nil); report(error) }
                    } else {
                        busy = false
                        overlay?.makeKeyAndOrderFront(nil)
                    }
                }
            }
        case .pin:
            pin(image)
            settle()
        case .share:
            guard let view else { return }
            let item = NSImage(cgImage: image, size: .zero)
            let picker = NSSharingServicePicker(items: [item])
            picker.show(relativeTo: view.selection, of: view, preferredEdge: .maxY)
        default: break
        }
    }

    private func pin(_ image: CGImage) {
        let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 700)
        let factor = min(1 / (NSScreen.main?.backingScaleFactor ?? 1),
                         visible.width * 0.65 / CGFloat(image.width),
                         visible.height * 0.65 / CGFloat(image.height))
        let size = CGSize(width: max(110, CGFloat(image.width) * factor),
                          height: max(45, CGFloat(image.height) * factor))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "截图置顶"
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isMovableByWindowBackground = true
        window.delegate = self
        let imageView = NSImageView(image: NSImage(cgImage: image, size: .zero))
        imageView.imageScaling = .scaleProportionallyUpOrDown
        window.contentView = imageView
        window.center()
        pins.append(window)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if auxiliary === window {
            auxiliary = nil
            busy = false
            overlay?.level = .screenSaver
            overlay?.makeKeyAndOrderFront(nil)
        }
        pins.removeAll { $0 === window }
        if !running && pins.isEmpty { NSApp.terminate(nil) }
    }

    private func clearOverlay() {
        overlay?.orderOut(nil)
        overlay?.close()
        overlay = nil
        view = nil
        NSCursor.arrow.set()
    }

    private func settle() {
        recognitionTask?.cancel()
        recognitionTask = nil
        closeScroll()
        clearOverlay()
        let panel = auxiliary
        auxiliary = nil
        panel?.close()
        display = nil
        running = false
        busy = false
        if pins.isEmpty { NSApp.terminate(nil) }
    }

    private func present(_ alert: NSAlert) -> NSApplication.ModalResponse {
        let old = overlay?.level
        overlay?.level = .normal
        NSApp.activate()
        let result = alert.runModal()
        if let old {
            overlay?.level = old
            overlay?.makeKeyAndOrderFront(nil)
        }
        return result
    }

    private func alert(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "好")
        _ = present(alert)
    }

    private func report(_ error: Error) {
        alert("截图操作未完成", detail: error.localizedDescription)
    }

    private func makeFixture(_ screen: Display) -> CGImage {
        let width = Int(screen.frame.width * screen.scale)
        let height = Int(screen.frame.height * screen.scale)
        let context = bitmap(width, height)!
        context.setFillColor(rgba(0x25324aff))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for index in 0..<9 {
            let x = 60 + (index % 3) * (width - 120) / 3
            let y = 80 + (index / 3) * (height - 160) / 3
            context.setFillColor(rgba([0xf6be68ff, 0x48c3a9ff, 0x71a5f3ff][index % 3]))
            context.fill(CGRect(x: x, y: y, width: (width - 220) / 3, height: (height - 260) / 3))
        }
        return context.makeImage()!
    }

    private func testOCR(path: String) {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { exit(6) }
        Task {
            do {
                let result = try await ReadLine.recognize(image,
                    in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                for line in result.lines { print("\(line.rect) \(line.text)") }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data(error.localizedDescription.utf8))
                exit(7)
            }
        }
    }

    private func selfTest() {
        guard let screen = NSScreen.main.flatMap(Display.init) else { exit(2) }
        let image = makeFixture(screen)
        let canvas = CGRect(origin: .zero, size: screen.frame.size)
        let editor = EditorView(frame: canvas, screenshot: image, windowRects: [])
        let region = CGRect(x: 20, y: 25, width: 240, height: 140)
        tc_editor_select(editor.editor, region.core)
        tc_editor_config(editor.editor, 1, 0xff4444ff, 3)
        tc_editor_event(editor.editor, 0, CGPoint(x: 45, y: 50).core)
        tc_editor_event(editor.editor, 2, CGPoint(x: 145, y: 90).core)
        guard let exported = editor.export(),
              exported.width == Int(240 * screen.scale), exported.height == Int(140 * screen.scale),
              let bytes = png(exported), bytes.starts(with: [137, 80, 78, 71]) else { exit(3) }
        let lines = [ReadLine(text: "name@example.com", rect: CGRect(x: 30, y: 40, width: 80, height: 12)),
                     ReadLine(text: "普通文本", rect: CGRect(x: 30, y: 75, width: 60, height: 12))]
        guard applyOCR(8, to: editor, lines: lines) == 1 else { exit(4) }
        print("AppKit/Rust capture editor self-test passed (\(exported.width) × \(exported.height), \(bytes.count) PNG bytes)")
        exit(0)
    }
}
