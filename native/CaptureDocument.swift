import AppKit

@MainActor
final class CaptureDocument {
    enum PointerPhase: UInt32 { case down, drag, up }
    enum RecognitionEdit: UInt32 { case redact = 8, translation = 9 }

    let screenshot: CGImage
    let canvas: CGSize
    private let handle: OpaquePointer

    init(screenshot: CGImage, canvas: CGSize) {
        self.screenshot = screenshot
        self.canvas = canvas
        handle = tc_editor_new(canvas.width, canvas.height)!
    }

    isolated deinit { tc_editor_free(handle) }

    var selection: CGRect { CGRect(tc_editor_state(handle)) }
    var isDragging: Bool { tc_editor_dragging(handle) }

    func select(_ rect: CGRect) { tc_editor_select(handle, rect.core) }

    func configure(tool: UInt32, ink: UInt32, width: Double) {
        tc_editor_config(handle, tool, ink, width)
    }

    func pointer(_ phase: PointerPhase, at point: CGPoint) {
        tc_editor_event(handle, phase.rawValue, point.core)
    }

    func history(redo: Bool) { tc_editor_history(handle, redo) }

    func insert(_ text: String, at point: CGPoint) {
        let bytes = Array(text.utf8)
        bytes.withUnsafeBufferPointer { tc_editor_text(handle, point.core, $0.baseAddress, $0.count) }
    }

    func apply(_ edit: RecognitionEdit, lines: [ReadLine]) -> Int {
        var text = Data()
        var metadata: [(offset: Int, count: Int, line: ReadLine)] = []
        metadata.reserveCapacity(lines.count)
        for line in lines {
            let utf8 = line.text.utf8
            metadata.append((text.count, utf8.count, line))
            text.append(contentsOf: utf8)
        }

        return text.withUnsafeBytes { raw in
            let start = raw.bindMemory(to: UInt8.self).baseAddress
            let observations = metadata.map { item in
                TCOcrLine(rect: item.line.rect.core, text: start?.advanced(by: item.offset),
                          len: item.count, kind: item.line.kind)
            }
            return observations.withUnsafeBufferPointer {
                tc_editor_ocr(handle, edit.rawValue, $0.baseAddress, $0.count)
            }
        }
    }

    func render(in context: CGContext, preview: Bool) {
        renderMarks(handle, source: screenshot, canvas: canvas, context: context, preview: preview)
    }

    func export() -> CGImage? {
        let region = selection
        guard region.selected else { return nil }
        let pixels = pixelRect(region, canvas: canvas, image: screenshot)
        guard let crop = screenshot.cropping(to: pixels) else { return nil }
        guard tc_editor_has_marks(handle) else { return crop }
        guard let context = bitmap(crop.width, crop.height) else { return nil }
        let sx = CGFloat(screenshot.width) / canvas.width
        let sy = CGFloat(screenshot.height) / canvas.height
        context.translateBy(x: -pixels.minX, y: CGFloat(crop.height) + pixels.minY)
        context.scaleBy(x: sx, y: -sy)
        let aligned = CGRect(x: pixels.minX / sx, y: pixels.minY / sy,
                             width: pixels.width / sx, height: pixels.height / sy)
        drawImage(crop, in: aligned, into: context)
        render(in: context, preview: false)
        return context.makeImage()
    }
}
