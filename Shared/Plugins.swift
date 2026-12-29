import Combine
import Foundation

struct PluginAction: Hashable {
    let title, icon, type, text, transform, scope, key, prefix, suffix, pattern, replacement, url, method, body, jsonPath: String
    let headers: [String: String]

    init?(_ o: JSONMap) {
        func s(_ k: String, _ d: String = "") -> String { o[k] as? String ?? d }
        guard o["title"] is String else { return nil }
        title = s("title"); type = s("type", "insert").lowercased(); icon = s("icon"); text = s("text")
        transform = s("transform").lowercased(); scope = s("scope", "word"); key = s("key").lowercased()
        prefix = s("prefix"); suffix = s("suffix"); pattern = s("pattern"); replacement = s("replacement")
        url = s("url"); method = s("method", "GET").uppercased(); body = s("body"); jsonPath = s("jsonPath")
        headers = o["headers"] as? [String: String] ?? [:]
    }
}

struct SymbolGroup: Hashable { let title, icon: String; let items: [String] }

struct Plugin: Identifiable {
    let id, name, info, icon, version: String
    let builtIn: Bool
    let enabledByDefault: Bool
    let actions: [PluginAction]
    let symbols: [SymbolGroup]
    let shortcuts: [String: String]
    let variants: [String: [String]]
    let languages: [Language]
    let skin: JSONMap?
    let script: String?
    let config: [JSONMap]
    let permissions: Set<String>
    let files: [String: Data]
    let source: Data

    var isTheme: Bool { skin != nil }
    var title: String { L10n.plugin(name) }

    init(_ data: Data, builtIn: Bool) throws {
        guard var text = String(data: data, encoding: .utf8) else { throw PluginError.bad(T("Il file non è testo UTF-8", "The file is not UTF-8 text")) }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var js: String?
        var json = text
        // a .js mod keeps its description in a leading /* @plugin {...} */ comment
        if let start = text.range(of: "/* @plugin"), let end = text.range(of: "*/", range: start.upperBound..<text.endIndex) {
            json = String(text[start.upperBound..<end.lowerBound])
            js = text
        }
        guard let o = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? JSONMap, let id = o["id"] as? String, !id.isEmpty else {
            throw PluginError.bad(T("Il plugin non contiene un JSON valido con \"id\"", "The plugin has no valid JSON with an \"id\""))
        }
        self.id = id
        self.builtIn = builtIn
        source = data
        name = o["name"] as? String ?? id
        info = o["description"] as? String ?? ""
        icon = o["icon"] as? String ?? "🧩"
        version = o["version"] as? String ?? ""
        enabledByDefault = o["enabledByDefault"] as? Bool ?? true
        actions = (o["actions"] as? [JSONMap] ?? []).compactMap(PluginAction.init)
        symbols = (o["symbols"] as? [JSONMap] ?? []).map { SymbolGroup(title: $0["title"] as? String ?? "", icon: $0["icon"] as? String ?? "", items: $0["items"] as? [String] ?? []) }
        shortcuts = o["shortcuts"] as? [String: String] ?? [:]
        variants = o["variants"] as? [String: [String]] ?? [:]
        languages = (o["languages"] as? [JSONMap] ?? []).compactMap(Language.init)
        skin = o["skin"] as? JSONMap
        script = js ?? o["script"] as? String
        config = o["config"] as? [JSONMap] ?? []
        permissions = Set(o["permissions"] as? [String] ?? [])
        files = (o["files"] as? [String: String] ?? [:]).compactMapValues { Data(base64Encoded: $0) }
    }
}

enum PluginError: LocalizedError {
    case bad(String)
    var errorDescription: String? { if case .bad(let s) = self { return s }; return nil }
}

final class PluginStore: ObservableObject {
    static let shared = PluginStore()
    @Published private(set) var all: [Plugin] = []
    private let folder = AppGroup.file("plugins")
    private static let order = ["builtin.text-tools", "builtin.navigation", "builtin.symbols", "builtin.datetime", "builtin.calculator", "builtin.notes"]

    private var onDisk = ""
    private init() { reload() }

    /// Reads the folder again only when a file in it changed.
    func reloadIfNeeded() { if signature() != onDisk { reload() } }
    private func signature() -> String {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []).map { u -> String in
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(u.lastPathComponent)|\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(v?.fileSize ?? 0)"
        }.sorted().joined(separator: "\n")
    }

    func reload() {
        onDisk = signature()
        func read(_ dir: URL, _ builtIn: Bool) -> [Plugin] {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            return files.filter { ["json", "js"].contains($0.pathExtension) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                .compactMap { url in (try? Data(contentsOf: url)).flatMap { try? Plugin($0, builtIn: builtIn) } }
        }
        let own = read(folder, false)
        let base = read(AppGroup.asset("plugins"), true).filter { b in !own.contains { $0.id == b.id } }
        let rank = { (p: Plugin) in PluginStore.order.firstIndex(of: p.id) ?? 99 }
        all = base.sorted { rank($0) < rank($1) } + own
        LanguageStore.shared.extra = all.flatMap(\.languages)
    }

    func byId(_ id: String) -> Plugin? { all.first { $0.id == id } }
    var themes: [Plugin] { all.filter(\.isTheme) }

    func isOn(_ p: Plugin, _ s: KBSettings) -> Bool { p.isTheme ? s.skin == p.id : s.pluginsOn[p.id] ?? p.enabledByDefault }
    func active(_ s: KBSettings) -> [Plugin] { all.filter { !$0.isTheme && isOn($0, s) } }

    @discardableResult
    func install(_ data: Data) throws -> Plugin {
        guard data.count < 12_000_000 else { throw PluginError.bad(T("Il file è troppo grande", "The file is too large")) }
        let p = try Plugin(data, builtIn: false)
        if p.id.hasPrefix("builtin.") { throw PluginError.bad(T("L'id \"builtin.…\" è riservato", "Ids starting with \"builtin.\" are reserved")) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file(p), options: .atomic)
        reload()
        Relay.pushFiles()
        AppGroup.postChange()
        return p
    }

    func remove(_ p: Plugin) {
        for ext in ["js", "json"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(safe(p.id) + "." + ext)) }
        reload()
        Relay.pushFiles()
        AppGroup.postChange()
    }

    private func safe(_ id: String) -> String { String(id.map { (c: Character) -> Character in c.isLetter || c.isNumber || "-_.".contains(c) ? c : "_" }) }
    private func file(_ p: Plugin) -> URL {
        let js = String(data: p.source.prefix(200), encoding: .utf8)?.contains("/* @plugin") == true
        return folder.appendingPathComponent(safe(p.id) + (js ? ".js" : ".json"))
    }
}

/// {date}, {date:yyyy-MM-dd}, {time}, {datetime}, {text}, {selection}, {clipboard}, {random:a|b}, {uuid}, {newline}.
enum Templates {
    static func expand(_ t: String, text: String = "", clipboard: String = "", url: Bool = false) -> String {
        guard let re = try? NSRegularExpression(pattern: "\\{([a-z_]+)(?::([^}]*))?\\}") else { return t }
        let ns = t as NSString
        var out = "", at = 0
        for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            let name = ns.substring(with: m.range(at: 1))
            let arg = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
            var v: String?
            switch name {
            case "date": v = date(arg.isEmpty ? "dd/MM/yyyy" : arg)
            case "time": v = date(arg.isEmpty ? "HH:mm" : arg)
            case "datetime": v = date(arg.isEmpty ? "dd/MM/yyyy HH:mm" : arg)
            case "text", "selection": v = text
            case "clipboard": v = clipboard
            case "random": v = arg.split(separator: "|").randomElement().map(String.init) ?? ""
            case "uuid": v = UUID().uuidString
            case "newline": v = "\n"
            default: v = nil
            }
            if let v = v { out += url ? v.urlEncoded : v } else { out += ns.substring(with: m.range) }
            at = m.range.location + m.range.length
        }
        return out + ns.substring(from: at)
    }
    private static func date(_ f: String) -> String {
        let d = DateFormatter()
        d.dateFormat = f
        return d.string(from: Date())
    }
}

extension String {
    var urlEncoded: String {
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: "-._~")
        return addingPercentEncoding(withAllowedCharacters: ok) ?? self
    }
}

enum Transforms {
    private static let en = Array("qwertyuiop[]asdfghjkl;'zxcvbnm,.`QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>~")
    private static let ru = Array("йцукенгшщзхъфывапролджэячсмитьбюёЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮЁ")
    private static let latin: [Character: String] = ["а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "zh", "з": "z", "и": "i", "й": "y",
        "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh",
        "щ": "shch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya"]
    private static let sup: [Character: Character] = ["0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "+": "⁺",
        "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ"]

    static func apply(_ a: PluginAction, _ s: String) -> String {
        switch a.transform {
        case "upper": return s.uppercased()
        case "lower": return s.lowercased()
        case "title": return s.components(separatedBy: " ").map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ")
        case "sentence": return s.prefix(1).uppercased() + s.dropFirst().lowercased()
        case "reverse": return String(s.reversed())
        case "mock":
            var up = false
            return s.map { c -> String in
                guard c.isLetter else { return String(c) }
                up.toggle()
                return up ? c.lowercased() : c.uppercased()
            }.joined()
        case "wrap": return a.prefix + s + a.suffix
        case "regex": return s.replacingOccurrences(of: a.pattern, with: a.replacement, options: .regularExpression)
        case "trim": return s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        case "sort_lines": return s.components(separatedBy: "\n").sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: "\n")
        case "unique_lines":
            var seen = Set<String>()
            return s.components(separatedBy: "\n").filter { seen.insert($0).inserted }.joined(separator: "\n")
        case "base64_encode": return Data(s.utf8).base64EncodedString()
        case "base64_decode": return Data(base64Encoded: s.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { String(data: $0, encoding: .utf8) } ?? s
        case "url_encode": return s.urlEncoded
        case "url_decode": return s.removingPercentEncoding ?? s
        case "translit":
            return s.map { c -> String in
                guard let l = c.lowercased().first, let t = latin[l] else { return String(c) }
                return c.isUppercase ? t.prefix(1).uppercased() + t.dropFirst() : t
            }.joined()
        case "layout_swap":
            let toRu = s.filter { en.contains($0) }.count >= s.filter { ru.contains($0) }.count
            let from = toRu ? en : ru, to = toRu ? ru : en
            return String(s.map { (c: Character) -> Character in from.firstIndex(of: c).flatMap { $0 < to.count ? to[$0] : nil } ?? c })
        case "strike": return s.map { $0.isWhitespace ? String($0) : "\($0)\u{336}" }.joined()
        case "spaced": return s.map(String.init).joined(separator: " ")
        case "calc":
            let e = s.trimmingCharacters(in: CharacterSet(charactersIn: " =\n"))
            return Calculator.eval(e).map { "\(e) = \(Calculator.format($0))" } ?? s
        case "camel":
            return words(s).enumerated().map { $0.offset == 0 ? $0.element.lowercased() : $0.element.prefix(1).uppercased() + $0.element.dropFirst().lowercased() }.joined()
        case "snake": return words(s).map { $0.lowercased() }.joined(separator: "_")
        case "kebab": return words(s).map { $0.lowercased() }.joined(separator: "-")
        case "bold": return math(s, 0x1D5D4, 0x1D5EE, 0x1D7EC)
        case "italic": return math(s, 0x1D608, 0x1D622, nil)
        case "superscript": return String(s.map { (c: Character) -> Character in sup[c] ?? c })
        default: return s
        }
    }

    private static func words(_ s: String) -> [String] {
        s.replacingOccurrences(of: "(\\p{Ll})(\\p{Lu})", with: "$1 $2", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    private static func math(_ s: String, _ up: UInt32, _ low: UInt32, _ dig: UInt32?) -> String {
        var o = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            var v = u.value
            if (65...90).contains(v) { v = up + v - 65 } else if (97...122).contains(v) { v = low + v - 97 } else if (48...57).contains(v), let d = dig { v = d + v - 48 }
            o.append(Unicode.Scalar(v) ?? u)
        }
        return String(o)
    }
}

/// + − × ÷ ^ %, brackets, decimal comma.
enum Calculator {
    static func eval(_ src: String) -> Double? {
        let map: [Character: Character] = [",": ".", "×": "*", "÷": "/", "−": "-"]
        let s = src.filter { !$0.isWhitespace }.map { map[$0] ?? $0 }
        guard s.contains(where: \.isNumber) else { return nil }
        var i = 0, bad = false
        func peek() -> Character { i < s.count ? s[i] : "\0" }
        func num() -> Double {
            let st = i
            while i < s.count, s[i].isASCII, s[i].isNumber || s[i] == "." { i += 1 }
            guard i > st, let v = Double(String(s[st..<i])) else { bad = true; return 0 }
            return v
        }
        func unary() -> Double {
            guard !bad else { return 0 }
            switch peek() {
            case "-": i += 1; return -unary()
            case "+": i += 1; return unary()
            case "(":
                i += 1
                let v = expr()
                if peek() == ")" { i += 1 } else { bad = true }
                return v
            default: return num()
            }
        }
        func power() -> Double {
            var v = unary()
            while peek() == "%" { i += 1; v /= 100 }
            if peek() == "^" { i += 1; v = pow(v, power()) }
            return v
        }
        func term() -> Double {
            var v = power()
            while !bad, peek() == "*" || peek() == "/" { let o = s[i]; i += 1; let r = power(); v = o == "*" ? v * r : v / r }
            return v
        }
        func expr() -> Double {
            var v = term()
            while !bad, peek() == "+" || peek() == "-" { let o = s[i]; i += 1; let r = term(); v = o == "+" ? v + r : v - r }
            return v
        }
        let v = expr()
        return !bad && i == s.count && v.isFinite ? v : nil
    }

    static func format(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        let f = NumberFormatter()
        f.locale = Locale.current
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.maximumFractionDigits = 10
        f.usesSignificantDigits = true
        f.maximumSignificantDigits = 12
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    /// "12*3=" at the end of the text -> "36".
    static func afterEquals(_ before: String) -> String? {
        let tail = String(before.suffix(120))
        guard tail.hasSuffix("="), let r = tail.range(of: "[0-9.,+−×÷*/^%() \\-]+=$", options: .regularExpression) else { return nil }
        let e = tail[r].dropLast().trimmingCharacters(in: .whitespaces)
        guard e.dropFirst().contains(where: { "+-−×÷*/^%".contains($0) }) else { return nil }
        return eval(e).map(format)
    }
}
