import Foundation

/// Runtime credentials are kept in the application sandbox, never in source or CI artifacts.
enum RuntimeCredentials {
    static let keys = ["amapIOSKey", "amapWebServiceKey", "amapJSKey", "amapSecurityCode", "doubaoAPIKey", "openAIKey", "openAIModel"]

    private static func fileURL() throws -> URL {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return folder.appendingPathComponent("RouteOptimizerCredentials.json")
    }

    static func load() -> [String: String] {
        guard let url = try? fileURL(), let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return values
    }

    static func value(_ key: String) -> String { load()[key] ?? "" }

    static func save(_ input: [String: String]) throws {
        var values: [String: String] = [:]
        for key in keys { values[key] = (input[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var url = try fileURL()
        try JSONEncoder().encode(values).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var resource = URLResourceValues()
        resource.isExcludedFromBackup = true
        try? url.setResourceValues(resource)
    }
}
