import Foundation
import Security

/// Carries settings from the app to the keyboard whatever the signing tool did.
/// The normal way is the app group. Tools that re-sign the app may drop or rename it, so every value also goes
/// through the keychain, which both halves of a signed app can usually read. The newest copy wins.
enum Relay {
    struct Box { let time: Double; let data: Data }

    static let isKeyboard = Bundle.main.bundleURL.pathExtension == "appex"
    private static let service = "ExpressiveKeyboard.relay"
    private static let queue = DispatchQueue(label: "ek.relay", qos: .userInitiated)
    private static var added: Set<String> = []           // used on `queue` only
    private static var waiting: [String: Int] = [:]      // main thread only

    // MARK: values

    /// `secret` values never touch the preferences file. Returns the time given to the value.
    @discardableResult
    static func put(_ name: String, _ data: Data, secret: Bool = false) -> Double {
        let now = Date().timeIntervalSince1970
        let box = pack(now, data)
        if !secret { AppGroup.defaults.set(box, forKey: "relay." + name) }
        queue.async { write(name, box); AppGroup.postChange() }
        return now
    }

    /// Like `put` for values that change many times a second (sliders): the keychain gets only the last one.
    static func putSoon(_ name: String, _ data: Data) -> Double {
        let now = Date().timeIntervalSince1970
        let box = pack(now, data)
        AppGroup.defaults.set(box, forKey: "relay." + name)
        AppGroup.postChange()
        let turn = (waiting[name] ?? 0) + 1
        waiting[name] = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard waiting[name] == turn else { return }
            queue.async { write(name, box); AppGroup.postChange() }
        }
        return now
    }

    static func get(_ name: String, secret: Bool = false) -> Box? {
        let near = secret ? nil : AppGroup.defaults.data(forKey: "relay." + name).flatMap(unpack)
        guard let far = read(name) else { return near }
        guard let n = near else { return far }
        return far.time > n.time ? far : n
    }

    private static func pack(_ t: Double, _ d: Data) -> Data {
        var bits = t.bitPattern.bigEndian
        return Data(bytes: &bits, count: 8) + d
    }
    private static func unpack(_ d: Data) -> Box? {
        guard d.count >= 8 else { return nil }
        let bits = d.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return Box(time: Double(bitPattern: bits), data: Data(d.dropFirst(8)))
    }

    // MARK: keychain

    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
    }

    /// Every keychain group both halves might share; the ones this signature does not allow simply refuse the item.
    static let groups: [String?] = {
        var out: [String?] = [nil]
        let q = query("probe")
        var add = q
        add[kSecValueData as String] = Data([1])
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
        var ask = q, found: AnyObject?
        ask[kSecReturnAttributes as String] = true
        if SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess,
           let own = (found as? [String: Any])?[kSecAttrAccessGroup as String] as? String, let team = own.split(separator: ".").first {
            let host = isKeyboard ? Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent() : Bundle.main.bundleURL
            out.append("\(team).*")
            if let id = Bundle(url: host)?.bundleIdentifier { out.append("\(team).\(id)") }
        }
        if AppGroup.linked { out.append(AppGroup.id) }
        return out
    }()

    private static func write(_ name: String, _ box: Data) {
        // without a group the update reaches the copies in all the groups we may use
        SecItemUpdate(query(name) as CFDictionary, [kSecValueData as String: box] as CFDictionary)
        guard !added.contains(name) else { return }
        added.insert(name)
        for g in groups {
            var add = query(name)
            if let g = g { add[kSecAttrAccessGroup as String] = g }
            add[kSecValueData as String] = box
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private static func read(_ name: String) -> Box? {
        var q = query(name), out: AnyObject?
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        let list = out as? [Data] ?? (out as? Data).map { [$0] } ?? []
        return list.compactMap(unpack).max { $0.time < $1.time }
    }

    private static func erase(_ name: String) {
        SecItemDelete(query(name) as CFDictionary)
        added.remove(name)
    }

    // MARK: the keyboard introduces itself

    struct Hello: Codable { var full = false, group = "" }
    static var hello: (time: Date, value: Hello)? {
        guard let b = get("hello"), let h = try? JSONDecoder().decode(Hello.self, from: b.data) else { return nil }
        return (Date(timeIntervalSince1970: b.time), h)
    }
    static func sayHello(full: Bool) {
        let h = Hello(full: full, group: AppGroup.linked ? AppGroup.id : "")
        if let old = hello, old.value.full == h.full, old.value.group == h.group, Date().timeIntervalSince(old.time) < 600 { return }
        if let d = try? JSONEncoder().encode(h) { put("hello", d) }
    }
    /// Both halves see the same shared folder.
    static var sameFolder: Bool { AppGroup.linked && hello?.value.group == AppGroup.id }

    // MARK: files (background picture and installed plugins), only when there is no shared folder

    private static func manifest() -> [String: Double] {
        get("files").flatMap { try? JSONDecoder().decode([String: Double].self, from: $0.data) } ?? [:]
    }

    /// App side: sends what changed since last time.
    static func pushFiles() {
        guard !isKeyboard, !sameFolder else { return }
        let fm = FileManager.default, plugins = (try? fm.contentsOfDirectory(atPath: AppGroup.file("plugins").path)) ?? []
        let old = manifest()
        var now: [String: Double] = [:]
        for name in ["background.jpg"] + plugins.map({ "plugins/" + $0 }) {
            let url = AppGroup.file(name)
            guard let a = try? fm.attributesOfItem(atPath: url.path), let when = a[.modificationDate] as? Date, (a[.size] as? Int ?? .max) < 1_500_000 else { continue }
            now[name] = when.timeIntervalSince1970
            if old[name] != now[name], let d = try? Data(contentsOf: url) { queue.sync { write("file." + name, pack(when.timeIntervalSince1970, d)) } }
        }
        guard now != old, let d = try? JSONEncoder().encode(now) else { return }
        for gone in old.keys where now[gone] == nil { queue.sync { erase("file." + gone) } }
        put("files", d)
    }

    /// Keyboard side: brings its private folder up to date.
    static func pullFiles() {
        guard isKeyboard, !AppGroup.linked else { return }
        let want = manifest(), key = "relay.have"
        var have = AppGroup.defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
        guard want != have else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: AppGroup.file("plugins"), withIntermediateDirectories: true)
        for (name, time) in want where have[name] != time {
            if let b = read("file." + name), (try? b.data.write(to: AppGroup.file(name), options: .atomic)) != nil { have[name] = time }
        }
        for name in Array(have.keys) where want[name] == nil { try? fm.removeItem(at: AppGroup.file(name)); have[name] = nil }
        AppGroup.defaults.set(have, forKey: key)
    }
}
