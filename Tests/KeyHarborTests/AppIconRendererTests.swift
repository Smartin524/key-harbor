import AppKit
import XCTest
@testable import KeyHarborCore

final class AppIconRendererTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    /// A minimal launcher-style bundle with a classic `.icns` and no asset-catalog icon.
    private func makeLauncherBundle() throws -> URL {
        let appURL = temporaryDirectory.appendingPathComponent("Launcher.app", isDirectory: true)
        let resources = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

        let info: NSDictionary = [
            "CFBundleIdentifier": "local.example.launcher",
            "CFBundleIconFile": "Launcher.icns"
        ]
        XCTAssertTrue(info.write(to: appURL.appendingPathComponent("Contents/Info.plist"), atomically: true))

        let repoIcon = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Assets/AppIcon.icns")
        try FileManager.default.copyItem(at: repoIcon, to: resources.appendingPathComponent("Launcher.icns"))
        return appURL
    }

    private func launcherBinding(path: String) -> AppBinding {
        AppBinding(
            displayName: "Launcher",
            bundleIdentifier: "local.example.launcher",
            appPath: path,
            keyCode: KeyCodes.j
        )
    }

    func testLauncherIconIsReadFromBundleAndPinned() throws {
        let appURL = try makeLauncherBundle()
        let pinnedDirectory = temporaryDirectory.appendingPathComponent("icons")
        let renderer = AppIconRenderer(locator: AppLocator(), pinnedDirectory: pinnedDirectory)

        let result = renderer.resolveIcon(for: launcherBinding(path: appURL.path), appearanceName: .darkAqua)

        XCTAssertEqual(result.source, .bundleIconFile)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: pinnedDirectory.appendingPathComponent("local.example.launcher-dark.png").path
        ))
    }

    func testMovedLauncherIsFoundByBundleIdentifier() throws {
        let appURL = try makeLauncherBundle()
        let locator = AppLocator(
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            urlForBundleIdentifier: { $0 == "local.example.launcher" ? appURL : nil }
        )
        let renderer = AppIconRenderer(locator: locator, pinnedDirectory: temporaryDirectory.appendingPathComponent("icons"))

        let result = renderer.resolveIcon(for: launcherBinding(path: "/Old/Place/Launcher.app"), appearanceName: .aqua)

        XCTAssertEqual(result.source, .bundleIconFile)
    }

    func testMissingAppFallsBackToPinnedIconInsteadOfPlaceholder() throws {
        let appURL = try makeLauncherBundle()
        let pinnedDirectory = temporaryDirectory.appendingPathComponent("icons")
        _ = AppIconRenderer(locator: AppLocator(), pinnedDirectory: pinnedDirectory)
            .resolveIcon(for: launcherBinding(path: appURL.path), appearanceName: .darkAqua)
        try FileManager.default.removeItem(at: appURL)

        let unreachable = AppLocator(fileExists: { _ in false }, urlForBundleIdentifier: { _ in nil })
        let renderer = AppIconRenderer(locator: unreachable, pinnedDirectory: pinnedDirectory)
        let binding = launcherBinding(path: appURL.path)

        XCTAssertEqual(renderer.resolveIcon(for: binding, appearanceName: .darkAqua).source, .pinned)
        XCTAssertEqual(renderer.resolveIcon(for: binding, appearanceName: .aqua).source, .placeholder,
                       "no light-mode copy was ever pinned")
    }

    func testAssetCatalogAppsKeepSystemIcon() throws {
        let appURL = try makeLauncherBundle()
        let info: NSDictionary = [
            "CFBundleIdentifier": "local.example.launcher",
            "CFBundleIconFile": "Launcher.icns",
            "CFBundleIconName": "AppIcon"
        ]
        XCTAssertTrue(info.write(to: appURL.appendingPathComponent("Contents/Info.plist"), atomically: true))

        XCTAssertNil(AppIconRenderer.bundleIconFileURL(forAppAt: appURL))
    }
}
