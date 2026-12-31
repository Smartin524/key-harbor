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
    var pendingActivationCancellations = 0

    func openOrActivate(_ binding: AppBinding, at url: URL, pressAgainAction: PressAgainAction) {
        opened.append((binding, url, pressAgainAction))
    }

    func activate(_ runningApp: NSRunningApplication) {}
    func cancelPendingActivation() { pendingActivationCancellations += 1 }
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
        try store.save(AppConfig(hotkeysEnabled: hotkeysEnabled, bindings: bindings))
        return (loadState(from: store, locator: locator), store)
    }

    private func loadState(
        from store: ConfigStore,
        locator: AppLocator = AppLocator(fileExists: { _ in true }, urlForBundleIdentifier: { _ in nil })
    ) -> AppState {
        AppState(
            store: store,
            switcher: switcher,
            desktopPresenter: desktop,
            launchAtLoginService: launchAtLogin,
            hotKeyRegistrar: registrar,
            appLocator: locator,
            isAccessibilityTrusted: { false }
        )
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

    func testDefaultLaunchAtLoginAppliesOnceAndRespectsOptOut() throws {
        let suite = "KeyHarborTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (state, _) = try makeState(bindings: [])

        state.applyDefaultLaunchAtLogin(defaults: defaults)
        XCTAssertEqual(launchAtLogin.setCalls, [true])
        XCTAssertTrue(state.isLaunchAtLoginEnabled)

        state.setLaunchAtLogin(false)
        state.applyDefaultLaunchAtLogin(defaults: defaults)
        XCTAssertEqual(launchAtLogin.setCalls, [true, false])
    }

    func testDefaultLaunchAtLoginWaitsUntilInstalled() throws {
        let suite = "KeyHarborTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        launchAtLogin.canRegisterCurrentApp = false
        let (state, _) = try makeState(bindings: [])

        state.applyDefaultLaunchAtLogin(defaults: defaults)
        XCTAssertTrue(launchAtLogin.setCalls.isEmpty)
        XCTAssertFalse(defaults.bool(forKey: AppState.defaultLaunchAtLoginKey))
    }

    func testFirstRunPersistsBeforeOnlyEnablingLoginItem() throws {
        let store = ConfigStore(configURL: temporaryDirectory.appendingPathComponent("config.json"))
        let first = loadState(from: store)
        XCTAssertTrue(first.isFirstLaunch)
        XCTAssertTrue(launchAtLogin.setCalls.isEmpty)
        first.setLaunchAtLogin(true)

        let next = loadState(from: store)
        XCTAssertFalse(next.isFirstLaunch, "A login launch must not be treated as another first run")
        XCTAssertEqual(next.bindings, first.bindings, "Saving the first run must preserve the same default binding IDs")
        XCTAssertEqual(launchAtLogin.setCalls, [true])
    }

    func testFirstRunSaveFailureRemainsVisibleAndDoesNotRegisterHotkeys() throws {
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        let blocker = temporaryDirectory.appendingPathComponent("not-a-directory")
        try Data("occupied".utf8).write(to: blocker)
        let store = ConfigStore(configURL: blocker.appendingPathComponent("config.json"))

        let state = loadState(from: store)

        XCTAssertTrue(state.isFirstLaunch)
        XCTAssertTrue(state.statusMessage?.hasPrefix("保存初始配置失败：") == true)
        state.refreshSystemStatus()
        XCTAssertTrue(state.statusMessage?.hasPrefix("保存初始配置失败：") == true)
        XCTAssertTrue(registrar.registered.isEmpty)
        XCTAssertEqual(try Data(contentsOf: blocker), Data("occupied".utf8))
    }

    func testCorruptConfigKeepsBackupAndRecoveryMessage() throws {
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        let configURL = temporaryDirectory.appendingPathComponent("config.json")
        let original = Data("{invalid".utf8)
        try original.write(to: configURL)
        let store = ConfigStore(configURL: configURL)

        let state = loadState(from: store)

        XCTAssertFalse(state.isFirstLaunch)
        XCTAssertEqual(state.statusMessage, "配置文件损坏，已备份并恢复默认")
        guard case .corrupted(let backupURL?) = store.lastLoadIssue else {
            return XCTFail("Expected an intact backup of the corrupt configuration")
        }
        XCTAssertEqual(try Data(contentsOf: backupURL), original)
    }

    func testPanelShortcutCancelsPendingActivationBeforeShowingEvenWhenPaused() throws {
        let (state, _) = try makeState(bindings: [], hotkeysEnabled: false)
        var shows = 0
        state.onShowPanel = { [self] in
            XCTAssertEqual(switcher.pendingActivationCancellations, 1)
            shows += 1
        }

        state.handleHotKey(.showPanel)

        XCTAssertEqual(shows, 1)
    }

    func testPausingKeepsOnlyThePanelShortcut() throws {
        let (state, store) = try makeState(bindings: [binding("Notes", key: KeyCodes.n)])
        state.registerHotkeys()
        XCTAssertEqual(registrar.registered.count, 3)

        state.setHotkeysEnabled(false)

        XCTAssertEqual(registrar.registered.map(\.action), [.showPanel])
        XCTAssertFalse(store.load().hotkeysEnabled)
    }

    func testRefreshStaleAppPathsFollowsMovedApps() throws {
        let movedURL = URL(fileURLWithPath: "/Users/me/Desktop/创意库/Jupyter Notebook.app")
        let locator = AppLocator(
            fileExists: { $0 == movedURL.path },
            urlForBundleIdentifier: { $0 == "com.example.jupyter" ? movedURL : nil }
        )
        let jupyter = binding("Jupyter", key: KeyCodes.j, path: "/Users/me/Desktop/网站/Jupyter Notebook.app")
        let notes = binding("Notes", key: KeyCodes.n)
        let (state, store) = try makeState(bindings: [jupyter, notes], locator: locator)

        state.refreshStaleAppPaths()

        XCTAssertEqual(state.bindings.first?.appPath, movedURL.path)
        XCTAssertEqual(state.bindings.last?.appPath, notes.appPath, "unresolvable apps keep their stored path")
        XCTAssertEqual(store.load().bindings.first?.appPath, movedURL.path)
    }

    func testOptionZAndOptionTAreBlocked() throws {
        let legacyT = binding("Legacy", key: KeyCodes.t)
        let (state, _) = try makeState(bindings: [legacyT])
        state.registerHotkeys()

        XCTAssertTrue(state.isBlockedShortcutKey(KeyCodes.z))
        XCTAssertTrue(state.isBlockedShortcutKey(KeyCodes.t))
        XCTAssertFalse(state.isBlockedShortcutKey(KeyCodes.n))
        XCTAssertTrue(state.isReservedShortcutKey(KeyCodes.t))
        XCTAssertNil(state.binding(for: KeyCodes.t))
        XCTAssertFalse(registrar.registered.contains { $0.action == .appBinding(legacyT.id) },
                       "a blocked binding was still registered")
        XCTAssertTrue(registrar.registered.contains { $0.action == .showPanel }, "⌥⇧Z panel shortcut must keep working")

        XCTAssertFalse(state.saveBinding(binding("New", key: KeyCodes.z)))
        XCTAssertEqual(state.shortcutModifiers(for: KeyCodes.z), UInt32(optionKey))
    }

    func testBlockOnlyAppliesToOptionModifier() throws {
        let (state, _) = try makeState(bindings: [])
        state.setModifierPreset(.controlOption)

        XCTAssertFalse(state.isBlockedShortcutKey(KeyCodes.t))
        XCTAssertTrue(state.saveBinding(AppBinding(
            displayName: "T App",
            bundleIdentifier: "com.example.t",
            appPath: "/Applications/T App.app",
            keyCode: KeyCodes.t,
            modifiers: ShortcutModifierPreset.controlOption.modifiers
        )))

        state.setModifierPreset(.option)
        XCTAssertEqual(state.modifierPreset, .controlOption, "switching back to ⌥ would land on blocked ⌥T")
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

    func testChangingModifierRejectsCollisionsWithoutChangingConfigOrRegistrations() throws {
        let notes = binding("Notes", key: KeyCodes.n)
        let other = AppBinding(
            displayName: "Other", bundleIdentifier: "com.example.other",
            appPath: "/Applications/Other.app", keyCode: KeyCodes.n,
            modifiers: ShortcutModifierPreset.hyper.modifiers
        )
        let (state, store) = try makeState(bindings: [notes, other])
        state.registerHotkeys()
        let originalConfig = store.load()
        let originalRegistrations = registrar.registered

        state.setModifierPreset(.controlOption)

        XCTAssertEqual(state.modifierPreset, .option)
        XCTAssertEqual(state.bindings, [notes, other])
        XCTAssertEqual(store.load(), originalConfig)
        XCTAssertEqual(registrar.registered, originalRegistrations)
        XCTAssertTrue(state.statusMessage?.contains("重复") == true)

        state.clearBinding(for: KeyCodes.n)
        state.setModifierPreset(.controlOption)
        XCTAssertEqual(state.modifierPreset, .controlOption)
        XCTAssertEqual(state.bindings.count, 1)
        XCTAssertEqual(state.bindings.first?.id, other.id)
        XCTAssertEqual(state.bindings.first?.modifiers, ShortcutModifierPreset.controlOption.modifiers)
    }

    func testChangingModifierRejectsNewDesktopShortcutCollision() throws {
        let alternateSpace = AppBinding(
            displayName: "Other", bundleIdentifier: "com.example.other",
            appPath: "/Applications/Other.app", keyCode: KeyCodes.space,
            modifiers: ShortcutModifierPreset.hyper.modifiers
        )
        let (state, store) = try makeState(bindings: [alternateSpace])
        state.registerHotkeys()
        let originalConfig = store.load()
        let originalRegistrations = registrar.registered
        XCTAssertTrue(originalRegistrations.contains { $0.action == .appBinding(alternateSpace.id) })

        state.setModifierPreset(.controlOption)

        XCTAssertEqual(state.modifierPreset, .option)
        XCTAssertEqual(state.bindings, [alternateSpace])
        XCTAssertEqual(store.load(), originalConfig)
        XCTAssertEqual(registrar.registered, originalRegistrations)
        XCTAssertTrue(state.statusMessage?.contains("保留快捷键") == true)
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
        XCTAssertTrue(state.beginShowingDesktop())
        XCTAssertFalse(state.shouldReset(afterActivatingDesktopContext: true))
        XCTAssertTrue(state.shouldReset(afterActivatingDesktopContext: false))
    }

    func testRestoreRules() {
        var state = DesktopToggleState()
        XCTAssertFalse(state.isShowingDesktop)
        XCTAssertTrue(state.beginShowingDesktop())
        XCTAssertTrue(state.isShowingDesktop)
        XCTAssertFalse(state.beginShowingDesktop(), "a repeat request must retain the original snapshot")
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
