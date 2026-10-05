import Foundation

enum ConfigLoadIssue: Equatable {
    /// The config file could not be decoded; it was moved aside to `backupURL`
    /// (nil when the move itself failed) and defaults were loaded instead.
    case corrupted(backupURL: URL?)
}

final class ConfigStore {
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let customConfigURL: URL?

    private(set) var lastLoadIssue: ConfigLoadIssue?
    private(set) var configExistedAtLastLoad = false

    init(fileManager: FileManager = .default, configURL: URL? = nil) {
        self.fileManager = fileManager
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.decoder = JSONDecoder()
        self.customConfigURL = configURL
    }

    func load() -> AppConfig {
        lastLoadIssue = nil
        configExistedAtLastLoad = fileManager.fileExists(atPath: configURL.path)
        guard configExistedAtLastLoad else {
            return .defaults()
        }

        do {
            let data = try Data(contentsOf: configURL)
            let decoded = try decoder.decode(AppConfig.self, from: data)
            let migrated = decoded.migratedToCurrentVersion()
            if migrated != decoded {
                try? save(migrated)
            }
            return migrated
        } catch {
            // Never let the next save silently overwrite a config we failed to read.
            lastLoadIssue = .corrupted(backupURL: backUpUnreadableConfig())
            return .defaults()
        }
    }

    func save(_ config: AppConfig) throws {
        let directory = configURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(config)
        try data.write(to: configURL, options: .atomic)
    }

    private func backUpUnreadableConfig() -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let backupURL = configURL
            .deletingLastPathComponent()
            .appendingPathComponent("config.corrupt-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8)).json")

        do {
            try fileManager.moveItem(at: configURL, to: backupURL)
            return backupURL
        } catch {
            return nil
        }
    }

    private var configURL: URL {
        if let customConfigURL {
            return customConfigURL
        }
        return applicationSupportDirectory
            .appendingPathComponent("keyharbor", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    private var applicationSupportDirectory: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return base ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    }
}
