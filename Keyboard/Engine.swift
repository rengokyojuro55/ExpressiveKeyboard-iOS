import CoreGraphics
import Foundation

/// Swift face of Core/EKCore.h. Slow work runs on its own queue; results of stale requests are dropped by the caller.
final class Engine {
    /// iOS makes a new controller for every app but often keeps the process: one engine avoids loading the dictionary again.
    static let shared = Engine()
    private let core = ek_new()
    let queue = DispatchQueue(label: "engine", qos: .userInitiated)
    private(set) var language: Language?
    private(set) var hasDictionary = false
    private(set) var loading = 0
    private(set) var glide = false
    private var swipeModel = ""
    private let bufferSize = 8192

    deinit { ek_free(core) }

    private func read(_ body: (UnsafeMutablePointer<CChar>, Int32) -> Void) -> String {
        var b = [CChar](repeating: 0, count: bufferSize)
        b.withUnsafeMutableBufferPointer { body($0.baseAddress!, Int32(bufferSize)) }
        return String(cString: b)
    }

    func load(_ l: Language, glide: Bool, done: @escaping () -> Void) {
        language = l
        hasDictionary = false
        loading += 1
        self.glide = glide
        queue.async { [self] in
            func path(_ suffix: String) -> String {
                guard let d = l.dict else { return "" }
                let p = "dict/\(d)\(suffix).txt"
                return AppGroup.assetExists(p) ? AppGroup.asset(p).path : ""
            }
            let n = ek_load_dict(core, path(""), path("_bi"), path("_tri"), path("_typos"))
            var labels: [UInt32] = [], xs: [Float] = [], ys: [Float] = []
            let widest = l.rows.map(\.count).max() ?? 10
            for (r, row) in l.rows.enumerated() {
                let shift = Float(widest - row.count) / 2
                for (c, k) in row.enumerated() where k.unicodeScalars.count == 1 {
                    labels.append(k.unicodeScalars.first!.value); xs.append(Float(c) + shift); ys.append(Float(r))
                }
            }
            ek_set_layout(core, labels, xs, ys, Int32(labels.count))
            sendUser(l.base)
            if l.isCJK {
                let file = l.composer == "KANA" ? "ja/ja_kanji.txt" : l.id == "zh-tw" ? "zh/zh_tw.txt" : "zh/zh_cn.txt"
                _ = ek_load_cjk(core, l.composer, AppGroup.asset(file).path)
            }
            if glide, n > 0 {
                // the Latin network was trained on QWERTY; the bilingual one serves every other script
                let latin = labels.filter { (97...122).contains($0) }.count >= 20
                let model = latin ? "ml/swipe-latin.bin" : "ml/swipe-model.bin"
                if model != swipeModel, ek_load_swipe(core, AppGroup.asset(model).path) == 1 { swipeModel = model }
            }
            DispatchQueue.main.async { [self] in
                loading -= 1
                if language == l { hasDictionary = n > 500 }
                done()
            }
        }
    }

    func correct(_ word: String, _ prev: String, _ prev2: String, normal: Bool, touches: [Float]?) -> String? {
        queue.sync {
            let out = read { b, n in
                if let t = touches, !t.isEmpty { _ = ek_correct(core, word, prev, prev2, normal ? 1 : 0, t, Int32(t.count / 2), b, n) }
                else { _ = ek_correct(core, word, prev, prev2, normal ? 1 : 0, nil, 0, b, n) }
            }
            return out.isEmpty ? nil : out
        }
    }

    func suggest(_ word: String, _ prev: String, _ prev2: String, limit: Int = 6) -> [String] {
        read { b, n in _ = ek_suggest(core, word, prev, prev2, nil, 0, Int32(limit), b, n) }.split(separator: "\n").map(String.init)
    }

    func known(_ word: String) -> Bool { queue.sync { ek_known(core, word) == 1 } }

    func swipe(_ pts: [CGPoint], _ times: [Double], _ letters: [(Character, CGPoint)], _ width: CGFloat, _ prev: String, _ prev2: String) -> [String] {
        let labels = letters.map { $0.0.unicodeScalars.first!.value }
        let cx = letters.map { Float($0.1.x) }, cy = letters.map { Float($0.1.y) }
        let x = pts.map { Float($0.x) }, y = pts.map { Float($0.y) }
        return read { b, n in
            _ = ek_swipe(core, labels, cx, cy, Int32(labels.count), Float(width), x, y, times, Int32(min(pts.count, times.count)), prev, prev2, 4, b, n)
        }.split(separator: "\n").map(String.init)
    }

    func compose(_ kind: String, _ raw: String) -> String { read { b, n in ek_compose(kind, raw, b, n) } }

    func candidates(_ kind: String, _ raw: String) -> [(text: String, consumed: Int)] {
        queue.sync {
            read { b, n in _ = ek_cjk_candidates(core, kind, raw, 40, b, n) }.split(separator: "\n").compactMap { l -> (text: String, consumed: Int)? in
                let p = l.split(separator: "\t")
                guard p.count == 2 else { return nil }
                return (text: String(p[0]), consumed: Int(p[1]) ?? 0)
            }
        }
    }

    // MARK: learned words

    private struct Learned: Codable { var words: [String: Int] = [:]; var pairs: [String: Int] = [:] }
    private var learned: [String: Learned] = {
        (try? Data(contentsOf: AppGroup.file("learned.json"))).flatMap { try? JSONDecoder().decode([String: Learned].self, from: $0) } ?? [:]
    }()
    private var dirty = 0

    private func sendUser(_ id: String) {
        let l = learned[id] ?? Learned()
        ek_set_user_words(core, l.words.map { "\($0.key)\t\($0.value)\n" }.joined())
        ek_set_user_pairs(core, l.pairs.map { "\($0.key)\t\($0.value)\n" }.joined())
    }

    func learn(_ word: String, after prev: String, boost: Int = 1) {
        guard let id = language?.base, word.count > 1, word.count < 40, word.allSatisfy({ $0.isLetter || "'’-".contains($0) }) else { return }
        queue.async { [self] in
            var l = learned[id] ?? Learned()
            let w = word.lowercased()
            l.words[w, default: 0] += boost
            if !prev.isEmpty { l.pairs[prev.lowercased() + " " + w, default: 0] += 1 }
            if l.words.count > 6000 { l.words = Dictionary(uniqueKeysWithValues: l.words.sorted { $0.value > $1.value }.prefix(4000).map { ($0.key, $0.value) }) }
            if l.pairs.count > 9000 { l.pairs = Dictionary(uniqueKeysWithValues: l.pairs.sorted { $0.value > $1.value }.prefix(6000).map { ($0.key, $0.value) }) }
            learned[id] = l
            dirty += 1
            if dirty >= 12 || boost > 1 { flush() }
        }
    }

    func forget(_ word: String) {
        guard let id = language?.base else { return }
        let w = word.lowercased()
        queue.async { [self] in
            var l = learned[id] ?? Learned()
            l.words[w] = nil
            l.pairs = l.pairs.filter { !$0.key.hasSuffix(" " + w) }
            learned[id] = l
            flush()
        }
    }

    func forgetAll() {
        queue.async { [self] in
            learned = [:]
            flush()
        }
    }

    private func flush() {
        dirty = 0
        if let id = language?.base { sendUser(id) }
        if let d = try? JSONEncoder().encode(learned) { try? d.write(to: AppGroup.file("learned.json"), options: .atomic) }
    }
    func save() { queue.async { [self] in if dirty > 0 { flush() } } }
}
