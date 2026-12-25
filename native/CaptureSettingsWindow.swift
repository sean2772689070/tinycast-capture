import AppKit

@MainActor
final class CaptureSettingsWindow: NSWindow {
    private let display = NSPopUpButton(frame: .zero, pullsDown: false)
    private let completion = NSPopUpButton(frame: .zero, pullsDown: false)
    private let magnifier = NSButton(checkboxWithTitle: "框选前显示放大镜和色值", target: nil, action: nil)

    init(settings: CaptureRequest) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 420, height: 180),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "截图设置"
        isReleasedWhenClosed = false

        display.addItems(withTitles: ["鼠标所在屏幕", "主屏幕"])
        display.selectItem(at: CaptureRequest.Destination.allCases.firstIndex(of: settings.destination) ?? 0)
        display.setAccessibilityLabel("默认显示器")
        completion.addItems(withTitles: ["复制图片", "存储 PNG", "置顶图片"])
        completion.selectItem(at: CaptureRequest.Completion.allCases.firstIndex(of: settings.completion) ?? 0)
        completion.setAccessibilityLabel("回车或双击时")
        magnifier.state = settings.showsMagnifier ? .on : .off

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "默认显示器"), display],
            [NSTextField(labelWithString: "回车或双击时"), completion],
            [NSGridCell.emptyContentView, magnifier],
        ])
        grid.columnSpacing = 18
        grid.rowSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading

        let save = NSButton(title: "存储", target: self, action: #selector(saveSettings))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        let stack = NSStackView(views: [grid, save])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 17
        stack.translatesAutoresizingMaskIntoConstraints = false
        guard let contentView else { return }
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        center()
    }

    @objc private func saveSettings() {
        let settings = CaptureRequest(destination: CaptureRequest.Destination.allCases[display.indexOfSelectedItem],
                                      showsMagnifier: magnifier.state == .on,
                                      completion: CaptureRequest.Completion.allCases[completion.indexOfSelectedItem])
        settings.save()
        close()
    }
}
