import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImageOutput {
    static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        try write(image, to: CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        return data as Data
    }

    static func savePNG(_ image: CGImage, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appending(path: ".tinycast-capture-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: temporary) }

        try write(image, to: CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil))
        try Task.checkCancellation()
        guard rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func write(_ image: CGImage, to destination: CGImageDestination?) throws {
        guard let destination else { throw ScreenshotError.exportFailed }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ScreenshotError.exportFailed }
    }
}

@MainActor
func copyText(_ text: String) {
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(text, forType: .string)
}
