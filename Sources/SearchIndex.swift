import Foundation

enum LauncherSearch {
    // ICU transliteration is phonetic but context-free for some polyphonic app words.
    // Preserve the dictionary reading beside ICU's spelling rather than replacing it.
    private static let compoundReadings: [(String, String)] = [
        ("地图", " di tu "), ("高德地图", " gao de di tu "), ("音乐", " yin yue "),
        ("重启", " chong qi "), ("银行", " yin hang "), ("长截图", " chang jie tu "),
        ("便捷", " bian jie "), ("行程", " xing cheng "), ("长视频", " chang shi pin "),
        ("传记", " zhuan ji "), ("重庆", " chong qing "), ("厦门", " xia men ")
    ]
    private static func normalizedReadings(_ pinyin: String) -> String {
        let words = pinyin.split { !$0.isLetter && !$0.isNumber }
        return words.joined() + " " + String(words.compactMap(\.first))
    }
    // Bump schema with the reading exceptions or normalization rules.
    private static let readings=LPDerivedStrings(file:LPDerivedStrings.location("SearchReadings-v1.plist"),stamp:"read1|"+LPDerivedStrings.systemContext)
    static func persistReadings() { readings.flush() }
    static func code(_ name: String)->String {
        readings.resolve(name){uncachedCode(name)} ?? uncachedCode(name)
    }
    private static func uncachedCode(_ name: String) -> String {
        var corrected = name
        for (term, reading) in compoundReadings { corrected = corrected.replacingOccurrences(of: term, with: reading) }
        func transliterate(_ title: String) -> String {
            title.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? ""
        }
        let plain = normalizedReadings(transliterate(name))
        if corrected == name { return plain }
        return plain + " " + normalizedReadings(transliterate(corrected))
    }
    static func matches(name: String, id: String, code: String, query: String, englishAlias: String? = nil) -> Bool {
        name.localizedCaseInsensitiveContains(query) || id.localizedCaseInsensitiveContains(query) ||
            englishAlias?.localizedCaseInsensitiveContains(query) == true || code.localizedCaseInsensitiveContains(query)
    }
}
