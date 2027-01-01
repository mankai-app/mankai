//
//  PluginLocalization.swift
//  mankai
//
//  Created by Travis XU on 1/11/2026.
//

import Foundation

/// Optional metadata overrides by app language tag.
struct PluginLocalization: Codable {
    var name: String?
    var description: String?
    var authors: [String]?
    var repository: String?
    var icon: String?
    var homePage: String?
}

extension String {
    static let pluginLocalizationPrefix = "l10n:"

    /// Resolves a `l10n:<key>` string through the app's localization table, returns `self` unchanged otherwise.
    var pluginLocalized: String {
        guard hasPrefix(Self.pluginLocalizationPrefix) else { return self }
        let key = String(dropFirst(Self.pluginLocalizationPrefix.count))
        guard !key.isEmpty else { return self }
        return String(localized: String.LocalizationValue(key))
    }

    private static let chapterLabelPatterns: [(regex: NSRegularExpression, isVolume: Bool)] = {
        let number = #"([0-9０-９]+(?:[.．][0-9０-９]+)?|[〇零一二三四五六七八九十百千万萬亿億兆两兩]+)"#
        let patterns = [
            (#"^\s*(?:vol(?:ume)?[.．]?|卷|巻|ボリューム)\s*"# + number + #"(.*)$"#, true),
            (#"^\s*(?:ch(?:apter)?[.．]?|章节|章節|チャプター)\s*"# + number + #"(.*)$"#, false),
            (#"^\s*第?\s*"# + number + #"\s*[卷巻册冊](.*)$"#, true),
            (#"^\s*第?\s*"# + number + #"\s*[话話章回节節](.*)$"#, false),
            (#"^\s*#?\s*([0-9０-９]+(?:[.．][0-9０-９]+)?)((?:[\s:：\-–—].*)?)$"#, false)
        ]

        return patterns.compactMap { pattern, isVolume in
            guard
                let regex = try? NSRegularExpression(
                    pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
            else { return nil }
            return (regex, isVolume)
        }
    }()

    /// Parses a chapter or volume number from a chapter title, if present.
    var parsedChapterNumber: (number: Double, rawNumber: String, suffix: String, isVolume: Bool)? {
        let range = NSRange(startIndex..<endIndex, in: self)

        for (regex, isVolume) in Self.chapterLabelPatterns {
            guard let match = regex.firstMatch(in: self, range: range),
                let numberRange = Range(match.range(at: 1), in: self),
                let suffixRange = Range(match.range(at: 2), in: self)
            else { continue }

            let rawNumber = String(self[numberRange])
            guard let number = Self.parseChapterNumberToken(rawNumber) else { continue }
            let suffix = String(self[suffixRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            return (number, rawNumber, suffix, isVolume)
        }

        return nil
    }

    private static func parseChapterNumberToken(_ token: String) -> Double? {
        let normalized = String(
            token.map { character -> Character in
                switch character { case "０": return "0" case "１": return "1" case "２": return "2"
                    case "３": return "3"
                    case "４": return "4"
                    case "５": return "5"
                    case "６": return "6"
                    case "７": return "7"
                    case "８": return "8"
                    case "９": return "9"
                    case "．": return "."
                    default: return character
                }
            })

        if let value = Double(normalized), value.isFinite, value >= 0 { return value }
        return parseChineseNumeral(normalized)
    }

    private static func parseChineseNumeral(_ text: String) -> Double? {
        let digits: [Character: Double] = [
            "〇": 0, "零": 0, "一": 1, "二": 2, "两": 2, "兩": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7,
            "八": 8, "九": 9
        ]
        let smallUnits: [Character: Double] = ["十": 10, "百": 100, "千": 1_000]
        let largeUnits: [Character: Double] = [
            "万": 10_000, "萬": 10_000, "亿": 100_000_000, "億": 100_000_000
        ]

        guard !text.isEmpty else { return nil }

        let hasUnit = text.contains { smallUnits[$0] != nil || largeUnits[$0] != nil }
        if !hasUnit {
            var value: Double = 0
            for character in text {
                guard let digit = digits[character] else { return nil }
                value = value * 10 + digit
            }
            return value
        }

        var total: Double = 0
        var section: Double = 0
        var current: Double?

        for character in text {
            if let digit = digits[character] {
                current = digit
            } else if let unit = smallUnits[character] {
                section += (current ?? 1) * unit
                current = nil
            } else if let unit = largeUnits[character] {
                section += current ?? 0
                total += (section == 0 ? 1 : section) * unit
                section = 0
                current = nil
            } else {
                return nil
            }
        }

        return total + section + (current ?? 0)
    }

    /// Localizes numbered labels while preserving any trailing chapter or group title.
    var localizedChapterLabel: String {
        guard let parsed = parsedChapterNumber else { return self }

        let format =
            parsed.isVolume
            ? String(localized: "volumeLabelFormat") : String(localized: "chapterLabelFormat")
        let label = String(format: format, parsed.rawNumber)
        return parsed.suffix.isEmpty ? label : "\(label) \(parsed.suffix)"
    }
}
