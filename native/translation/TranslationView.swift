import AppKit
import SwiftUI
import Translation

public typealias TranslationDone = @convention(block) (NSArray?, NSError?) -> Void

@_cdecl("tc_translation_create")
public func tcTranslationCreate(_ texts: UnsafeRawPointer, _ sourceCode: UnsafeRawPointer,
                                _ targetCode: UnsafeRawPointer, _ done: @escaping TranslationDone) -> UnsafeMutableRawPointer {
    let address = MainActor.assumeIsolated {
        let lines = Unmanaged<NSArray>.fromOpaque(texts).takeUnretainedValue() as? [String] ?? []
        let source = Unmanaged<NSString>.fromOpaque(sourceCode).takeUnretainedValue() as String
        let target = Unmanaged<NSString>.fromOpaque(targetCode).takeUnretainedValue() as String
        let sourceLanguage = source == "und" ? nil : Locale.Language(identifier: source)
        let targetLanguage = Locale.Language(identifier: target)
        let config: TranslationSession.Configuration
        if #available(macOS 26.4, *) {
            config = .init(source: sourceLanguage, target: targetLanguage, preferredStrategy: .lowLatency)
        } else {
            config = .init(source: sourceLanguage, target: targetLanguage)
        }
        let view = NSHostingView(rootView: TranslateLines(lines: lines, config: config, done: done))
        return UInt(bitPattern: Unmanaged.passRetained(view as NSView).toOpaque())
    }
    return UnsafeMutableRawPointer(bitPattern: address)!
}

@MainActor
private struct TranslateLines: View {
    let lines: [String]
    let config: TranslationSession.Configuration
    let done: TranslationDone

    var body: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("正在使用系统翻译…\n首次使用时，系统可能要求下载语言包。")
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(26)
        .translationTask(config) { session in
            do {
                if !(await session.isReady) { try await session.prepareTranslation() }
                let results = try await session.translations(from: lines.enumerated().map { index, line in
                    TranslationSession.Request(sourceText: line, clientIdentifier: String(index))
                })
                var translated = Array(repeating: "", count: lines.count)
                for response in results {
                    if let key = response.clientIdentifier, let index = Int(key), translated.indices.contains(index) {
                        translated[index] = response.targetText
                    }
                }
                done(translated as NSArray, nil)
            } catch {
                done(nil, error as NSError)
            }
        }
    }
}
