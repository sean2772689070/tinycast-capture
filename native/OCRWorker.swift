import CoreGraphics
import Darwin
import Foundation

struct OCRResult: Sendable {
    let lines: [ReadLine]
    let truncated: Bool
}

enum OCRWorkerError: LocalizedError {
    case notInstalled, missingWorker, invalidResponse, failed(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled: "本地 Unlimited-OCR 尚未安装，请在项目目录运行 ./ocr/install.sh。"
        case .missingWorker: "应用中缺少 OCR 组件，请重新安装 TinyCast Capture。"
        case .invalidResponse: "Unlimited-OCR 未返回有效的识别结果。"
        case .failed(let message): "Unlimited-OCR 运行失败。\n\(message)"
        }
    }
}

/// The worker receives PNG bytes over a local pipe and exists only during a recognition request.
private final class OCRProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var child: Process?
    private var cancelled = false

    struct Response: Decodable {
        struct Block: Decodable {
            let text: String
            let box: [Double]?
        }

        let blocks: [Block]?
        let truncated: Bool?
        let error: String?
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            if let child, child.isRunning { child.terminate() }
        }
    }

    func read(_ png: Data) throws -> Response {
        let appFiles = FileManager.default
        let home = appFiles.homeDirectoryForCurrentUser
        let runtime = home.appending(path: "Library/Application Support/TinyCast Capture/OCR", directoryHint: .isDirectory)
        let python = runtime.appending(path: "venv/bin/python")
        let model = runtime.appending(path: "model", directoryHint: .isDirectory)
        let marker = model.appending(path: ".tinycast-model-revision")
        guard appFiles.isExecutableFile(atPath: python.path), appFiles.fileExists(atPath: marker.path)
        else { throw OCRWorkerError.notInstalled }
        guard let script = Bundle.main.url(forResource: "worker", withExtension: "py")
        else { throw OCRWorkerError.missingWorker }

        let worker = Process()
        let input = Pipe()
        let output = Pipe()
        let writer = input.fileHandleForWriting
        // If Python exits early, report the pipe error without terminating the capture application.
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        worker.executableURL = python
        worker.arguments = ["-I", script.path, "--model", model.path]
        worker.standardInput = input
        worker.standardOutput = output
        worker.standardError = FileHandle.nullDevice
        worker.environment = [
            "HOME": home.path,
            "LANG": "en_US.UTF-8",
            "HF_HUB_OFFLINE": "1",
            "HF_HUB_DISABLE_TELEMETRY": "1",
            "TRANSFORMERS_OFFLINE": "1",
            "TOKENIZERS_PARALLELISM": "false",
        ]

        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            try worker.run()
            child = worker
        }
        defer { lock.withLock { child = nil } }

        do {
            try writer.write(contentsOf: png)
            try writer.close()
        } catch {
            try? writer.close()
            cancel()
            worker.waitUntilExit()
            throw error
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        worker.waitUntilExit()
        if lock.withLock({ cancelled }) { throw CancellationError() }
        guard worker.terminationStatus == 0, let result = try? JSONDecoder().decode(Response.self, from: data)
        else { throw OCRWorkerError.invalidResponse }
        if let error = result.error { throw OCRWorkerError.failed(error) }
        return result
    }
}

enum BaiduOCR {
    static func recognize(_ image: CGImage, in region: CGRect) async throws -> OCRResult {
        let worker = OCRProcess()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                guard let payload = png(image) else { throw ScreenshotError.exportFailed }
                let result = try worker.read(payload)
                let lines = (result.blocks ?? []).compactMap { block -> ReadLine? in
                    guard !block.text.isEmpty else { return nil }
                    let rect: CGRect
                    if let b = block.box, b.count == 4, b.allSatisfy({ (0...1).contains($0) }),
                       b[0] < b[2], b[1] < b[3] {
                        rect = CGRect(x: region.minX + b[0] * region.width, y: region.minY + b[1] * region.height,
                                      width: (b[2] - b[0]) * region.width, height: (b[3] - b[1]) * region.height)
                    } else {
                        rect = .zero
                    }
                    return ReadLine(text: block.text, rect: rect)
                }
                return OCRResult(lines: lines, truncated: result.truncated ?? false)
            }.value
        } onCancel: {
            worker.cancel()
        }
    }
}
