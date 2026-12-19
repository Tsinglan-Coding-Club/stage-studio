import Foundation

/// Decimal 只能保存约 38 位有效数字，且指数有限。JSONDecoder 仍负责语法和宿主字段校验。
/// 只有游戏数据遇到可能越界的数字时，才按 codingPath 从原文取得数字，绕开 Decimal 的舍入。
enum OpaqueGameJSON {
    private static let sourceKey = CodingUserInfoKey(rawValue: "studio.originalJSON")!
    private static let outputKey = CodingUserInfoKey(rawValue: "studio.numberTokens")!

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.userInfo[sourceKey] = Source(data)
        return try decoder.decode(type, from: data)
    }

    static func number(from decoder: Decoder, decimal: Decimal?) throws -> JSONValue {
        guard let source = decoder.userInfo[sourceKey] as? Source else {
            if let decimal { return .number(decimal) }
            throw StudioError.invalid(L("无法读取游戏配置中的数字。", "Can’t read a number in the game settings."))
        }
        if let decimal, !source.hasLongNumber { return .number(decimal) }
        let token = try source.token(at: decoder.codingPath)
        if let decimal, token.utf8.count < 38 || token == decimal.description { return .number(decimal) }
        return .verbatimNumber(token)
    }

    static func encode<T: Encodable>(_ value: T, formatting: JSONEncoder.OutputFormatting = [.sortedKeys]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = formatting
        let output = Output()
        encoder.userInfo[outputKey] = output
        let data = try encoder.encode(value)
        guard !output.tokens.isEmpty else { return data }
        // 标签每次编码重新生成，且只替换完整的、由本次编码器写入的字符串。
        let prefix = Data(("\"" + output.prefix).utf8)
        var result = Data(), start = data.startIndex
        while let match = data.range(of: prefix, in: start..<data.endIndex) {
            guard let end = data[match.upperBound...].firstIndex(of: 34),
                  let index = Int(String(decoding: data[match.upperBound..<end], as: UTF8.self)),
                  output.tokens.indices.contains(index) else { throw StudioError.invalid(L("游戏数字写入失败。", "Couldn’t write a number in the game settings.")) }
            result.append(data[start..<match.lowerBound])
            result.append(contentsOf: output.tokens[index].utf8)
            start = end + 1
        }
        result.append(data[start...])
        return result
    }

    static func placeholder(_ token: String, for encoder: Encoder) throws -> String {
        guard let output = encoder.userInfo[outputKey] as? Output,
              token.range(of: #"\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z"#,
                          options: .regularExpression) != nil else {
            throw StudioError.invalid(L("游戏配置含无法安全写入的数字。", "The game settings contain a number that can’t be saved safely."))
        }
        output.tokens.append(token)
        return output.prefix + String(output.tokens.count - 1)
    }

    private final class Output {
        lazy var prefix = UUID().uuidString + "-"
        var tokens: [String] = []
    }

    private final class Source {
        let data: Data
        var root: Any?
        // 从原文判断，不能检查已舍入的值（1.000…001 可能已经变成 1）。
        // 超过 38 位的数字，小数点两侧至少有一侧连续 20 位。
        lazy var hasLongNumber = String(decoding: data, as: UTF8.self)
            .range(of: #"[0-9]{20}"#, options: .regularExpression) != nil
        init(_ data: Data) { self.data = data }

        func token(at path: [CodingKey]) throws -> String {
            if root == nil {
                // 只给字符串外的数字加引号。保留 JSON 转义和容器结构，由系统解析键名和数组下标。
                let bytes = Array(data)
                var i = 0, quoted = Data(), inside = false
                while i < bytes.count {
                    let byte = bytes[i]
                    if !inside && (byte == 45 || (48...57).contains(byte)) {
                        let start = i
                        repeat { i += 1 } while i < bytes.count && ((48...57).contains(bytes[i]) || [43, 45, 46, 69, 101].contains(bytes[i]))
                        quoted.append(34); quoted.append(contentsOf: bytes[start..<i]); quoted.append(34)
                        continue
                    }
                    if byte == 34 { inside.toggle() }
                    if inside && byte == 92 && i + 1 < bytes.count { quoted.append(byte); i += 1 }
                    quoted.append(bytes[i]); i += 1
                }
                root = try JSONSerialization.jsonObject(with: quoted, options: .fragmentsAllowed)
            }
            var node = root
            for key in path {
                if let array = node as? NSArray, let i = key.intValue, i >= 0, i < array.count { node = array[i] }
                else { node = (node as? NSDictionary)?[key.stringValue] }
            }
            guard let token = node as? String else { throw StudioError.invalid(L("无法定位游戏原始数字。", "Can’t locate the original number in the game data.")) }
            return token
        }
    }
}
