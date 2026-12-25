import AppKit
@preconcurrency import ScreenCaptureKit

struct Display {
    let id: CGDirectDisplayID
    let frame: CGRect
    let quartz: CGRect
    let scale: CGFloat

    @MainActor
    init?(_ screen: NSScreen) {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        self.id = id.uint32Value
        frame = screen.frame
        quartz = CGDisplayBounds(self.id)
        scale = screen.backingScaleFactor
    }

    func windowCandidates() -> [CGRect] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { item in
            guard let layer = item[kCGWindowLayer as String] as? Int, layer == 0,
                  let owner = item[kCGWindowOwnerPID as String] as? Int, owner != Int(getpid()),
                  let area = item[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: area) else { return nil }
            let clipped = rect.intersection(quartz)
            guard clipped.width > 24 && clipped.height > 24 else { return nil }
            return clipped.offsetBy(dx: -quartz.minX, dy: -quartz.minY)
        }
    }
}

enum ScreenshotError: LocalizedError {
    case noDisplay, noImage, noText, exportFailed, unsupportedScrollRegion
    var errorDescription: String? {
        switch self {
        case .noDisplay: "无法读取当前显示器。"
        case .noImage: "没有获得截图。请确认已允许屏幕录制。"
        case .noText: "这张截图里没有识别到文字。"
        case .exportFailed: "无法导出图片。"
        case .unsupportedScrollRegion: "长图选区过大或过窄，请调整后重试。"
        }
    }
}

@MainActor
final class ScreenSource {
    let display: Display
    private let filter: SCContentFilter

    init(display: Display, excludingApp: Bool) async throws {
        self.display = display
        let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let screen = available.displays.first(where: { $0.displayID == display.id }) else {
            throw ScreenshotError.noDisplay
        }
        let ownApp = excludingApp ? available.applications.filter { $0.processID == getpid() } : []
        filter = SCContentFilter(display: screen, excludingApplications: ownApp, exceptingWindows: [])
    }

    static func snapshot(display: Display) async throws -> CGImage {
        let config = SCScreenshotConfiguration()
        config.showsCursor = false
        config.width = Int((display.quartz.width * display.scale).rounded())
        config.height = Int((display.quartz.height * display.scale).rounded())
        config.dynamicRange = .sdr
        let result = try await SCScreenshotManager.captureScreenshot(rect: display.quartz, configuration: config)
        guard let image = result.sdrImage else { throw ScreenshotError.noImage }
        return image
    }

    func frame(in region: CGRect) async throws -> ScrollFrame {
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.width = Int((region.width * display.scale).rounded())
        config.height = Int((region.height * display.scale).rounded())
        config.sourceRect = region
        let sample = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config)
        guard let pixels = CMSampleBufferGetImageBuffer(sample),
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA
        else { throw ScreenshotError.noImage }
        return ScrollFrame(pixels: pixels)
    }
}
