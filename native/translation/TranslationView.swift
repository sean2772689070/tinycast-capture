import AppKit
import SwiftUI
@preconcurrency import Translation

public typealias TranslationDone = @MainActor @Sendable @convention(block) (NSArray?, NSError?) -> Void

@MainActor
@_cdecl("tc_translation_create")
public func tcTranslationCreate(_ texts: UnsafeRawPointer, _ sourceCode: UnsafeRawPointer,
                                _ targetCode: UnsafeRawPointer, _ done: @escaping TranslationDone) -> UnsafeMutableRawPointer {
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
    return Unmanaged.passRetained(view as NSView).toOpaque()
}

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
        .translationTask(config, action: Self.translate(lines: lines, done: done))
    }

    nonisolated private static func translate(lines: [String], done: @escaping TranslationDone)
        -> (TranslationSession) async -> Void {
        { session in
            do {
                let requests = lines.enumerated().map { index, line in
                    TranslationSession.Request(sourceText: line, clientIdentifier: String(index))
                }
                let results = try await session.translations(from: requests)
                var translated = Array(repeating: "", count: lines.count)
                for response in results {
                    if let key = response.clientIdentifier, let index = Int(key), translated.indices.contains(index) {
                        translated[index] = response.targetText
                    }
                }
                let output = translated
                await MainActor.run { done(output as NSArray, nil) }
            } catch {
                await MainActor.run { done(nil, error as NSError) }
            }
        }
    }
}
