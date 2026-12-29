import Foundation
import os
import Security
import UIKit

/// Places shared by the app and the keyboard. The group id comes from Config/Project.xcconfig through Info.plist.
enum AppGroup {
    /// The test run turns this off to check the way without a group.
    static let allowed = true

    /// Tools that re-sign the app rename the group: the new name is in Info.plist (AltStore) or in the signing profile.
    private static let shared: (id: String, folder: URL)? = {
        guard allowed else { return nil }
        let info = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        let own = Bundle.main.object(forInfoDictionaryKey: "EKAppGroup") as? String ?? ""
        let signed = profileGroups()
        let mine = signed.filter { $0.contains("expressivekb") }
        for id in info + [own] + mine.sorted() + signed.sorted() where !id.isEmpty {
            guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) else { continue }
            if (try? Data([1]).write(to: url.appendingPathComponent(".probe"))) != nil { return (id, url) }
        }
        return nil
    }()

    private static func profileGroups() -> [String] {
        let here = Bundle.main.bundleURL
        for dir in [here, here.deletingLastPathComponent().deletingLastPathComponent()] {
            guard let d = try? Data(contentsOf: dir.appendingPathComponent("embedded.mobileprovision")),
                  let a = d.range(of: Data("<?xml".utf8)), let b = d.range(of: Data("</plist>".utf8), in: a.lowerBound..<d.endIndex),
                  let map = try? PropertyListSerialization.propertyList(from: d.subdata(in: a.lowerBound..<b.upperBound), format: nil) as? [String: Any],
                  let rights = map["Entitlements"] as? [String: Any] else { continue }
            return rights["com.apple.security.application-groups"] as? [String] ?? []
        }
        return []
    }

    /// True when this half of the app can use the shared folder (the keyboard also needs Full Access).
    static var linked: Bool { shared != nil }
    static let id: String = shared?.id ?? ""
    static let defaults: UserDefaults = shared.flatMap { UserDefaults(suiteName: $0.id) } ?? .standard
    static let folder: URL = shared?.folder ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    static func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// Themes, layouts, dictionaries and emoji live once, inside the keyboard extension.
    static let assets: URL = {
        let own = Bundle.main.bundleURL.appendingPathComponent("Assets", isDirectory: true)
        if FileManager.default.fileExists(atPath: own.path) { return own }
        if let plugins = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil) {
            for item in items where item.pathExtension == "appex" {
                let url = item.appendingPathComponent("Assets", isDirectory: true)
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return own
    }()

    static func asset(_ path: String) -> URL { assets.appendingPathComponent(path) }
    static func assetExists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: asset(path).path) }

    // MARK: change notifications between the two processes

    private static let changeName = "com.expressive.keyboard.changed" as CFString

    static func postChange() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(changeName), nil, nil, true)
    }

    static func observeChanges() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(center, nil, { _, _, _, _, _ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: .ekSettingsChanged, object: nil) }
        }, changeName, nil, .deliverImmediately)
    }
}

extension Notification.Name {
    static let ekSettingsChanged = Notification.Name("ekSettingsChanged")
}

/// API keys stay in the Keychain.
enum Secrets {
    static func get(_ name: String) -> String {
        if let b = Relay.get("key." + name, secret: true) { return String(data: b.data, encoding: .utf8) ?? "" }
        // keys saved by the first version
        var out: AnyObject?
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ExpressiveKeyboard", kSecAttrAccount as String: name,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func set(_ name: String, _ value: String) {
        if value != get(name) { Relay.put("key." + name, Data(value.utf8), secret: true) }
    }
}

/// Interface text: Italian or English, following the phone.
enum L10n {
    static let italian: Bool = (Locale.preferredLanguages.first ?? "en").hasPrefix("it")

    /// Labels of the original (Russian) plugins and themes.
    private static let table: [String: [String]] = {
        guard let data = try? Data(contentsOf: AppGroup.asset("plugin-strings.json")),
              let map = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { return [:] }
        return map
    }()

    static func plugin(_ text: String) -> String {
        guard let pair = table[text], pair.count == 2 else { return text }
        return italian ? pair[0] : pair[1]
    }
}

func T(_ it: String, _ en: String) -> String { L10n.italian ? it : en }

/// Notes for the simulated test run: what happened and how much memory the process uses. Empty in the released app.
func mark(_ text: @autoclosure () -> String) {
    #if DEBUG
    var info = task_vm_info_data_t()
    var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let ok = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
    let line = "MARK \(ok == KERN_SUCCESS ? Int(info.phys_footprint >> 20) : -1)MB \(text())"
    Logger(subsystem: "ek", category: "mark").notice("\(line, privacy: .public)")
    #endif
}
