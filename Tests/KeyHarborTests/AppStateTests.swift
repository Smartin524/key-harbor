import AppKit
import Carbon
import XCTest
@testable import KeyHarborCore

private final class FakeHotKeyRegistrar: HotKeyRegistering {
    var onAction: ((HotKeyAction) -> Void)?
    var registered: [HotKeyRequest] = []
    var shortcutsToReject: Set<HotKeyShortcut> = []

    func register(_ requests: [HotKeyRequest]) -> [HotKeyRequest] {
        registered = requests.filter { !shortcutsToReject.contains($0.shortcut) }
        return requests.filter { shortcutsToReject.contains($0.shortcut) }
    }

    func unregisterAll() {
        registered = []
    }
}

private final class FakeSwitcher: ApplicationSwitching {
    var opened: [(binding: AppBinding, url: URL, action: PressAgainAction)] = []

    func openOrActivate(_ binding: AppBinding, at url: URL, pressAgainAction: PressAgainAction) {
        opened.append((binding, url, pressAgainAction))
    }

    func activate(_ runningApp: NSRunningApplication) {}
}

private final class FakeDesktopPresenter: DesktopPresenting {
    var toggleCount = 0
    func toggleDesktop() { toggleCount += 1 }
}

private final class FakeLaunchAtLogin: LaunchAtLoginControlling {
    var canRegisterCurrentApp = true
    var isEnabled = false
    var needsApproval = false
    var setCalls: [Bool] = []

    func setEnabled(_ enabled: Bool) throws {
        setCalls.append(enabled)
        isEnabled = enabled
    }

    func openSystemSettings() {}
}

final class AppStateTests: XCTestCase {
    private var temporaryDirectory: URL!
    private var registrar: FakeHotKeyRegistrar!
    private var switcher: FakeSwitcher!
    private var desktop: FakeDesktopPresenter!
    private var launchAtLogin: FakeLaunchAtLogin!

    private let option = UInt32(optionKey)

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        registrar = FakeHotKeyRegistrar()
        switcher = FakeSwitcher()
        desktop = FakeDesktopPresenter()
        launchAtLogin = FakeLaunchAtLogin()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    private func makeState(
        bindings: [AppBinding],
        hotkeysEnabled: Bool = true,
        locator: AppLocator = AppLocator(fileExists: { _ in true }, urlForBundleIdentifier: { _ in nil })
    ) throws -> (AppState, ConfigStore) {
        let store = ConfigStore(configURL: temporaryDirectory.appendingPathComponent("config.json"))
        try store.save(AppConfig(version: AppConfig.currentVersion, hotkeysEnabled: hotkeysEnabled, bindings: bindings))
        let state = AppState(
            store: store,
            switcher: switcher,
            desktopPresenter: desktop,
            launchAtLoginService: launchAtLogin,
            hotKeyRegistrar: registrar,
            appLocator: locator,
            isAccessibilityTrusted: { false }
        )
        return (state, store)
    }

    private func binding(_ name: String, key: UInt32, path: String? = nil) -> AppBinding {
        AppBinding(
            displayName: name,
            bundleIdentifier: "com.example.\(name.lowercased())",
            appPath: path ?? "/Applications/\(name).app",
            keyCode: key
        )
    }

    func testDoesNotEnableLaunchAtLoginOnItsOwn() throws {
        let (state, _) = try makeState(bindings: [])
        state.registerHotkeys()
        XCTAssertTrue(launchAtLogin.setCalls.isEmpty)

        state.setLaunchAtLogin(true)
        XCTAssertEqual(launchAtLogin.setCalls, [true])
        XCTAssertTrue(state.isLaunchAtLoginEnabled)

        state.setLaunchAtLogin(false)
        XCTAssertFalse(state.isLaunchAtLoginEnabled)
    }

    func testPausingKeepsOnlyThePanelShortcut() throws {
        let (state, store) = try makeState(bindings: [binding("Notes", key: KeyCodes.n)])
        state.registerHotkeys()
        XCTAssertEqual(registrar.registered.count, 3)

        state.setHotkeysEnabled(false)

        XCTAssertEqual(registrar.registered.map(\.action), [.showPanel])
        XCTAssertFalse(store.load().hotkeysEnabled)
    }

    func testRejectsReservedAndDuplicateShortcuts() throws {
        let notes = binding("Notes", key: KeyCodes.n)
        let (state, _) = try makeState(bindings: [notes])

        XCTAssertFalse(state.saveBinding(binding("Space", key: KeyCodes.space)))
        XCTAssertFalse(state.saveBinding(AppBinding(
            displayName: "Panel",
            bundleIdentifier: "com.example.panel",
            appPath: "/Applications/Panel.app",
            keyCode: KeyCodes.z,
            modifiers: option | UInt32(shiftKey)
        )))
        XCTAssertFalse(state.saveBinding(binding("Other", key: KeyCodes.n)))
        XCTAssertEqual(state.bindings, [notes])
    }

    func testRegistrationFailuresAreSurfaced() throws {
        let (state, _) = try makeState(bindings: [binding("Notes", key: KeyCodes.n)])
        registrar.shortcutsToReject = [HotKeyShortcut(keyCode: KeyCodes.space, modifiers: option)]

        state.registerHotkeys()

        XCTAssertEqual(state.failedKeyCodes, [KeyCodes.space])
        XCTAssertNotNil(state.statusMessage)
    }

    func testChangingModifierPresetRebindsEverything() throws {
        let (state, store) = try makeState(bindings: [binding("Notes", key: KeyCodes.n)])

        state.setModifierPreset(.controlOption)

        let modifiers = ShortcutModifierPreset.controlOption.modifiers
        XCTAssertEqual(state.bindings.map(\.modifiers), [modifiers])
        XCTAssertEqual(state.binding(for: KeyCodes.n)?.displayName, "Notes")
        XCTAssertTrue(registrar.registered.contains(HotKeyRequest(
            shortcut: HotKeyShortcut(keyCode: KeyCodes.space, modifiers: modifiers),
            action: .toggleDesktop
        )))
        XCTAssertEqual(store.load().modifierPreset, .controlOption)
    }

    func testClearOnlyRemovesTheCurrentModifierBinding() throws {
        let other = AppBinding(
            displayName: "Other",
            bundleIdentifier: "com.example.other",
            appPath: "/Applications/Other.app",
            keyCode: KeyCodes.n,
            modifiers: ShortcutModifierPreset.hyper.modifiers
        )
        let (state, _) = try makeState(bindings: [binding("Notes", key: KeyCodes.n), other])

        state.clearBinding(for: KeyCodes.n)

        XCTAssertEqual(state.bindings, [other])
    }

    func testOpeningFallsBackToBundleIdentifierAndUpdatesPath() throws {
        let movedURL = URL(fileURLWithPath: "/Applications/Utilities/Notes.app")
        let locator = AppLocator(
            fileExists: { _ in false },
            urlForBundleIdentifier: { $0 == "com.example.notes" ? movedURL : nil }
        )
        let notes = binding("Notes", key: KeyCodes.n, path: "/Old/Notes.app")
        let (state, store) = try makeState(bindings: [notes], locator: locator)

        state.handleHotKey(.appBinding(notes.id))

        XCTAssertEqual(switcher.opened.count, 1)
        XCTAssertEqual(switcher.opened.first?.url, movedURL)
        XCTAssertEqual(switcher.opened.first?.action, .hide)
        XCTAssertEqual(state.bindings.first?.appPath, movedURL.path)
        XCTAssertEqual(store.load().bindings.first?.appPath, movedURL.path)
    }

    func testDefaultPressAgainActionIsHide() throws {
        let notes = binding("Notes", key: KeyCodes.n)
        let (state, _) = try makeState(bindings: [notes])

        state.handleHotKey(.appBinding(notes.id))
        XCTAssertEqual(switcher.opened.last?.action, .hide)

        state.setPressAgainAction(.closeWindow)
        state.handleHotKey(.appBinding(notes.id))
        XCTAssertEqual(switcher.opened.last?.action, .closeWindow)
    }

    func testPausedStateBlocksSwitchingAndDesktop() throws {
        let notes = binding("Notes", key: KeyCodes.n)
        let (state, _) = try makeState(bindings: [notes], hotkeysEnabled: false)

        state.handleHotKey(.appBinding(notes.id))
        state.handleHotKey(.toggleDesktop)

        XCTAssertTrue(switcher.opened.isEmpty)
        XCTAssertEqual(desktop.toggleCount, 0)
    }
}

final class DesktopToggleStateTests: XCTestCase {
    func testLeavingTheDesktopManuallyResetsState() {
        var state = DesktopToggleState()
        let start = Date()
        XCTAssertTrue(state.beginShowingDesktop(at: start))

        // Activations caused by our own hiding right after the request are ignored.
        XCTAssertFalse(state.shouldReset(afterActivatingFinderOrSelf: false, now: start.addingTimeInterval(0.1)))
        // Finder becoming active never counts as leaving.
        XCTAssertFalse(state.shouldReset(afterActivatingFinderOrSelf: true, now: start.addingTimeInterval(5)))
        // The user clicking into another app later does.
        XCTAssertTrue(state.shouldReset(afterActivatingFinderOrSelf: false, now: start.addingTimeInterval(5)))
    }

    func testRestoreRules() {
        var state = DesktopToggleState()
        let start = Date()
        XCTAssertFalse(state.shouldRestore(frontmostIsFinder: true, hasRestoreTarget: true, now: start))

        _ = state.beginShowingDesktop(at: start)
        XCTAssertTrue(state.shouldRestore(frontmostIsFinder: true, hasRestoreTarget: false, now: start.addingTimeInterval(10)))
        XCTAssertTrue(state.shouldRestore(frontmostIsFinder: false, hasRestoreTarget: true, now: start.addingTimeInterval(0.2)))
        XCTAssertFalse(state.shouldRestore(frontmostIsFinder: false, hasRestoreTarget: true, now: start.addingTimeInterval(1)))

        XCTAssertFalse(state.beginShowingDesktop(at: start), "a repeat request is not a fresh session")
        state.reset()
        XCTAssertFalse(state.isShowingDesktop)
    }
}

final class LaunchContextTests: XCTestCase {
    func testUptimeHeuristic() {
        XCTAssertTrue(LaunchContext.isLikelyLoginLaunch(event: nil, systemUptime: 30))
        XCTAssertFalse(LaunchContext.isLikelyLoginLaunch(event: nil, systemUptime: 3_600))
    }
}
