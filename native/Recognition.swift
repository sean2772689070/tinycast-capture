import AppKit
import NaturalLanguage
import Vision

struct ReadLine: Sendable {
    let text: String
    let rect: CGRect
    let kind: UInt32

    init(text: String, rect: CGRect, kind: UInt32 = 0) {
        self.text = text
        self.rect = rect
        self.kind = kind
    }

    static func recognize(_ image: CGImage, in region: CGRect, forRedaction: Bool = false) async throws -> [Self] {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant"]
            let handler = VNImageRequestHandler(cgImage: image)
            try handler.perform([request])
            func mapped(_ box: CGRect) -> CGRect {
                CGRect(x: region.minX + box.minX * region.width,
                       y: region.minY + (1 - box.maxY) * region.height,
                       width: box.width * region.width, height: box.height * region.height)
            }
            var result = (request.results ?? []).compactMap { observation -> Self? in
                guard let top = observation.topCandidates(1).first else { return nil }
                return Self(text: top.string, rect: mapped(observation.boundingBox))
            }
            if forRedaction {
                let faces = VNDetectFaceRectanglesRequest()
                let tiles = VNDetectRectanglesRequest()
                tiles.minimumAspectRatio = 0.78
                tiles.minimumSize = Float(18 / max(18, min(region.width, region.height)))
                tiles.minimumConfidence = 0.45
                tiles.maximumObservations = 96
                try handler.perform([faces, tiles])
                result += (faces.results ?? []).map { Self(text: "", rect: mapped($0.boundingBox), kind: 1) }
                result += (tiles.results ?? []).map { Self(text: "", rect: mapped($0.boundingBox), kind: 2) }
            }
            guard forRedaction || !result.isEmpty else { throw ScreenshotError.noText }
            return result
        }.value
    }
}

@MainActor
func applyOCR(_ action: UInt32, to editor: EditorView, lines: [ReadLine]) -> Int {
    var text = Data()
    var offsets: [Int] = []
    for line in lines {
        offsets.append(text.count)
        text.append(contentsOf: line.text.utf8)
    }
    let count = text.withUnsafeBytes { raw in
        let start = raw.bindMemory(to: UInt8.self).baseAddress
        let input = zip(lines, offsets).map { line, offset in
            TCOcrLine(rect: line.rect.core, text: start?.advanced(by: offset), len: line.text.utf8.count, kind: line.kind)
        }
        return input.withUnsafeBufferPointer { tc_editor_ocr(editor.editor, action, $0.baseAddress, $0.count) }
    }
    editor.needsDisplay = true
    return count
}

@MainActor
func translationTarget(for lines: [ReadLine]) -> (String, String)? {
    let sample = lines.map(\.text).joined(separator: "\n")
    let detector = NLLanguageRecognizer()
    detector.processString(sample)
    let source = detector.dominantLanguage?.rawValue ?? "und"
    let alert = NSAlert()
    alert.messageText = "选择翻译语言"
    alert.addButton(withTitle: "翻译")
    alert.addButton(withTitle: "取消")
    let picker = NSPopUpButton(frame: CGRect(x: 0, y: 0, width: 245, height: 27), pullsDown: false)
    let options = [("简体中文", "zh-Hans"), ("繁體中文", "zh-Hant"), ("English", "en"),
        ("日本語", "ja"), ("한국어", "ko"), ("Français", "fr"), ("Deutsch", "de"), ("Español", "es")]
    picker.addItems(withTitles: options.map(\.0))
    picker.selectItem(at: source.hasPrefix("zh") ? 2 : 0)
    alert.accessoryView = picker
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    return (source, options[picker.indexOfSelectedItem].1)
}

typealias TranslationDone = @convention(block) (NSArray?, NSError?) -> Void
typealias TranslationFactory = @convention(c) (UnsafeRawPointer, UnsafeRawPointer, UnsafeRawPointer,
                                              TranslationDone) -> UnsafeMutableRawPointer

@MainActor
enum TranslationViewFactory {
    private static let make: TranslationFactory? = {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return nil }
        let executable = plugins.appending(path: "CaptureTranslation.bundle/Contents/MacOS/CaptureTranslation")
        guard let handle = dlopen(executable.path, RTLD_LOCAL | RTLD_NOW),
              let address = dlsym(handle, "tc_translation_create") else { return nil }
        return unsafeBitCast(address, to: TranslationFactory.self)
    }()

    static func view(lines: [ReadLine], source: String, target: String,
                     done: @escaping @MainActor (Result<[ReadLine], Error>) -> Void) -> NSView? {
        guard let make else { return nil }
        let texts = lines.map(\.text) as NSArray
        let source = source as NSString
        let target = target as NSString
        let completion: TranslationDone = { output, error in
            // The translation component always invokes this completion on the main actor.
            MainActor.assumeIsolated {
                if let error { done(.failure(error)); return }
                let translated = (output as? [String] ?? []).enumerated().compactMap { entry in
                    lines.indices.contains(entry.offset) && !entry.element.isEmpty
                        ? ReadLine(text: entry.element, rect: lines[entry.offset].rect) : nil
                }
                done(.success(translated))
            }
        }
        return withExtendedLifetime((texts, source, target)) {
            let pointer = make(Unmanaged.passUnretained(texts).toOpaque(),
                Unmanaged.passUnretained(source).toOpaque(), Unmanaged.passUnretained(target).toOpaque(), completion)
            return Unmanaged<NSView>.fromOpaque(pointer).takeRetainedValue()
        }
    }
}
