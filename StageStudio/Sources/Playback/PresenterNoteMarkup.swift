import SwiftUI

enum PresenterNoteSpan: Equatable {
    case text(String)
    case bold(String)
    case tag(String)
}

struct PresenterNoteLine: Equatable, Identifiable {
    let id: Int
    var isAlert: Bool
    var spans: [PresenterNoteSpan]
}

/// 解析演讲者备注中的轻量标记：
/// - 行首 `! `（或 `！ `）：高亮警告行
/// - `【...】` 或 `[CUE ...]`：醒目胶囊标签
/// - `**...**`：加粗强调
enum PresenterNoteMarkup {
    static func parse(_ raw: String) -> [PresenterNoteLine] {
        let lines = raw.components(separatedBy: .newlines)
        return lines.enumerated().map { index, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            var isAlert = false
            var content = line
            if trimmed.hasPrefix("! ") {
                isAlert = true
                if let range = line.range(of: "! ") {
                    content = String(line[range.upperBound...])
                }
            } else if trimmed.hasPrefix("！ ") {
                isAlert = true
                if let range = line.range(of: "！ ") {
                    content = String(line[range.upperBound...])
                }
            }
            return PresenterNoteLine(id: index, isAlert: isAlert, spans: parseSpans(content))
        }
    }

    private static func parseSpans(_ line: String) -> [PresenterNoteSpan] {
        var spans: [PresenterNoteSpan] = []
        var buffer = ""
        var i = line.startIndex

        func flush() {
            if !buffer.isEmpty {
                spans.append(.text(buffer))
                buffer = ""
            }
        }

        while i < line.endIndex {
            // **bold**
            if line[i] == "*",
               let second = line.index(i, offsetBy: 1, limitedBy: line.endIndex),
               second < line.endIndex,
               line[second] == "*" {
                let start = line.index(after: second)
                if start < line.endIndex,
                   let close = line.range(of: "**", range: start..<line.endIndex),
                   close.lowerBound > start {
                    flush()
                    spans.append(.bold(String(line[start..<close.lowerBound])))
                    i = close.upperBound
                    continue
                }
            }
            // 【tag】
            if line[i] == "【" {
                let start = line.index(after: i)
                if let close = line[start...].firstIndex(of: "】"), close > start {
                    flush()
                    spans.append(.tag(String(line[start..<close])))
                    i = line.index(after: close)
                    continue
                }
            }
            // [CUE ...] (case-insensitive)
            if line[i] == "[" {
                let rest = line[i...]
                if rest.count >= 5 {
                    let prefixEnd = line.index(i, offsetBy: 4)
                    let prefix = line[i..<prefixEnd].uppercased()
                    if prefix == "[CUE",
                       let afterCue = line.index(i, offsetBy: 4, limitedBy: line.endIndex),
                       afterCue < line.endIndex,
                       line[afterCue] == " " || line[afterCue] == ":" || line[afterCue] == "]",
                       let close = line[afterCue...].firstIndex(of: "]") {
                        flush()
                        let inner = line[line.index(after: i)..<close].trimmingCharacters(in: .whitespaces)
                        spans.append(.tag(inner))
                        i = line.index(after: close)
                        continue
                    }
                }
            }
            buffer.append(line[i])
            i = line.index(after: i)
        }
        flush()
        if spans.isEmpty { spans.append(.text("")) }
        return spans
    }
}

struct PresenterNoteRichText: View {
    let text: String
    let fontSize: Double

    var body: some View {
        let size = min(42, max(15, fontSize))
        let lines = PresenterNoteMarkup.parse(text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines) { line in
                if line.isAlert {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: max(12, size * 0.72), weight: .semibold))
                            .foregroundStyle(PresenterStyle.alert)
                            .padding(.top, max(2, size * 0.14))
                        rendered(line, size: size)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(PresenterStyle.alert.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(PresenterStyle.alert)
                            .frame(width: 3)
                            .padding(.vertical, 4)
                    }
                } else {
                    rendered(line, size: size)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func rendered(_ line: PresenterNoteLine, size: Double) -> some View {
        var result = AttributedString()
        for span in line.spans {
            switch span {
            case .text(let s):
                var part = AttributedString(s)
                part.font = .system(size: size, weight: line.isAlert ? .medium : .regular)
                part.foregroundColor = line.isAlert ? Color(hex: "#FFD7D6") : .white
                result += part
            case .bold(let s):
                var part = AttributedString(s)
                part.font = .system(size: size, weight: .bold)
                part.foregroundColor = .white
                result += part
            case .tag(let s):
                let isCue = s.uppercased().hasPrefix("CUE")
                var part = AttributedString(" \(s) ")
                part.font = .system(size: max(12, size * 0.82), weight: .bold)
                part.foregroundColor = isCue ? Color(hex: "#131416") : Color(hex: "#FFF6DE")
                part.backgroundColor = isCue ? PresenterStyle.caution : PresenterStyle.blue.opacity(0.45)
                result += part
            }
        }
        return Text(result)
            .lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)
    }
}
