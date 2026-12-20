import SwiftUI

/// 轻量级块级 Markdown 渲染视图（零第三方依赖，行内语法交由 AttributedString 处理）
struct MarkdownBlockView: View {
    let markdown: String

    private var blocks: [MarkdownBlock] {
        MarkdownBlockParser.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineText(text)
                .font(headingFont(for: level))
                .foregroundColor(.primary)
                .padding(.top, level <= 2 ? 6 : 3)
        case .unorderedListItem(let indent, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•")
                    .font(.body.weight(.semibold))
                    .foregroundColor(.secondary)
                inlineText(text)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 12)
        case .orderedListItem(let indent, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .font(.subheadline.monospacedDigit())
                    .foregroundColor(.secondary)
                inlineText(text)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 12)
        case .blockquote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.accentColor.opacity(0.6))
                    .frame(width: 3)
                inlineText(text)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .codeBlock(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.primary)
                    .padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .divider:
            Divider()
                .padding(.vertical, 4)
        case .paragraph(let text):
            inlineText(text)
                .font(.subheadline)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func headingFont(for level: Int) -> Font {
        switch level {
        case 1:
            return .title3.weight(.bold)
        case 2:
            return .headline
        default:
            return .subheadline.weight(.semibold)
        }
    }

    private func inlineText(_ raw: String) -> Text {
        let prepared = MarkdownBlockParser.autolinkBareURLs(in: raw)
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: prepared, options: options) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

private enum MarkdownBlock: Sendable {
    case heading(level: Int, text: String)
    case unorderedListItem(indent: Int, text: String)
    case orderedListItem(indent: Int, marker: String, text: String)
    case blockquote(text: String)
    case codeBlock(code: String)
    case divider
    case paragraph(text: String)
}

private enum MarkdownBlockParser {
    private nonisolated static let trailingPunctuation: Set<Character> = [
        ")", "]", ">", "}", ".", ",", ";", ":", "!", "?",
        "。", "，", "；", "：", "！", "？", "）", "】", "」", "』"
    ]

    static func parse(_ markdown: String) -> [MarkdownBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var blocks: [MarkdownBlock] = []
        var paragraphBuffer: [String] = []
        var quoteBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCodeBlock = false

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            blocks.append(.paragraph(text: paragraphBuffer.joined(separator: "\n")))
            paragraphBuffer.removeAll(keepingCapacity: true)
        }

        func flushQuote() {
            guard !quoteBuffer.isEmpty else { return }
            blocks.append(.blockquote(text: quoteBuffer.joined(separator: "\n")))
            quoteBuffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                flushQuote()
                if inCodeBlock {
                    blocks.append(.codeBlock(code: codeBuffer.joined(separator: "\n")))
                    codeBuffer.removeAll(keepingCapacity: true)
                    inCodeBlock = false
                } else {
                    inCodeBlock = true
                }
                continue
            }

            if inCodeBlock {
                codeBuffer.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                flushQuote()
                continue
            }

            if let heading = parseHeading(trimmed) {
                flushParagraph()
                flushQuote()
                blocks.append(heading)
                continue
            }

            if isDivider(trimmed) {
                flushParagraph()
                flushQuote()
                blocks.append(.divider)
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                let afterMarker = trimmed.dropFirst()
                let quoteText = afterMarker.hasPrefix(" ") ? String(afterMarker.dropFirst()) : String(afterMarker)
                quoteBuffer.append(quoteText)
                continue
            }

            if let listItem = parseUnorderedListItem(line) {
                flushParagraph()
                flushQuote()
                blocks.append(listItem)
                continue
            }

            if let orderedItem = parseOrderedListItem(line) {
                flushParagraph()
                flushQuote()
                blocks.append(orderedItem)
                continue
            }

            flushQuote()
            paragraphBuffer.append(trimmed)
        }

        if inCodeBlock && !codeBuffer.isEmpty {
            blocks.append(.codeBlock(code: codeBuffer.joined(separator: "\n")))
        }
        flushParagraph()
        flushQuote()

        return blocks
    }

    static func autolinkBareURLs(in text: String) -> String {
        guard text.contains("http://") || text.contains("https://") else {
            return text
        }

        let pattern = #"https?://[^\s<>()]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }

        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return text
        }

        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            let matchRange = match.range
            if matchRange.location > 0 {
                let prevChar = nsText.substring(with: NSRange(location: matchRange.location - 1, length: 1))
                if prevChar == "(" || prevChar == "<" || prevChar == "`" || prevChar == "[" {
                    continue
                }
            }

            let rawURL = nsText.substring(with: matchRange)
            var cleanedURL = rawURL
            var suffix = ""
            while let last = cleanedURL.last, trailingPunctuation.contains(last) {
                suffix.insert(last, at: suffix.startIndex)
                cleanedURL.removeLast()
            }

            guard !cleanedURL.isEmpty else { continue }
            let replacement = "[\(cleanedURL)](\(cleanedURL))\(suffix)"
            result.replaceCharacters(in: matchRange, with: replacement)
        }

        return result as String
    }

    private static func parseHeading(_ trimmed: String) -> MarkdownBlock? {
        var level = 0
        var index = trimmed.startIndex
        while index < trimmed.endIndex, trimmed[index] == "#" {
            level += 1
            index = trimmed.index(after: index)
        }
        guard (1...6).contains(level), index < trimmed.endIndex, trimmed[index].isWhitespace else {
            return nil
        }
        let text = trimmed[index...].trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return .heading(level: level, text: text)
    }

    private static func isDivider(_ trimmed: String) -> Bool {
        let condensed = trimmed.filter { !$0.isWhitespace }
        guard condensed.count >= 3, let first = condensed.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return condensed.allSatisfy { $0 == first }
    }

    private static func leadingIndentLevel(_ line: String) -> (indentLevel: Int, content: Substring) {
        var spaces = 0
        var index = line.startIndex
        while index < line.endIndex {
            let char = line[index]
            if char == " " {
                spaces += 1
            } else if char == "\t" {
                spaces += 2
            } else {
                break
            }
            index = line.index(after: index)
        }
        return (min(spaces / 2, 4), line[index...])
    }

    private static func parseUnorderedListItem(_ line: String) -> MarkdownBlock? {
        let (indentLevel, content) = leadingIndentLevel(line)
        guard let marker = content.first, marker == "-" || marker == "*" || marker == "+" else {
            return nil
        }
        let rest = content.dropFirst()
        guard let firstAfter = rest.first, firstAfter.isWhitespace else {
            return nil
        }
        let text = rest.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return .unorderedListItem(indent: indentLevel, text: text)
    }

    private static func parseOrderedListItem(_ line: String) -> MarkdownBlock? {
        let (indentLevel, content) = leadingIndentLevel(line)
        var digitCount = 0
        var index = content.startIndex
        while index < content.endIndex, content[index].isNumber {
            digitCount += 1
            index = content.index(after: index)
        }
        guard digitCount > 0, index < content.endIndex, content[index] == "." else {
            return nil
        }
        let afterDot = content.index(after: index)
        guard afterDot < content.endIndex, content[afterDot].isWhitespace else {
            return nil
        }
        let marker = String(content[content.startIndex...index])
        let text = content[afterDot...].trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return .orderedListItem(indent: indentLevel, marker: marker, text: text)
    }
}

#Preview {
    ScrollView {
        MarkdownBlockView(
            markdown: """
            > 已修正安装包中的版本号，建议重新安装。

            ## 新功能
            - 新增 **诊断日志** 保存与导出
            - 支持 *按需下载* 与 `本地导入` 字体
              - 子列表项示例

            ### 技术细节
            1. 升级 Kingfisher
            2. 重构缓存层

            ```swift
            let version = "0.17.0"
            print(version)
            ```

            ---

            **Full Changelog**: https://github.com/Eslzzyl/Pixiv-SwiftUI/compare/v0.16.3...v0.17.0
            """
        )
        .padding()
    }
}
