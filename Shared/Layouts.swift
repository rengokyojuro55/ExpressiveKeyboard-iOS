import CoreGraphics
import Foundation

struct Language: Identifiable, Hashable {
    let id, label, space, locale: String
    var rows: [[String]]
    let accents: [String: [String]]
    let shift: [String: String]
    let dict: String?
    let hasCase: Bool
    let composer: String
    let autoCorrect: Bool
    let rtl: Bool

    var name: String {
        let own = L10n.italian ? Locale(identifier: "it") : Locale(identifier: "en")
        let base = own.localizedString(forIdentifier: locale) ?? space
        return base.prefix(1).uppercased() + base.dropFirst()
    }
    /// Language of rules and translation: every English variant behaves as "en".
    var base: String { dict == "en" ? "en" : id }
    var isCJK: Bool { composer == "PINYIN" || composer == "KANA" }
    var arabicScript: Bool { rtl && id != "he" && id != "yi" }

    init?(_ o: JSONMap) {
        guard let id = o["id"] as? String, let rows = o["rows"] as? [[String]], !rows.isEmpty, rows.count <= 5 else { return nil }
        self.id = id
        label = o["label"] as? String ?? id.uppercased()
        space = o["space"] as? String ?? o["name"] as? String ?? id
        locale = o["locale"] as? String ?? id
        self.rows = rows.filter { !$0.isEmpty }.map { Array($0.prefix(14)) }
        accents = o["accents"] as? [String: [String]] ?? o["variants"] as? [String: [String]] ?? [:]
        shift = o["shift"] as? [String: String] ?? [:]
        dict = o["dict"] as? String ?? o["dictionary"] as? String
        hasCase = o["hasCase"] as? Bool ?? shift.isEmpty
        composer = o["composer"] as? String ?? "NONE"
        autoCorrect = o["autoCorrect"] as? Bool ?? true
        rtl = o["rtl"] as? Bool ?? false
    }
}

final class LanguageStore {
    static let shared = LanguageStore()
    let builtIn: [Language]
    var extra: [Language] = []
    var all: [Language] { builtIn + extra.filter { e in !builtIn.contains { $0.id == e.id } } }

    private init() {
        let data = (try? Data(contentsOf: AppGroup.asset("languages.json"))) ?? Data()
        let list = (try? JSONSerialization.jsonObject(with: data)) as? [JSONMap] ?? []
        builtIn = list.compactMap(Language.init)
    }
    func byId(_ id: String) -> Language? { extra.first { $0.id == id } ?? builtIn.first { $0.id == id } }

    func enabled(_ s: KBSettings) -> [Language] {
        let out = s.languages.compactMap { id -> Language? in
            guard var l = byId(id) else { return nil }
            if let rows = s.customRows[id], !rows.isEmpty { l.rows = rows }
            return l
        }
        return out.isEmpty ? [byId("en")].compactMap { $0 } : out
    }
}

enum KeyKind: Hashable { case character, shift, backspace, mode, page, globe, emoji, space, enter, spacer }

struct KeyModel: Hashable {
    var label: String
    var kind: KeyKind = .character
    var weight: CGFloat = 1
    var output: String?
    var upper: String?
    var variants: [String] = []

    func shown(_ up: Bool) -> String { up && kind == .character ? upper ?? label.uppercased() : label }
    func text(_ up: Bool) -> String {
        if up, output == nil, let u = upper { return u }
        let t = output ?? label
        return up && kind == .character ? t.uppercased() : t
    }
    /// Small symbol in the corner: a digit when there is one, else the first variant.
    func hint(_ up: Bool) -> String? {
        guard kind == .character, variants.count > 1 else { return nil }
        return variants.first { $0.count == 1 && $0.first!.isNumber } ?? variants.first { $0.lowercased() != label.lowercased() }
    }
}

struct KeyRow: Hashable { var keys: [KeyModel]; var height: CGFloat = 1 }

/// Rows for a language and page (KeyboardLayouts in KeyboardData.kt, buildRows in Languages.kt).
enum LayoutBuilder {
    static let catalog: [String: [String]] = {
        let data = (try? Data(contentsOf: AppGroup.asset("variants.json"))) ?? Data()
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: [String]] ?? [:]
    }()
    /// Variants added by plugins ("variants" field).
    static var pluginVariants: [String: [String]] = [:]

    private static let currencies = ["$", "€", "£", "¥", "₽", "₴", "₸", "₹", "₺", "₩", "₿", "¢"]

    static func variants(_ label: String) -> [String] {
        let l = label.lowercased()
        if let v = pluginVariants[l] ?? catalog[l] { return v }
        if currencies.contains(label) || "₪₼₾֏฿₫₱₮৳﷼".contains(label) {
            var o = Array(currencies.filter { $0 != label }.prefix(6))
            o.insert(label, at: o.count / 2)
            return o
        }
        return []
    }

    private static func c(_ s: [String]) -> [KeyModel] { s.map { KeyModel(label: $0, variants: variants($0)) } }
    private static func gap(_ w: CGFloat) -> KeyModel { KeyModel(label: "", kind: .spacer, weight: w) }
    private static let comma = [";", ":", ",", "'", "\""], period = ["?", "!", "…", ".", ",", ":", "-"]
    private static let rtlComma = ["؛", ":", "،", ",", "'", "\""], rtlPeriod = ["؟", "!", "…", ".", "،", ":", "-"]

    static func rows(_ lang: Language, page: Int, settings s: KBSettings) -> [KeyRow] {
        var out: [KeyRow]
        switch page {
        case 1: out = symbols1(lang)
        case 2: out = symbols2
        default:
            out = letters(lang)
            if s.numberRow { out.insert(KeyRow(keys: c(digits(lang)), height: 0.78), at: 0) }
        }
        if page > 0, lang.rtl { out = out.map { mirrored($0, lang) } }
        out.append(bottom(lang, page: page, s))
        return out
    }

    private static func digits(_ lang: Language) -> [String] { Array(lang.id == "fa" ? "۱۲۳۴۵۶۷۸۹۰" : "1234567890").map(String.init) }

    private static func letters(_ lang: Language) -> [KeyRow] {
        let widest = max(10, lang.rows.map(\.count).max() ?? 10), last = lang.rows.count - 1
        let nums = digits(lang)
        return lang.rows.enumerated().map { ri, row in
            let models = row.enumerated().map { ci, k -> KeyModel in
                let digit = ri == 0 && row.count >= 8 && ci < 10 ? nums[ci] : nil
                return KeyModel(label: k, upper: lang.shift[k], variants: letterVariants(lang, k, digit))
            }
            if ri == last {
                let noShift = lang.id.hasPrefix("ar") && lang.shift.isEmpty
                let qwerty = widest == 10 && row.count == 7 && !noShift
                let side: CGFloat = qwerty ? 1.35 : max(1.2, CGFloat(widest - row.count) / 2)
                var keys: [KeyModel] = []
                if lang.id == "fa" { keys.append(KeyModel(label: "نیم‌فاصله", weight: side, output: "\u{200C}")) }
                else if !noShift { keys.append(KeyModel(label: "shift", kind: .shift, weight: side)) }
                keys += models
                let back: CGFloat = noShift ? max(1.3, CGFloat(widest - row.count) + 0.3) : qwerty ? 1.55 : side + 0.1
                keys.append(KeyModel(label: "backspace", kind: .backspace, weight: back))
                return KeyRow(keys: keys)
            }
            let pad: CGFloat = widest == 10 && row.count == 9 ? 0.45 : CGFloat(widest - row.count) / 2
            return KeyRow(keys: pad > 0 ? [gap(pad)] + models + [gap(pad)] : models)
        }
    }

    /// The main variant (digit of the top row, or the first accent) sits in the middle: it is the default of a long press.
    private static func letterVariants(_ lang: Language, _ k: String, _ digit: String?) -> [String] {
        if let own = pluginVariants[k] { return own }
        let acc = lang.accents[k] ?? []
        let shifted = lang.hasCase ? nil : lang.shift[k]
        var others: [String]
        let main: String
        if let d = digit { main = d; others = [k] + (shifted.map { [$0] } ?? []) + acc }
        else if let a = acc.first { main = a; others = [k] + acc.dropFirst() }
        else if let u = shifted { main = u; others = [k] }
        else { return catalog[k] ?? [] }
        if digit != nil, acc.isEmpty, shifted == nil, let cat = catalog[k] { return cat }
        var seen = Set<String>()
        others = others.filter { $0 != main && seen.insert($0).inserted }
        others = Array(others.prefix(8))
        others.insert(main, at: min((others.count + 1) / 2, others.count))
        return others
    }

    static func currency(_ lang: Language) -> String {
        let p = lang.locale.lowercased().split(separator: "-").map(String.init)
        let l = p.first ?? "", region = p.count > 1 ? p[1] : ""
        let own = ["uk": "₴", "kk": "₸", "az": "₼", "ka": "₾", "hy": "֏", "tr": "₺", "he": "₪", "ko": "₩", "ja": "¥", "zh": "¥", "th": "฿", "vi": "₫",
                   "fil": "₱", "mn": "₮", "lo": "₭", "km": "៛", "fa": "﷼"]
        if let v = own[l] { return v }
        if ["ru", "tt", "ba", "cv", "sah", "os", "ce", "be", "udm", "mhr", "kv"].contains(l) || region == "ru" { return "₽" }
        if region == "gb" { return "£" }
        if region == "bd" { return "৳" }
        if region == "in" || ["hi", "mr", "ta", "te", "kn", "ml", "gu", "pa", "or", "as", "ne"].contains(l) { return "₹" }
        if ["br", "mx", "ar", "us", "419"].contains(region) { return "$" }
        let euro = ["de", "fr", "es", "it", "pt", "nl", "fi", "el", "et", "lv", "lt", "sk", "sl", "mt", "ga", "ca", "eu", "gl", "hr", "lb", "pl", "cs", "hu",
                    "ro", "bg", "sv", "da", "nb", "sc", "fur", "lij", "vec", "scn", "oc", "co", "ast"]
        return euro.contains(l) ? "€" : "$"
    }

    private static func symbols1(_ lang: Language) -> [KeyRow] {
        [KeyRow(keys: c(digits(lang))),
         KeyRow(keys: c(["@", "#", currency(lang), "_", "&", "-", "+", "(", ")", "/"])),
         KeyRow(keys: [KeyModel(label: "=\\<", kind: .page, weight: 1.45)] + c(["*", "\"", "'", ":", ";", "!", "?"]) + [KeyModel(label: "backspace", kind: .backspace, weight: 1.5)])]
    }
    private static let symbols2: [KeyRow] =
        [KeyRow(keys: c(["~", "`", "|", "•", "√", "π", "÷", "×", "¶", "∆"])),
         KeyRow(keys: c(["£", "€", "$", "¥", "^", "°", "=", "{", "}", "\\"])),
         KeyRow(keys: [KeyModel(label: "?123", kind: .page, weight: 1.45)] + c(["%", "©", "№", "[", "]", "<", ">"]) + [KeyModel(label: "backspace", kind: .backspace, weight: 1.5)])]

    /// Right-to-left text flips brackets on screen, so the key inserts the opposite one.
    private static func mirrored(_ row: KeyRow, _ lang: Language) -> KeyRow {
        let pair = ["(": ")", ")": "(", "[": "]", "]": "[", "{": "}", "}": "{", "<": ">", ">": "<"]
        let arabic = ["?": "؟", ";": "؛", ",": "،", "%": "٪"]
        return KeyRow(keys: row.keys.map { k in
            guard k.kind == .character else { return k }
            var n = k
            if let o = pair[k.label] { n.output = o; n.variants = [o, k.label] }
            else if lang.arabicScript, let a = arabic[k.label] { n.label = a; n.variants = [k.label, a] }
            return n
        }, height: row.height)
    }

    private static func bottom(_ lang: Language, page: Int, _ s: KBSettings) -> KeyRow {
        let letters = page == 0, rtl = lang.arabicScript
        func slot(_ t: String) -> KeyModel? {
            let v = String(t.trimmingCharacters(in: .whitespaces).prefix(4))
            guard !v.isEmpty else { return nil }
            if v == "," { return KeyModel(label: rtl ? "،" : ",", variants: rtl ? rtlComma : comma) }
            if v == "." { return KeyModel(label: ".", variants: rtl ? rtlPeriod : period) }
            return KeyModel(label: v, variants: variants(v))
        }
        let left = letters ? slot(s.spaceLeft) : slot(","), right = letters ? slot(s.spaceRight) : slot(".")
        let globe = s.showGlobe && s.languages.count > 1
        let small = [globe, s.showEmojiKey, left != nil, right != nil].filter { $0 }.count
        let tight = small >= 3
        let modeW: CGFloat = tight ? 1.3 : 1.5, enterW: CGFloat = tight ? 1.4 : 1.6, side: CGFloat = tight ? 0.9 : 1
        var keys = [KeyModel(label: letters ? (rtl ? "؟۱۲۳" : "?123") : (rtl ? "ابج" : "ABC"), kind: .mode, weight: modeW,
                             variants: letters ? (rtl ? ["!", "،", ".", "؟", ":"] : ["!", ",", ".", "?", ":"]) : [])]
        if globe { keys.append(KeyModel(label: "globe", kind: .globe, weight: side)) }
        if s.showEmojiKey { keys.append(KeyModel(label: "emoji", kind: .emoji, weight: side)) }
        if var l = left { l.weight = side; keys.append(l) }
        keys.append(KeyModel(label: lang.space, kind: .space, weight: max(4.4, 11 - modeW - enterW - side * CGFloat(small))))
        if var r = right { r.weight = side; keys.append(r) }
        keys.append(KeyModel(label: "enter", kind: .enter, weight: enterW))
        return KeyRow(keys: keys)
    }

    static func numberPad(phone: Bool) -> [KeyRow] {
        func k(_ s: String, _ v: [String] = []) -> KeyModel { KeyModel(label: s, variants: v) }
        let back = KeyModel(label: "backspace", kind: .backspace), enter = KeyModel(label: "enter", kind: .enter), space = KeyModel(label: "␣", kind: .space)
        return [KeyRow(keys: [k("1"), k("2"), k("3"), back]), KeyRow(keys: [k("4"), k("5"), k("6"), enter]),
                KeyRow(keys: [k("7"), k("8"), k("9"), phone ? k("*") : k(LayoutBuilder.decimal, [".", ","])]),
                KeyRow(keys: phone ? [k("+", ["-", "+", "±"]), k("0"), k("#"), space] : [k("-"), k("0"), k("+"), space])]
    }
    static let decimal = Locale.current.decimalSeparator ?? "."

    /// Landscape split: a gap in the middle of every row, two halves of the space bar.
    static func split(_ rows: [KeyRow], share: CGFloat = 0.3) -> [KeyRow] {
        rows.map { row in
            let total = row.keys.reduce(0) { $0 + $1.weight }, g = gap(total * share / (1 - share))
            var out: [KeyModel] = []
            if let sp = row.keys.firstIndex(where: { $0.kind == .space }) {
                for (i, k) in row.keys.enumerated() {
                    if i == sp { var h = k; h.weight /= 2; out += [h, g, h] } else { out.append(k) }
                }
            } else {
                var acc: CGFloat = 0, done = false
                for k in row.keys {
                    if !done, acc + k.weight / 2 > total / 2 + 0.0001 { out.append(g); done = true }
                    acc += k.weight
                    out.append(k)
                }
            }
            return KeyRow(keys: out, height: row.height)
        }
    }
}
