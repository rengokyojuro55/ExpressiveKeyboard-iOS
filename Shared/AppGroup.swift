import Foundation
import os
import Security
import UIKit

/// Places shared by the app and the keyboard. The group id comes from Config/Project.xcconfig through Info.plist.
enum AppGroup {
    /// Tools that re-sign the app with a free Apple ID (AltStore) rename the group and list the new name here.
    static let id: String = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String])?.first
        ?? Bundle.main.object(forInfoDictionaryKey: "EKAppGroup") as? String ?? ""
    static let defaults: UserDefaults = UserDefaults(suiteName: id) ?? .standard

    /// Shared folder; without Full Access the keyboard falls back to its own private folder.
    static let folder: URL = {
        let fm = FileManager.default
        if let shared = fm.containerURL(forSecurityApplicationGroupIdentifier: id) {
            let probe = shared.appendingPathComponent(".probe")
            if (try? Data([1]).write(to: probe)) != nil { return shared }
        }
        return fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }()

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

/// API keys stay in the Keychain, shared through the app group.
enum Secrets {
    private static func query(_ name: String) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ExpressiveKeyboard",
            kSecAttrAccount as String: name
        ]
        #if !targetEnvironment(simulator)
        if !AppGroup.id.isEmpty { q[kSecAttrAccessGroup as String] = AppGroup.id }
        #endif
        return q
    }

    static func get(_ name: String) -> String {
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func set(_ name: String, _ value: String) {
        let q = query(name)
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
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
