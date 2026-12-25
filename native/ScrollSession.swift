import AppKit

@MainActor
final class ScrollSession {
    private let display: Display
    private let panel: ScrollPanel
    private let worker = ScrollWorker()
    private let ended: (Result<(CGImage, EditorView.Action)?, Error>) -> Void
    private var source: ScreenSource?
    private var monitor: Any?
    private var capture: Task<Void, Never>?
    private var pendingDirection: Int32?
    private var closed = false

    init(display: Display, region: CGRect,
         ended: @escaping (Result<(CGImage, EditorView.Action)?, Error>) -> Void) {
        self.display = display
        panel = ScrollPanel(region: region, display: display)
        self.ended = ended
        panel.receive = { [weak self] in self?.complete($0) }
    }

    func start() {
        panel.orderFrontRegardless()
        pendingDirection = 0
        schedule()
    }

    func cancel() {
        guard !closed else { return }
        closed = true
        capture?.cancel()
        capture = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pendingDirection = nil
        source = nil
        panel.close()
    }

    private func monitorScroll() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let delta = event.scrollingDeltaY
            MainActor.assumeIsolated {
                guard let self, delta != 0, !self.closed else { return }
                let mouse = NSEvent.mouseLocation
                let point = CGPoint(x: mouse.x - self.display.frame.minX, y: self.display.frame.maxY - mouse.y)
                guard self.panel.region.contains(point) else { return }
                self.pendingDirection = delta < 0 ? 1 : -1
                self.schedule()
            }
        }
    }

    private func schedule() {
        guard capture == nil, !closed else { return }
        capture = Task { [weak self] in
            guard let self else { return }
            defer { capture = nil }
            do {
                if source == nil { source = try await ScreenSource(display: display, excludingApp: true) }
                guard !closed, let source else { return }
                while let direction = pendingDirection, !Task.isCancelled {
                    pendingDirection = nil
                    if direction != 0 { try await Task.sleep(for: .milliseconds(100)) }
                    let frame = try await source.frame(in: panel.region)
                    try Task.checkCancellation()
                    let update = await worker.add(frame, direction: direction)
                    try Task.checkCancellation()
                    updatePanel(update)
                    if direction == 0, !closed { monitorScroll() }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !closed else { return }
                cancel()
                ended(.failure(error))
            }
        }
    }

    private func updatePanel(_ update: ScrollWorker.Update) {
        switch update {
        case .idle: break
        case let .appended(image, height):
            panel.message.stringValue = "\(height) px · 请沿同一方向缓慢滚动"
            if let image { panel.thumbnail.image = NSImage(cgImage: image, size: .zero) }
        case .limit:
            panel.message.stringValue = "已达到长图上限，可复制或保存。"
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            pendingDirection = nil
        case .unsupported:
            cancel()
            ended(.failure(ScreenshotError.unsupportedScrollRegion))
        }
    }

    private func complete(_ action: EditorView.Action) {
        guard !closed else { return }
        cancel()
        if action == .close {
            ended(.success(nil))
            return
        }
        Task { [worker, ended] in
            if let image = await worker.finish() {
                ended(.success((image, action)))
            } else {
                ended(.failure(ScreenshotError.noImage))
            }
        }
    }
}
