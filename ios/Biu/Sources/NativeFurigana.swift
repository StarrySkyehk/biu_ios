import Foundation

enum NativeFurigana {
    static func convert(_ text: String) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return text
        }

        let cfText = text as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(cfText))
        let locale = CFLocaleCreate(kCFAllocatorDefault, Locale(identifier: "ja") as CFLocaleIdentifier)
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfText,
            range,
            kCFStringTokenizerUnitWord,
            locale
        ) else {
            return escapeHTML(text)
        }

        var output = ""
        var cursor = text.startIndex

        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard tokenRange.location != kCFNotFound,
                  tokenRange.length > 0,
                  let swiftRange = Range(NSRange(location: tokenRange.location, length: tokenRange.length), in: text) else {
                continue
            }

            if cursor < swiftRange.lowerBound {
                output += escapeHTML(String(text[cursor..<swiftRange.lowerBound]))
            }

            let token = String(text[swiftRange])
            if containsKanji(token),
               let rawAttr = CFStringTokenizerCopyCurrentTokenAttribute(
                   tokenizer,
                   kCFStringTokenizerAttributeLatinTranscription
               ) as? String,
               let hiragana = latinToHiragana(rawAttr),
               !hiragana.isEmpty {
                output += "<ruby>\(escapeHTML(token))<rp>(</rp><rt>\(escapeHTML(hiragana))</rt><rp>)</rp></ruby>"
            } else {
                output += escapeHTML(token)
            }

            cursor = swiftRange.upperBound
        }

        if cursor < text.endIndex {
            output += escapeHTML(String(text[cursor..<text.endIndex]))
        }

        return output
    }

    private static func latinToHiragana(_ latin: String) -> String? {
        let mutable = NSMutableString(string: latin)
        guard CFStringTransform(mutable, nil, kCFStringTransformLatinHiragana, false) else {
            return nil
        }
        return (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsKanji(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v >= 0x4E00 && v <= 0x9FFF) ||
                (v >= 0x3400 && v <= 0x4DBF) ||
                (v >= 0xF900 && v <= 0xFAFF) ||
                v == 0x3005 {
                return true
            }
        }
        return false
    }

    private static func escapeHTML(_ text: String) -> String {
        var escaped = text.replacingOccurrences(of: "&", with: "&amp;")
        escaped = escaped.replacingOccurrences(of: "<", with: "&lt;")
        escaped = escaped.replacingOccurrences(of: ">", with: "&gt;")
        escaped = escaped.replacingOccurrences(of: "\"", with: "&quot;")
        escaped = escaped.replacingOccurrences(of: "'", with: "&#39;")
        return escaped
    }
}
