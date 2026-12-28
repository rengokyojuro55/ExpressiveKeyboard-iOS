import Foundation
#if canImport(FoundationModels) && !(targetEnvironment(simulator) && arch(x86_64))
import FoundationModels
#endif

struct ServiceError: LocalizedError {
    let text: String
    init(_ t: String) { text = t }
    var errorDescription: String? { text }
}

enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.urlCache = nil
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }()

    static func data(_ url: String, method: String = "GET", headers: [String: String] = [:], body: Data? = nil, timeout: TimeInterval = 10) async throws -> Data {
        guard let u = URL(string: url) else { throw ServiceError(T("Indirizzo non valido", "Invalid address")) }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.httpMethod = method
        r.httpBody = body
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        do {
            let (d, resp) = try await session.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else { throw HTTPError(code: code, body: String(data: d.prefix(600), encoding: .utf8) ?? "") }
            return d
        } catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            throw ServiceError(T("Nessuna connessione", "No connection"))
        }
    }
    static func json(_ d: Data) -> Any? { try? JSONSerialization.jsonObject(with: d, options: .fragmentsAllowed) }
}

struct HTTPError: LocalizedError {
    let code: Int, body: String
    /// Message sent by the service, when there is one.
    var detail: String {
        let o = Net.json(Data(body.utf8)) as? JSONMap
        let e = o?["error"] as? JSONMap
        return e?["message"] as? String ?? o?["message"] as? String ?? o?["error"] as? String ?? ""
    }
    var errorDescription: String? {
        switch code {
        case 401: return T("Chiave non valida", "Invalid key")
        case 403: return T("Accesso negato dal servizio", "The service refused access")
        case 404: return T("Modello o indirizzo non trovato", "Model or address not found")
        case 429: return T("Troppe richieste: riprova tra poco", "Too many requests: try again soon")
        default: return T("Errore del server (\(code))", "Server error (\(code))") + (detail.isEmpty ? "" : ": " + detail.prefix(140))
        }
    }
}

// MARK: GIF

struct GifItem: Identifiable, Hashable { let id, title, preview, full: String }
struct GifPage { var items: [GifItem]; var next: String?; var error: String? }

/// KLIPY or GIPHY with the user's key; a small built-in set without one (GifCatalog in KeyboardData.kt).
enum Gifs {
    static let categories: [(title: String, query: String)] = [
        ("🔥 Top", ""), (T("👋 Ciao", "👋 Hello"), "hello"), (T("😂 Ridere", "😂 Funny"), "lol funny"), (T("❤️ Amore", "❤️ Love"), "love"), (T("👍 Sì", "👍 Yes"), "yes"),
        ("🙅 No", "no"), (T("🙏 Grazie", "🙏 Thanks"), "thank you"), (T("😢 Triste", "😢 Sad"), "sad"), ("😮 Wow", "wow"), (T("🎉 Festa", "🎉 Party"), "party celebrate"),
        (T("💃 Ballo", "💃 Dance"), "dance"), ("😎 Meme", "meme"), (T("🐱 Gatti", "🐱 Cats"), "cute cat"), (T("🐶 Cani", "🐶 Dogs"), "cute dog"), ("🤔 Hmm", "thinking"), (T("😴 Sonno", "😴 Sleepy"), "sleepy tired")]

    private static let builtIn: [(String, String, String)] = [
        ("Ju7l5y9osyymQ", "Dance", "dance"), ("3o7abKhOpu0NwenH3O", "Thumbs up", "yes"), ("l0MYt5jPR6QX5pnqM", "Party", "party celebrate"), ("26ufdipQqU2lhNA4g", "Mind blown", "wow"),
        ("5GoVLqeAOo6PK", "Excited", "wow"), ("QMHoU66sBXqqLqYvGO", "This is fine", "meme"), ("YnkMcHgNIMW4Yfmjxr", "Stonks", "meme"), ("3o7527pa7qs9kCG78A", "Confused dog", "thinking"),
        ("d3mlE7uhX8KFgEmY", "Smart", "thinking"), ("10UeedrT5MIfPG", "Laughing", "lol funny"), ("7rj2ZgttvgomY", "Slow clap", "party celebrate"), ("JIX9t2j0ZTN9S", "Cat typing", "cute cat"),
        ("MDJ9IbxxvDUQM", "Cat kiss", "cute cat"), ("VbnUQpnihPSIgIXuZv", "Computer cat", "cute cat"), ("3M4NpbLCTxBqU", "Hug", "love"), ("l4pTdcifPZLpDjL1e", "Hearts", "love")]

    static func fallback(_ q: String) -> [GifItem] {
        let words = q.lowercased().split(separator: " ")
        let hit = builtIn.filter { b in b.2 == q || words.contains { b.1.lowercased().contains($0) || b.2.contains($0) } }
        return (hit.isEmpty ? builtIn : hit).map { GifItem(id: $0.0, title: $0.1, preview: "https://media.giphy.com/media/\($0.0)/200w_d.gif", full: "https://media.giphy.com/media/\($0.0)/giphy.gif") }
    }
    static var online: Bool { !Secrets.get("klipy").isEmpty || !Secrets.get("giphy").isEmpty }

    static func load(_ q: String, next: String?) async -> GifPage {
        let klipy = Secrets.get("klipy"), giphy = Secrets.get("giphy")
        var problem: String?
        if !klipy.isEmpty { do { let p = try await fromKlipy(klipy, q, next); if !p.items.isEmpty { return p } } catch { problem = error.localizedDescription } }
        if !giphy.isEmpty { do { return try await fromGiphy(giphy, q, next) } catch { problem = error.localizedDescription } }
        return GifPage(items: next == nil ? fallback(q) : [], next: nil, error: problem)
    }

    private static func fromKlipy(_ key: String, _ q: String, _ next: String?) async throws -> GifPage {
        let base = "https://api.klipy.com/v2/" + (q.isEmpty ? "featured?" : "search?q=\(q.urlEncoded)&")
        let loc = Locale.current.identifier.urlEncoded
        let d = try await Net.data(base + "key=\(key.urlEncoded)&limit=30&client_key=expressive_keyboard&contentfilter=medium&locale=\(loc)&media_filter=tinygif,gif,mediumgif" + (next.map { "&pos=" + $0.urlEncoded } ?? ""))
        let root = Net.json(d) as? JSONMap ?? [:]
        let items = (root["results"] as? [JSONMap] ?? []).compactMap { r -> GifItem? in
            guard let f = r["media_formats"] as? JSONMap else { return nil }
            func u(_ n: String) -> String? { (f[n] as? JSONMap)?["url"] as? String }
            guard let small = u("tinygif") ?? u("nanogif") ?? u("gif") else { return nil }
            return GifItem(id: "\(r["id"] ?? small)", title: r["content_description"] as? String ?? r["title"] as? String ?? "GIF", preview: small, full: u("mediumgif") ?? u("gif") ?? small)
        }
        let n = root["next"].map { "\($0)" } ?? ""
        return GifPage(items: items, next: n.isEmpty || n == "0" || items.isEmpty ? nil : n)
    }

    private static func fromGiphy(_ key: String, _ q: String, _ next: String?) async throws -> GifPage {
        let off = Int(next ?? "") ?? 0
        let lang = Locale.current.languageCode ?? "en"
        let base = "https://api.giphy.com/v1/gifs/" + (q.isEmpty ? "trending?" : "search?q=\(q.urlEncoded)&lang=\(lang)&")
        let d = try await Net.data(base + "api_key=\(key.urlEncoded)&limit=30&offset=\(off)&rating=pg-13")
        let root = Net.json(d) as? JSONMap ?? [:]
        let items = (root["data"] as? [JSONMap] ?? []).compactMap { r -> GifItem? in
            let im = r["images"] as? JSONMap ?? [:]
            func u(_ n: String) -> String? { (im[n] as? JSONMap)?["url"] as? String }
            guard let small = u("fixed_width_downsampled") ?? u("fixed_height") else { return nil }
            return GifItem(id: r["id"] as? String ?? small, title: r["title"] as? String ?? "GIF", preview: small, full: u("downsized") ?? u("original") ?? small)
        }
        let total = Int(number((root["pagination"] as? JSONMap)?["total_count"]) ?? 0), end = off + items.count
        return GifPage(items: items, next: !items.isEmpty && end < total && end < 4999 ? String(end) : nil)
    }
}

// MARK: translator

/// Google's public endpoints, then MyMemory: the Android app's order without its author's private gateway.
enum Translator {
    static func translate(_ text: String, to target: String, from: String = "auto") async throws -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        let to = code(target), src = from == "auto" ? "auto" : code(from)
        var last: Error?
        let ways: [(Int, (String, String, String) async throws -> String)] = [(4500, gtx), (1500, dictionary), (450, myMemory)]
        for (limit, way) in ways {
            do {
                var out = ""
                for piece in split(clean, limit) {
                    let body = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                    let end = piece.lastIndex { !$0.isWhitespace }.map { piece.index(after: $0) } ?? piece.startIndex
                    out += body.isEmpty ? "" : try await way(body, src, to).trimmingCharacters(in: .whitespacesAndNewlines)
                    out += piece[end...]
                }
                if !out.isEmpty { return out.trimmingCharacters(in: .whitespacesAndNewlines) }
            } catch is CancellationError { throw CancellationError() } catch { last = error }
        }
        throw last ?? ServiceError(T("Traduzione non riuscita", "Translation failed"))
    }

    static func code(_ c: String) -> String {
        let l = c.lowercased()
        if l.hasPrefix("en-") { return "en" }
        switch l {
        case "zh", "zh-cn": return "zh-CN"
        case "zh-tw": return "zh-TW"
        case "bn-bd", "bn-phonetic": return "bn"
        case "ar-eg": return "ar"
        case "es-mx", "es-419": return "es"
        case "ur-in": return "ur"
        case "he": return "iw"
        default: return c
        }
    }

    /// Pieces no longer than `max`, cut at paragraphs, sentences or spaces.
    static func split(_ t: String, _ max: Int) -> [String] {
        var rest = Substring(t), out: [String] = []
        while rest.count > max {
            let window = rest.prefix(max)
            var cut = window.endIndex
            for sep in ["\n", ". ", "! ", "? ", " "] {
                if let r = window.range(of: sep, options: .backwards), window.distance(from: window.startIndex, to: r.lowerBound) > max / 3 { cut = r.upperBound; break }
            }
            out.append(String(rest[..<cut]))
            rest = rest[cut...]
        }
        if !rest.isEmpty { out.append(String(rest)) }
        return out
    }

    private static let agent = ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile Safari/604.1"]

    private static func gtx(_ t: String, _ from: String, _ to: String) async throws -> String {
        var h = agent
        h["Content-Type"] = "application/x-www-form-urlencoded;charset=UTF-8"
        let d = try await Net.data("https://translate.googleapis.com/translate_a/single?client=gtx&sl=\(from)&tl=\(to)&dt=t&ie=UTF-8&oe=UTF-8", method: "POST", headers: h, body: Data(("q=" + t.urlEncoded).utf8))
        let parts = (Net.json(d) as? [Any])?.first as? [[Any]] ?? []
        return parts.compactMap { $0.first as? String }.joined()
    }
    private static func dictionary(_ t: String, _ from: String, _ to: String) async throws -> String {
        let d = try await Net.data("https://clients5.google.com/translate_a/t?client=dict-chrome-ex&sl=\(from)&tl=\(to)&q=" + t.urlEncoded, headers: agent)
        return (Net.json(d) as? [Any] ?? []).compactMap { $0 as? String ?? ($0 as? [Any])?.first as? String }.joined()
    }
    private static func myMemory(_ t: String, _ from: String, _ to: String) async throws -> String {
        var src = from
        if src == "auto" {
            src = "en"
            for u in t.unicodeScalars {
                if (0x400...0x4FF).contains(u.value) { src = "ru" } else if (0x3040...0x30FF).contains(u.value) { src = "ja" } else if (0xAC00...0xD7AF).contains(u.value) { src = "ko" }
                else if (0x4E00...0x9FFF).contains(u.value) { src = "zh-CN" } else if (0x600...0x6FF).contains(u.value) { src = "ar" }
                if src != "en" { break }
            }
            if src == "en", to == "en" { src = Locale.current.languageCode ?? "it" }
        }
        if src == to { return t }
        let d = try await Net.data("https://api.mymemory.translated.net/get?langpair=\(src)%7C\(to)&q=" + t.urlEncoded)
        return ((Net.json(d) as? JSONMap)?["responseData"] as? JSONMap)?["translatedText"] as? String ?? ""
    }
}

// MARK: AI

struct AITask: Identifiable, Hashable {
    let id, title, icon, prompt: String

    static let proofread = AITask(id: "proofread", title: T("Correggi", "Fix"), icon: "checkmark", prompt: "")
    static let custom = AITask(id: "custom", title: T("Istruzione", "Instruction"), icon: "wand.and.stars", prompt: "")
    static let dictation = AITask(id: "dictation", title: "", icon: "mic", prompt: "")
    static var tools: [AITask] {
        let mine = L10n.italian ? "Italian" : "English", other = L10n.italian ? "English" : "Spanish"
        return [proofread,
         AITask(id: "smart_reply", title: T("3 risposte", "3 replies"), icon: "bubble.left.and.bubble.right", prompt: "Write 3 natural, ready-to-send reply options in the same language separated strictly by ' ||| ': (1) very short, (2) polite, (3) friendly. Output ONLY the 3 replies separated by ' ||| '."),
         AITask(id: "translate", title: T("Traduci", "Translate"), icon: "globe", prompt: "If the text is mostly in \(mine), translate it naturally into \(other); otherwise translate it naturally into \(mine). Preserve tone, slang and formatting."),
         AITask(id: "structure", title: T("Elenco", "List"), icon: "list.bullet", prompt: "Organize this messy text or voice transcript into a clean, concise message or bulleted checklist (using • bullets). Remove filler words, fix punctuation, keep the original language."),
         AITask(id: "professional", title: T("Formale", "Formal"), icon: "briefcase", prompt: "Rewrite the text in a professional, polite and clear business tone. Keep every fact and the meaning."),
         AITask(id: "casual", title: T("Amichevole", "Friendly"), icon: "face.smiling", prompt: "Rewrite the text in a relaxed, friendly, conversational tone, as if writing to a friend. Keep the meaning."),
         AITask(id: "concise", title: T("Più breve", "Shorter"), icon: "scissors", prompt: "Make the text noticeably shorter and clearer: remove filler and repetition, keep every important point."),
         AITask(id: "emotive", title: T("Più caloroso", "Warmer"), icon: "flame", prompt: "Rewrite the text to be warmer, more expressive and emotional, while keeping the meaning."),
         AITask(id: "emojify", title: "Emoji", icon: "sparkles", prompt: "Keep the text as it is (fix obvious typos only) and add fitting emoji in natural places. Do not overdo it."),
         AITask(id: "elaborate", title: T("Più dettagli", "Longer"), icon: "text.append", prompt: "Expand the text a little: make it more complete and detailed, keeping the same tone and meaning."),
         AITask(id: "continue", title: T("Continua", "Continue"), icon: "pencil.line", prompt: "Continue the text naturally with the most likely next words: from a few words up to one sentence, in the same language, voice and style. Reply with the continuation only, do not repeat the given text.")]
    }
}

struct AIProvider: Identifiable, Hashable {
    let id, title, base, model: String
    let kind: String     // openai, gemini, anthropic
    static let all = [
        AIProvider(id: "GEMINI", title: "Gemini", base: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-flash-latest", kind: "gemini"),
        AIProvider(id: "CLAUDE", title: "Claude", base: "https://api.anthropic.com/v1", model: "claude-haiku-5-5", kind: "anthropic"),
        AIProvider(id: "OPENAI", title: "OpenAI", base: "https://api.openai.com/v1", model: "gpt-4.1-mini", kind: "openai"),
        AIProvider(id: "GROQ", title: "Groq", base: "https://api.groq.com/openai/v1", model: "llama-3.3-70b-versatile", kind: "openai"),
        AIProvider(id: "OPENROUTER", title: "OpenRouter", base: "https://openrouter.ai/api/v1", model: "openrouter/auto", kind: "openai")]
}

/// Text tools (AiFix.kt). Providers with a key come first; Apple's on-device model replaces Gemini Nano;
/// LanguageTool corrects for free without a key.
enum AI {
    private static let fixPrompt = """
    You fix text typed on a phone keyboard. Correct spelling, typos, grammar, punctuation and capitalization. Keep the original language, meaning, tone, slang, emoji, line breaks and formatting. \
    Do not translate, shorten, expand, explain or add anything. If the text is already correct, return it unchanged. Reply with the corrected text only.
    """
    private static let rewritePrompt = """
    You are a writing assistant built into a phone keyboard. You get text the user typed and a task. Always answer in the same language as the text (never translate unless the task explicitly asks). \
    Keep names, numbers, links and facts. Fix typos along the way. No quotes around the answer, no comments, no explanations, no alternatives. Reply with the resulting text only.
    """
    private static let customPrompt = """
    You are a writing assistant built into a phone keyboard. Follow the user's instruction. If text is given, apply the instruction to that text; if no text is given, write what the instruction asks for. \
    Use the language of the text, or of the instruction if there is no text, unless the instruction asks otherwise. Reply with the resulting text only, without quotes, comments or explanations.
    """
    private static let dictationPrompt = """
    You clean up speech-to-text dictation like a careful human transcriber. Remove filler words and hesitations (um, uh, er, like, you know, ehm, cioè, tipo, diciamo), stutters, repeated words and false starts. \
    When the speaker corrects themselves, keep only the correction. Add proper punctuation, capitalization and paragraph breaks; write numbers, times and dates naturally. \
    Keep the speaker's words, language, meaning and style: do not rephrase, summarize, translate or add anything. Reply with the cleaned text only.
    """

    private struct Target { let title: String; let run: (String, String) async throws -> String }

    static func hasModel(_ s: KBSettings) -> Bool { !targets(s).isEmpty }

    private static func targets(_ s: KBSettings) -> [Target] {
        var list: [(String, Target)] = []
        for p in AIProvider.all {
            let key = Secrets.get("ai." + p.id)
            guard !key.isEmpty else { continue }
            let model = s.aiModels[p.id].flatMap { $0.isEmpty ? nil : $0 } ?? p.model
            list.append((p.id, Target(title: p.title) { try await ask(p.kind, p.base, key, model, $0, $1) }))
        }
        for c in s.customAI where !c.url.isEmpty {
            let key = Secrets.get("ai.custom." + c.id)
            list.append(("CUSTOM:" + c.id, Target(title: c.name.isEmpty ? c.url : c.name) { try await ask(c.anthropic ? "anthropic" : "openai", base(c.url), key, c.model, $0, $1) }))
        }
        if OnDevice.available { list.append(("APPLE", Target(title: T("Sul telefono", "On this phone")) { try await OnDevice.ask($0, $1) })) }
        if let i = list.firstIndex(where: { $0.0 == s.aiProvider }) { list.insert(list.remove(at: i), at: 0) }
        return list.map { $0.1 }
    }

    /// Returns the new text and the name of the service that wrote it.
    static func run(_ task: AITask, text: String, instruction: String = "", settings s: KBSettings, language: String) async throws -> (String, String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty, task.id != "custom" { throw ServiceError(T("Non c'è testo", "There is no text")) }
        if text.count > 8000 { throw ServiceError(T("Testo troppo lungo", "The text is too long")) }
        let system: String, user: String
        switch task.id {
        case "proofread": system = fixPrompt; user = text
        case "dictation": system = dictationPrompt; user = text
        case "custom": system = customPrompt; user = "Instruction: " + instruction + (clean.isEmpty ? "" : "\n\nText:\n" + text)
        default: system = rewritePrompt; user = "Task: \(task.prompt)\n\nText:\n\(text)"
        }
        var last: Error?
        if s.aiProvider != "LANGUAGETOOL" || task.id != "proofread" {
            for t in targets(s) {
                do {
                    let out = strip(try await t.run(system, user))
                    if !out.isEmpty { return (out, t.title) }
                } catch is CancellationError { throw CancellationError() } catch { last = error }
            }
        }
        if task.id == "proofread" { return (try await languageTool(text, language), "LanguageTool") }
        throw last ?? ServiceError(T("Aggiungi una chiave IA nell'app (Gemini ha un piano gratuito)", "Add an AI key in the app (Gemini has a free tier)"))
    }

    private static func strip(_ s: String) -> String {
        s.replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func base(_ url: String) -> String {
        var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !u.hasPrefix("http") { u = "https://" + u }
        while u.hasSuffix("/") { u.removeLast() }
        for tail in ["/chat/completions", "/messages", "/models"] where u.hasSuffix(tail) { u.removeLast(tail.count) }
        return URL(string: u)?.path.isEmpty == true ? u + "/v1" : u
    }

    private static func post(_ url: String, _ body: JSONMap, _ headers: [String: String]) async throws -> JSONMap {
        var h = headers
        h["Content-Type"] = "application/json; charset=utf-8"
        let d = try await Net.data(url, method: "POST", headers: h, body: try JSONSerialization.data(withJSONObject: body), timeout: 30)
        return Net.json(d) as? JSONMap ?? [:]
    }

    static func ask(_ kind: String, _ base: String, _ key: String, _ model: String, _ system: String, _ user: String) async throws -> String {
        switch kind {
        case "gemini":
            let r = try await post("\(base)/models/\(model):generateContent",
                                   ["systemInstruction": ["parts": [["text": system]]], "contents": [["role": "user", "parts": [["text": user]]] as JSONMap]], ["x-goog-api-key": key])
            let parts = ((r["candidates"] as? [JSONMap])?.first?["content"] as? JSONMap)?["parts"] as? [JSONMap] ?? []
            return parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        case "anthropic":
            let r = try await post(base + "/messages", ["model": model, "max_tokens": 8000, "system": system, "messages": [["role": "user", "content": user]]],
                                   ["x-api-key": key, "anthropic-version": "2023-06-01"])
            return (r["content"] as? [JSONMap] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        default:
            var b: JSONMap = ["messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
            if !model.isEmpty { b["model"] = model }
            let r = try await post(base + "/chat/completions", b, key.isEmpty ? [:] : ["Authorization": "Bearer " + key])
            return ((r["choices"] as? [JSONMap])?.first?["message"] as? JSONMap)?["content"] as? String ?? ""
        }
    }

    /// Short request used by the "Test" button.
    static func test(kind: String, base: String, key: String, model: String) async throws -> String {
        strip(try await ask(kind, base, key, model, fixPrompt, "helo wrold"))
    }

    private static func languageTool(_ text: String, _ lang: String) async throws -> String {
        let l = lang == "en" ? "en-US" : lang == "de" ? "de-DE" : lang == "pt" ? "pt-PT" : lang
        let d = try await Net.data("https://api.languagetool.org/v2/check", method: "POST", headers: ["Content-Type": "application/x-www-form-urlencoded"],
                                   body: Data("text=\(text.urlEncoded)&language=\(l.urlEncoded)".utf8), timeout: 15)
        let out = NSMutableString(string: text)
        let matches = (Net.json(d) as? JSONMap)?["matches"] as? [JSONMap] ?? []
        for m in matches.reversed() {
            guard let at = number(m["offset"]), let len = number(m["length"]), let fix = (m["replacements"] as? [JSONMap])?.first?["value"] as? String else { continue }
            let r = NSRange(location: Int(at), length: Int(len))
            if r.location + r.length <= out.length { out.replaceCharacters(in: r, with: fix) }
        }
        return out as String
    }
}

/// Apple Intelligence model on the phone (iOS 26 and later).
enum OnDevice {
    static var available: Bool {
        #if canImport(FoundationModels) && !(targetEnvironment(simulator) && arch(x86_64))
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }
    static func ask(_ system: String, _ user: String) async throws -> String {
        #if canImport(FoundationModels) && !(targetEnvironment(simulator) && arch(x86_64))
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: system)
            return try await session.respond(to: user).content
        }
        #endif
        throw ServiceError(T("Non disponibile su questo telefono", "Not available on this phone"))
    }
}
