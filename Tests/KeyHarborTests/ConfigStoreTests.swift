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
