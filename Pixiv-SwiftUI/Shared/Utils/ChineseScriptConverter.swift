import Foundation

/// 小说正文繁简中文转换工具（基于系统 ICU StringTransform，自动跳过日文段落）
enum ChineseScriptConverter {
    private nonisolated static let toSimplifiedTransform = StringTransform("Hant-Hans")
    private nonisolated static let toTraditionalTransform = StringTransform("Hans-Hant")

    /// 根据指定模式转换文本；若文本疑似日文原文则保持原样
    nonisolated static func convert(_ text: String, mode: ChineseScriptConversion) -> String {
        guard mode != .off, !text.isEmpty else {
            return text
        }
        guard !isLikelyJapanese(text) else {
            return text
        }

        let transform: StringTransform
        switch mode {
        case .off:
            return text
        case .toSimplified:
            transform = toSimplifiedTransform
        case .toTraditional:
            transform = toTraditionalTransform
        }
        return text.applyingTransform(transform, reverse: false) ?? text
    }

    /// 粗略判断段落是否为日文（包含足够数量且占比达标的平/片假名），避免误改日文汉字
    nonisolated static func isLikelyJapanese(_ text: String) -> Bool {
        var kanaCount = 0
        var cjkAndKanaCount = 0

        for scalar in text.unicodeScalars {
            let value = scalar.value
            let isHiragana = (0x3040...0x309F).contains(value)
            let isKatakana = (0x30A0...0x30FF).contains(value)
            let isCJK = (0x4E00...0x9FFF).contains(value)
                || (0x3400...0x4DBF).contains(value)
                || (0xF900...0xFAFF).contains(value)

            if isHiragana || isKatakana {
                kanaCount += 1
                cjkAndKanaCount += 1
            } else if isCJK {
                cjkAndKanaCount += 1
            }
        }

        guard kanaCount >= 3 else { return false }
        return Double(kanaCount) / Double(max(1, cjkAndKanaCount)) >= 0.15
    }
}
