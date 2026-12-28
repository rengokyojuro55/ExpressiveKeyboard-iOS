import SwiftUI
import UIKit

struct EmojiItem: Identifiable, Hashable {
    let emoji: String
    let index: Int          // position in the sprite sheets
    let variants: [String]  // skin tones
    let haystack: String
    var id: String { emoji }
}
struct EmojiGroup: Identifiable { let id: String; let icon: String; let items: [EmojiItem] }

/// Assets/emoji/emoji.txt: emoji, tones, English name, Russian name, keywords (EmojiCatalog in Emoji.kt).
final class EmojiCatalog {
    static let shared = EmojiCatalog()
    /// True once the list is in memory; typing never waits for it.
    private(set) static var ready = false
    static func warm() {
        guard !ready else { return }
        DispatchQueue.global(qos: .utility).async { _ = shared; DispatchQueue.main.async { ready = true } }
    }
    private(set) var groups: [EmojiGroup] = []
    private var indices: [String: Int] = [:]
    private var words: [String: String] = [:]
    private static let icons = ["smileys": "😀", "people": "👋", "animals": "🐻", "nature": "🐻", "food": "🍎", "travel": "🚗", "activities": "⚽️", "objects": "💡", "symbols": "❤️", "flags": "🏁"]

    private init() {
        guard let text = try? String(contentsOf: AppGroup.asset("emoji/emoji.txt"), encoding: .utf8) else { return }
        var id = "", items: [EmojiItem] = [], n = 0
        func close() { if !id.isEmpty { groups.append(EmojiGroup(id: id, icon: Self.icons.first { id.hasPrefix($0.key) }?.value ?? items.first?.emoji ?? "😀", items: items)) } }
        for line in text.split(separator: "\n") {
            if line.first == "#", !line.contains("\t"), line.dropFirst().first?.isLetter == true { close(); id = String(line.dropFirst()); items = []; continue }
            let p = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard p.count >= 5 else { continue }
            let e = String(p[0]), tones = p[1].split(separator: " ").map(String.init)
            let sprites = p.count > 5 ? Int(p[5]) ?? tones.count : tones.count
            let keys = "\(p[2]) \(p[3]) \(p[4])".lowercased().replacingOccurrences(of: " | ", with: " ")
            if Self.drawable(e) { items.append(EmojiItem(emoji: e, index: sprites >= 0 ? n : -1, variants: tones, haystack: " " + keys)) }
            if sprites >= 0 { indices[e] = n; n += 1 }
            for (i, v) in tones.enumerated() where i < sprites { indices[v] = n; n += 1 }
            for w in p[2].split(separator: " ") where w.count > 2 && words[w.lowercased()] == nil { words[w.lowercased()] = e }
        }
        close()
        mark("emoji \(groups.reduce(0) { $0 + $1.items.count }) of \(n) sprites")
        for (k, v) in Self.italian { for w in v.split(separator: " ") { words[String(w)] = k } }
    }

    /// Emoji newer than this iOS would show as a question mark, here and in the message.
    private static let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
    private static func drawable(_ e: String) -> Bool {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: e, attributes: [.init(kCTFontAttributeName as String): font]))
        let runs = CTLineGetGlyphRuns(line) as! [CTRun]
        guard runs.count == 1 else { return false }
        var g = CGGlyph(0)
        CTRunGetGlyphs(runs[0], CFRange(location: 0, length: 1), &g)
        let used = (CTRunGetAttributes(runs[0]) as NSDictionary)[kCTFontAttributeName as String]
        return g != 0 && used.map { CTFontCopyPostScriptName($0 as! CTFont) as String == "AppleColorEmoji" } == true
    }

    func index(_ e: String) -> Int { indices[e] ?? indices[e.replacingOccurrences(of: "\u{FE0F}", with: "")] ?? -1 }

    /// Emoji offered next to a word.
    func suggestion(_ word: String) -> String? { word.count > 2 ? words[word.lowercased()] : nil }

    func search(_ q: String) -> [EmojiItem] {
        let parts = q.lowercased().split(separator: " ").map(String.init)
        guard !parts.isEmpty else { return [] }
        let extra = Set(Self.italian.filter { e in e.value.split(separator: " ").contains { $0.hasPrefix(parts[0]) } }.map(\.key))
        var first: [EmojiItem] = [], second: [EmojiItem] = []
        for g in groups { for i in g.items {
            if extra.contains(i.emoji) { first.append(i) }
            else if parts.allSatisfy({ i.haystack.contains(" " + $0) }) { second.append(i) }
        } }
        return Array((first + second).prefix(120))
    }

    /// The source list has English and Russian keywords; these are the Italian ones for everyday emoji.
    private static let italian: [String: String] = [
        "😀": "felice sorriso contento", "😂": "ridere risata lacrime morire", "🤣": "ridere rotolare", "😊": "sorriso dolce timido", "😍": "innamorato adoro", "😘": "bacio baci", "🥰": "amore coccole",
        "😉": "occhiolino", "😎": "figo occhiali", "🤔": "pensare boh pensieroso", "😢": "triste piangere", "😭": "piango disperato", "😡": "arrabbiato rabbia", "😱": "paura urlo shock", "😴": "sonno dormire notte",
        "🙄": "uffa occhi", "😅": "sudore imbarazzo", "🤗": "abbraccio", "🤩": "wow stelle", "🥳": "festa auguri compleanno", "🤒": "malato febbre", "😋": "buono gnam", "🤦": "facepalm", "🤷": "boh spallucce",
        "👍": "ok bene perfetto pollice", "👎": "male no", "👏": "applauso bravo bravi", "🙏": "grazie prego preghiera", "💪": "forza muscoli", "👋": "ciao saluto", "🤝": "accordo mano", "✌️": "pace vittoria", "🤞": "speriamo dita",
        "❤️": "cuore amore", "💔": "cuore spezzato", "🔥": "fuoco caldo", "✨": "brillare magia", "⭐": "stella", "💯": "cento", "🎉": "festa auguri", "🎂": "torta compleanno", "🎁": "regalo", "🎄": "natale albero",
        "🌹": "rosa fiore", "🌞": "sole buongiorno", "🌙": "luna notte buonanotte", "🌧️": "pioggia", "❄️": "neve freddo", "🐶": "cane", "🐱": "gatto", "🐻": "orso", "🦁": "leone", "🐴": "cavallo", "🐟": "pesce",
        "🍕": "pizza", "🍝": "pasta spaghetti", "🍔": "hamburger panino", "🍦": "gelato", "🍎": "mela", "🍌": "banana", "🍓": "fragola", "🥐": "cornetto", "🍞": "pane", "🧀": "formaggio", "🍷": "vino", "🍺": "birra",
        "🥂": "brindisi cincin", "☕": "caffè caffe", "💧": "acqua goccia", "🚗": "macchina auto", "🚌": "autobus", "🚆": "treno", "✈️": "aereo viaggio", "🚲": "bici bicicletta", "🏠": "casa", "🏖️": "spiaggia mare", "🏔️": "montagna",
        "⚽": "calcio pallone", "🏀": "basket", "🎮": "videogiochi giocare", "🎵": "musica nota canzone", "📷": "foto", "📱": "telefono cellulare", "💻": "computer lavoro", "📚": "libri studiare", "💰": "soldi", "💸": "soldi spesa",
        "⏰": "sveglia orario", "📅": "calendario data", "💡": "idea luce", "🔑": "chiave chiavi", "✅": "fatto spunta", "❌": "errore sbagliato", "⚠️": "attenzione", "❓": "domanda", "🚀": "razzo", "👑": "re regina corona", "💩": "cacca", "👻": "fantasma", "🤖": "robot", "🇮🇹": "italia"]
}

/// Sprite sheets of the built-in styles (16 x 16 cells of 64 px).
enum EmojiSprites {
    static let styles = [("SYSTEM", "Apple"), ("twemoji", "Twemoji"), ("noto", "Noto"), ("blob", "Blob"), ("openmoji", "OpenMoji")]
    private static let sheets: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 3; return c }()
    private static var have: [String: [UInt8]] = [:]

    static func clear() { sheets.removeAllObjects() }
    static func image(_ e: String, _ style: String) -> UIImage? {
        guard style != "SYSTEM" else { return nil }
        let i = EmojiCatalog.shared.index(e)
        if have[style] == nil { have[style] = Array((try? Data(contentsOf: AppGroup.asset("emoji/\(style)/index.txt"))) ?? Data()) }
        guard i >= 0, let h = have[style], i < h.count, h[i] == 49 else { return nil }
        let key = "\(style)/\(i / 256)" as NSString
        var sheet = sheets.object(forKey: key)
        if sheet == nil, let file = UIImage(contentsOfFile: AppGroup.asset("emoji/\(key).webp").path) {
            let img = file.preparingForDisplay() ?? file   // decoded once, not once per emoji
            sheets.setObject(img, forKey: key); sheet = img }
        let c = i % 256
        return sheet?.cgImage?.cropping(to: CGRect(x: (c % 16) * 64, y: (c / 16) * 64, width: 64, height: 64)).map { UIImage(cgImage: $0) }
    }
}

struct EmojiGlyph: View {
    let emoji: String
    let size: CGFloat
    let style: String
    var body: some View {
        if let img = EmojiSprites.image(emoji, style) { Image(uiImage: img).resizable().interpolation(.medium).frame(width: size, height: size) }
        else { Text(emoji).font(.system(size: size * 0.84)).frame(width: size * 1.1, height: size * 1.1) }
    }
}
