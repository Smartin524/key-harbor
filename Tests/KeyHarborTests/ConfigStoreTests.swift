import Carbon
import XCTest
@testable import KeyHarborCore

final class ConfigStoreTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    private var configURL: URL {
        temporaryDirectory.appendingPathComponent("config.json")
    }

    func testRoundTripPreservesSettingsAndBindings() throws {
        let store = ConfigStore(configURL: configURL)
        let expected = AppConfig(
            version: AppConfig.currentVersion,
            hotkeysEnabled: false,
            modifierPreset: .hyper,
            pressAgainAction: .closeWindow,
            bindings: [
                AppBinding(
                    displayName: "Test App",
                    bundleIdentifier: "com.example.test",
                    appPath: "/Applications/Test App.app",
                    keyCode: KeyCodes.t,
                    modifiers: ShortcutModifierPreset.hyper.modifiers
                )
            ]
        )

        try store.save(expected)
        let loaded = store.load()

        XCTAssertEqual(loaded, expected)
        XCTAssertTrue(store.configExistedAtLastLoad)
        XCTAssertNil(store.lastLoadIssue)
    }

    func testMissingConfigReportsFirstLaunch() {
        let store = ConfigStore(configURL: configURL)
        XCTAssertEqual(store.load().bindings.map(\.bundleIdentifier), AppConfig.defaults().bindings.map(\.bundleIdentifier))
        XCTAssertFalse(store.configExistedAtLastLoad)
    }

    func testLegacyBindingEnabledFieldDoesNotBreakDecoding() throws {
        let legacyJSON = """
        {
          "version": 1,
          "hotkeysEnabled": true,
          "bindings": [
            {
              "id": "00000000-0000-0000-0000-000000000001",
              "displayName": "Legacy App",
              "bundleIdentifier": "com.example.legacy",
              "appPath": "/Applications/Legacy.app",
              "keyCode": 13,
              "modifiers": 2048,
              "isEnabled": false
            }
          ]
        }
        """

        let config = try JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))

        XCTAssertEqual(config.bindings.count, 1)
        XCTAssertEqual(config.bindings[0].bundleIdentifier, "com.example.legacy")
        XCTAssertEqual(config.modifierPreset, .option)
        XCTAssertEqual(config.pressAgainAction, .hide)
    }

    func testVersionTwoConfigMigratesWithoutChangingBindings() throws {
        let versionTwoJSON = """
        {
          "version": 2,
          "hotkeysEnabled": true,
          "bindings": [
            {
              "id": "00000000-0000-0000-0000-000000000002",
              "displayName": "Steam",
              "bundleIdentifier": "com.valvesoftware.steam",
              "appPath": "/Applications/Steam.app",
              "keyCode": 1,
              "modifiers": 2048
            }
          ]
        }
        """
        try Data(versionTwoJSON.utf8).write(to: configURL)

        let store = ConfigStore(configURL: configURL)
        let loaded = store.load()

        XCTAssertEqual(loaded.version, AppConfig.currentVersion)
        XCTAssertEqual(loaded.bindings.map(\.bundleIdentifier), ["com.valvesoftware.steam"])
        XCTAssertEqual(loaded.modifierPreset, .option)
        XCTAssertEqual(loaded.pressAgainAction, .hide)

        let persisted = try JSONDecoder().decode(AppConfig.self, from: Data(contentsOf: configURL))
        XCTAssertEqual(persisted.version, AppConfig.currentVersion, "migrated config was not written back")
    }

    func testVersionOneConfigAddsNewDefaultsWithoutOverwritingCustomBindings() {
        let customMailBinding = AppBinding(
            displayName: "Custom Mail",
            bundleIdentifier: "com.example.custom-mail",
            appPath: "/Applications/Custom Mail.app",
            keyCode: KeyCodes.e
        )
        let legacyCodexBinding = AppBinding(
            displayName: "Codex",
            bundleIdentifier: "com.openai.codex",
            appPath: "/Applications/Codex.app",
            keyCode: KeyCodes.c
        )
        let legacy = AppConfig(
            version: 1,
            hotkeysEnabled: true,
            bindings: [customMailBinding, legacyCodexBinding]
        )

        let migrated = legacy.migratedToCurrentVersion()

        XCTAssertEqual(migrated.version, AppConfig.currentVersion)
        XCTAssertTrue(migrated.bindings.contains(customMailBinding), "migration overwrote a custom binding")
        XCTAssertFalse(migrated.bindings.contains { $0.bundleIdentifier == "com.apple.mail" })
        XCTAssertTrue(migrated.bindings.contains {
            $0.displayName == "ChatGPT" && $0.appPath == "/Applications/ChatGPT.app" && $0.keyCode == KeyCodes.c
        })
        XCTAssertTrue(migrated.bindings.contains { $0.bundleIdentifier == "com.apple.Music" && $0.keyCode == KeyCodes.m })
        XCTAssertTrue(migrated.bindings.contains { $0.bundleIdentifier == "com.google.Chrome" && $0.keyCode == KeyCodes.b })
    }

    func testCorruptConfigIsBackedUpInsteadOfOverwritten() throws {
        let garbage = Data("{ not json".utf8)
        try garbage.write(to: configURL)

        let store = ConfigStore(configURL: configURL)
        let loaded = store.load()

        XCTAssertEqual(loaded.bindings.map(\.bundleIdentifier), AppConfig.defaults().bindings.map(\.bundleIdentifier))
        guard case .corrupted(let backupURL?) = store.lastLoadIssue else {
            return XCTFail("expected a corrupted-config issue with a backup, got \(String(describing: store.lastLoadIssue))")
        }
        XCTAssertEqual(try Data(contentsOf: backupURL), garbage, "backup does not hold the original bytes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: configURL.path))

        try store.save(loaded)
        XCTAssertEqual(try Data(contentsOf: backupURL), garbage, "saving defaults touched the backup")
    }
}
