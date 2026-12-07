import Foundation

/// Ardia's profile IDs are not Chromium profile directories. Keep them intact
/// for the official CLI's `apply` open operation.
public enum ArdiaProfiles {
    public static let bundleID = "com.ardia.browser"
    public static let supportPath = "Library/Application Support/com.ardia.browser"

    public static func profiles(session: Data) -> [BrowserProfile] {
        guard let root = try? JSONSerialization.jsonObject(with: session) as? [String: Any],
              let rows = root["profiles"] as? [String: Any],
              let order = root["profileOrder"] as? [String] else { return [] }
        var seen = Set<String>()
        return order.compactMap { id in
            guard !id.isEmpty, seen.insert(id).inserted,
                  let row = rows[id] as? [String: Any],
                  let name = row["name"] as? String else { return nil }
            return BrowserProfile(directory: id, name: name.isEmpty ? id : name)
        }
    }

    public static func openArguments(url: URL, profile: String, dataDirectory: URL) throws -> [String] {
        let parameters: [String: Any] = ["ops": [[
            "op": "open", "urls": [url.absoluteString], "profile": profile, "activate": true
        ]]]
        let data = try JSONSerialization.data(withJSONObject: parameters, options: [.sortedKeys])
        return ["--data-dir", dataDirectory.path, "call", "apply", "--params",
                String(decoding: data, as: UTF8.self), "--json"]
    }

    public static func didOpen(_ response: Data) -> Bool {
        guard let result = try? JSONSerialization.jsonObject(with: response) as? [String: Any],
              result["ok"] as? Bool == true,
              result["applied"] as? Int == 1,
              let rows = result["results"] as? [[String: Any]], rows.count == 1,
              rows[0]["op"] as? String == "open",
              let tabs = rows[0]["tabs"] as? [String], tabs.count == 1,
              !tabs[0].isEmpty else { return false }
        return true
    }
}
