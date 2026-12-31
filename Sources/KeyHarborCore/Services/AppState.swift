import AppKit
import Combine
import Carbon
import Foundation

final class AppState: ObservableObject {
    @Published private(set) var bindings: [AppBinding]
    @Published private(set) var isHotkeysEnabled: Bool
    @Published private(set) var modifierPreset: ShortcutModifierPreset
    @Published private(set) var pressAgainAction: PressAgainAction
    @Published private(set) var failedKeyCodes: Set<UInt32> = []
    @Published private(set) var isLaunchAtLoginEnabled = false
    @Published private(set) var launchAtLoginNeedsApproval = false
    @Published private(set) var isAccessibilityTrusted = false
    @Published var selectedKeyCode: UInt32?
    @Published var statusMessage: String?
    var onShowPanel: (() -> Void)?

    /// True when no config existed on disk, i.e. the very first run.
    let isFirstLaunch: Bool

    let panelShortcut = HotKeyShortcut(
        keyCode: KeyCodes.z,
        modifiers: UInt32(optionKey) | UInt32(shiftKey)
    )

    /// Shortcuts already taken by other tools on this Mac. They can't be bound and
    /// are shown greyed out on the keyboard.
    static let blockedShortcuts: Set<HotKeyShortcut> = [
        HotKeyShortcut(keyCode: KeyCodes.z, modifiers: UInt32(optionKey)),
        HotKeyShortcut(keyCode: KeyCodes.t, modifiers: UInt32(optionKey))
    ]

    private let store: ConfigStore
    private let switcher: ApplicationSwitching
    private let desktopPresenter: DesktopPresenting
    private let launchAtLoginService: LaunchAtLoginControlling
    private let hotKeyRegistrar: HotKeyRegistering
    private let appLocator: AppLocator
    private let isAccessibilityTrustedProvider: () -> Bool

    init(
        store: ConfigStore = ConfigStore(),
        switcher: ApplicationSwitching? = nil,
        desktopPresenter: DesktopPresenting? = nil,
        launchAtLoginService: LaunchAtLoginControlling = LaunchAtLoginService(),
        hotKeyRegistrar: HotKeyRegistering? = nil,
        appLocator: AppLocator = AppLocator(),
        isAccessibilityTrusted: @escaping () -> Bool = { AccessibilityPermission.isTrusted }
    ) {
        let switcher = switcher ?? ApplicationSwitcher()
        self.store = store
        self.switcher = switcher
        self.desktopPresenter = desktopPresenter ?? DesktopPresenter(applicationSwitcher: switcher)
        self.launchAtLoginService = launchAtLoginService
        self.hotKeyRegistrar = hotKeyRegistrar ?? HotKeyManager()
        self.appLocator = appLocator
        self.isAccessibilityTrustedProvider = isAccessibilityTrusted

        let config = store.load()
        self.bindings = config.bindings
        self.isHotkeysEnabled = config.hotkeysEnabled
        self.modifierPreset = config.modifierPreset
        self.pressAgainAction = config.pressAgainAction
        self.isFirstLaunch = !store.configExistedAtLastLoad
        self.selectedKeyCode = KeyCodes.w

        // Persist the first run even when the user only enables the system login item.
        // Keep isFirstLaunch true for this launch, but not for the next login launch.
        if isFirstLaunch {
            do {
                try store.save(config)
            } catch {
                statusMessage = "保存初始配置失败：\(error.localizedDescription)"
            }
        }

        if case .corrupted(let backupURL) = store.lastLoadIssue {
            statusMessage = backupURL == nil
                ? "配置文件无法读取，已恢复默认"
                : "配置文件损坏，已备份并恢复默认"
        }

        self.hotKeyRegistrar.onAction = { [weak self] action in
            DispatchQueue.main.async {
                self?.handleHotKey(action)
            }
        }
        refreshSystemStatus()
    }

    // MARK: - Derived shortcuts

    var appModifiers: UInt32 {
        modifierPreset.modifiers
    }

    var desktopShortcut: HotKeyShortcut {
        HotKeyShortcut(keyCode: KeyCodes.space, modifiers: appModifiers)
    }

    var canConfigureLaunchAtLogin: Bool {
        launchAtLoginService.canRegisterCurrentApp
    }

    // MARK: - Hotkey registration

    func registerHotkeys() {
        var requests = [HotKeyRequest(shortcut: panelShortcut, action: .showPanel)]

        if isHotkeysEnabled {
            let desktopShortcut = desktopShortcut
            requests.append(HotKeyRequest(shortcut: desktopShortcut, action: .toggleDesktop))
            for binding in bindings where binding.shortcut != desktopShortcut
                && binding.shortcut != panelShortcut
                && !Self.blockedShortcuts.contains(binding.shortcut) {
                requests.append(HotKeyRequest(shortcut: binding.shortcut, action: .appBinding(binding.id)))
            }
        }

        let failed = hotKeyRegistrar.register(requests)
        let newFailedKeyCodes = Set(failed.map(\.shortcut.keyCode))
        if let firstFailure = failed.first, newFailedKeyCodes != failedKeyCodes {
            let label = ModifierFormatter.shortcutLabel(
                keyCode: firstFailure.shortcut.keyCode,
                modifiers: firstFailure.shortcut.modifiers
            )
            statusMessage = failed.count == 1
                ? "\(label) 注册失败，可能被其他 App 占用"
                : "\(label) 等 \(failed.count) 个快捷键注册失败"
        }
        failedKeyCodes = newFailedKeyCodes
    }

    func unregisterHotkeys() {
        hotKeyRegistrar.unregisterAll()
    }

    // MARK: - Settings

    func setHotkeysEnabled(_ enabled: Bool) {
        guard enabled != isHotkeysEnabled else { return }
        var config = currentConfig
        config.hotkeysEnabled = enabled
        commit(config, successMessage: enabled ? "切换快捷键已启用" : "切换快捷键已暂停")
    }

    func setModifierPreset(_ preset: ShortcutModifierPreset) {
        guard preset != modifierPreset else { return }
        let newDesktopShortcut = HotKeyShortcut(keyCode: KeyCodes.space, modifiers: preset.modifiers)
        var shortcuts = Set<HotKeyShortcut>()
        for binding in bindings {
            let shortcut = HotKeyShortcut(keyCode: binding.keyCode, modifiers: preset.modifiers)
            if shortcut == newDesktopShortcut || shortcut == panelShortcut {
                statusMessage = "无法更改：\(shortcutLabel(shortcut)) 是保留快捷键"
                return
            }
            if Self.blockedShortcuts.contains(shortcut) {
                statusMessage = "无法更改：\(shortcutLabel(shortcut)) 已被其他快捷键占用"
                return
            }
            guard shortcuts.insert(shortcut).inserted else {
                statusMessage = "无法更改：\(shortcutLabel(shortcut)) 会重复，请先清除其中一个绑定"
                return
            }
        }
        var config = currentConfig
        config.modifierPreset = preset
        config.bindings = bindings.map { binding in
            var binding = binding
            binding.modifiers = preset.modifiers
            return binding
        }
        commit(config, successMessage: "修饰键已改为 \(ModifierFormatter.label(for: preset.modifiers))")
    }

    func setPressAgainAction(_ action: PressAgainAction) {
        guard action != pressAgainAction else { return }
        var config = currentConfig
        config.pressAgainAction = action
        let message = action == .closeWindow && !isAccessibilityTrusted
            ? "需要先授权辅助功能，否则仍会隐藏"
            : "已更新再次按下的行为"
        commit(config, successMessage: message)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard canConfigureLaunchAtLogin else {
            statusMessage = "请先安装到“应用程序”文件夹"
            return
        }

        do {
            try launchAtLoginService.setEnabled(enabled)
            refreshSystemStatus()
            if enabled && launchAtLoginNeedsApproval {
                statusMessage = "请在系统设置中允许开机启动"
                launchAtLoginService.openSystemSettings()
            } else {
                statusMessage = enabled ? "已开启开机启动" : "已关闭开机启动"
            }
        } catch {
            refreshSystemStatus()
            statusMessage = "开机启动设置失败"
        }
    }

    static let defaultLaunchAtLoginKey = "didApplyDefaultLaunchAtLogin"

    /// Turns launch-at-login on the first time an installed copy runs. Applied only
    /// once, so switching it off in the panel stays off.
    func applyDefaultLaunchAtLogin(defaults: UserDefaults = .standard) {
        guard canConfigureLaunchAtLogin, !defaults.bool(forKey: Self.defaultLaunchAtLoginKey) else { return }
        if !isLaunchAtLoginEnabled {
            do {
                try launchAtLoginService.setEnabled(true)
            } catch {
                statusMessage = "开机启动设置失败"
                return // Try again on the next launch.
            }
            refreshSystemStatus()
        }
        defaults.set(true, forKey: Self.defaultLaunchAtLoginKey)
    }

    func openLoginItemsSettings() {
        launchAtLoginService.openSystemSettings()
    }

    func requestAccessibilityPermission() {
        AccessibilityPermission.request()
        refreshSystemStatus()
    }

    func refreshSystemStatus() {
        isLaunchAtLoginEnabled = launchAtLoginService.isEnabled || launchAtLoginService.needsApproval
        launchAtLoginNeedsApproval = launchAtLoginService.needsApproval
        isAccessibilityTrusted = isAccessibilityTrustedProvider()
    }

    /// Points bindings whose app was moved at its new location, so icons and
    /// launches don't depend on the shortcut being pressed first.
    func refreshStaleAppPaths() {
        var updatedBindings = bindings
        for index in updatedBindings.indices {
            let binding = updatedBindings[index]
            guard let url = appLocator.resolve(binding), url.path != binding.appPath else { continue }
            updatedBindings[index].appPath = url.path
        }
        guard updatedBindings != bindings else { return }

        var config = currentConfig
        config.bindings = updatedBindings
        persistQuietly(config)
    }

    // MARK: - Bindings

    func binding(for keyCode: UInt32) -> AppBinding? {
        guard !isReservedShortcutKey(keyCode) else { return nil }
        return bindings.first { $0.keyCode == keyCode && $0.modifiers == appModifiers }
    }

    func select(keyCode: UInt32?) {
        selectedKeyCode = keyCode
        statusMessage = nil
    }

    @discardableResult
    func saveBinding(_ binding: AppBinding) -> Bool {
        if binding.shortcut == panelShortcut {
            statusMessage = "\(shortcutLabel(panelShortcut)) 已用于打开快捷虾面板"
            return false
        }

        if binding.shortcut == desktopShortcut {
            statusMessage = "\(shortcutLabel(desktopShortcut)) 已用于显示/返回桌面"
            return false
        }

        if Self.blockedShortcuts.contains(binding.shortcut) {
            statusMessage = "\(shortcutLabel(binding.shortcut)) 已被其他快捷键占用"
            return false
        }

        if hasDuplicateShortcut(binding.shortcut, excluding: binding.id) {
            statusMessage = "这个快捷键已经被其他应用使用了"
            return false
        }

        var updatedBindings = bindings
        if let index = updatedBindings.firstIndex(where: { $0.id == binding.id }) {
            updatedBindings[index] = binding
        } else if let index = updatedBindings.firstIndex(where: { $0.shortcut == binding.shortcut }) {
            updatedBindings[index] = binding
        } else {
            updatedBindings.append(binding)
        }

        var config = currentConfig
        config.bindings = updatedBindings
        return commit(config, successMessage: "已保存绑定")
    }

    func bindApplication(at url: URL, to keyCode: UInt32) {
        guard !isReservedShortcutKey(keyCode) else {
            statusMessage = isBlockedShortcutKey(keyCode)
                ? "\(shortcutLabel(HotKeyShortcut(keyCode: keyCode, modifiers: appModifiers))) 已被其他快捷键占用"
                : isPanelShortcutKey(keyCode)
                ? "\(shortcutLabel(panelShortcut)) 已用于打开快捷虾面板"
                : "\(shortcutLabel(desktopShortcut)) 已用于显示/返回桌面"
            return
        }

        guard let bundle = Bundle(url: url),
              let bundleIdentifier = bundle.bundleIdentifier else {
            statusMessage = "这个 App 无法读取 Bundle ID"
            return
        }

        let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let existingID = binding(for: keyCode)?.id ?? UUID()
        let binding = AppBinding(
            id: existingID,
            displayName: displayName,
            bundleIdentifier: bundleIdentifier,
            appPath: url.path,
            keyCode: keyCode,
            modifiers: appModifiers
        )

        saveBinding(binding)
    }

    func clearBinding(for keyCode: UInt32) {
        let updatedBindings = bindings.filter { !($0.keyCode == keyCode && $0.modifiers == appModifiers) }
        guard updatedBindings.count != bindings.count else {
            statusMessage = "当前按键没有绑定"
            return
        }

        var config = currentConfig
        config.bindings = updatedBindings
        commit(config, successMessage: "已清除绑定")
    }

    func isDesktopShortcutKey(_ keyCode: UInt32?) -> Bool {
        keyCode == desktopShortcut.keyCode
    }

    func isPanelShortcutKey(_ keyCode: UInt32?) -> Bool {
        keyCode == panelShortcut.keyCode
    }

    /// Whether the current modifier plus this key is one of `blockedShortcuts`.
    func isBlockedShortcutKey(_ keyCode: UInt32?) -> Bool {
        guard let keyCode else { return false }
        return Self.blockedShortcuts.contains(HotKeyShortcut(keyCode: keyCode, modifiers: appModifiers))
    }

    func isReservedShortcutKey(_ keyCode: UInt32?) -> Bool {
        isBlockedShortcutKey(keyCode) || isPanelShortcutKey(keyCode) || isDesktopShortcutKey(keyCode)
    }

    func shortcutModifiers(for keyCode: UInt32) -> UInt32 {
        if isBlockedShortcutKey(keyCode) { return appModifiers }
        return isPanelShortcutKey(keyCode) ? panelShortcut.modifiers : appModifiers
    }

    // MARK: - Hotkey handling

    func handleHotKey(_ action: HotKeyAction) {
        switch action {
        case .toggleDesktop:
            guard isHotkeysEnabled else { return }
            desktopPresenter.toggleDesktop()
        case .showPanel:
            switcher.cancelPendingActivation()
            onShowPanel?()
        case .appBinding(let bindingID):
            openBinding(bindingID)
        }
    }

    private func openBinding(_ bindingID: UUID) {
        guard isHotkeysEnabled,
              let index = bindings.firstIndex(where: { $0.id == bindingID }) else {
            return
        }

        var binding = bindings[index]
        guard let url = appLocator.resolve(binding) else {
            NSSound.beep()
            statusMessage = "找不到 \(binding.displayName)"
            return
        }

        if url.path != binding.appPath {
            binding.appPath = url.path
            var updatedBindings = bindings
            updatedBindings[index] = binding
            var config = currentConfig
            config.bindings = updatedBindings
            persistQuietly(config)
        }

        switcher.openOrActivate(binding, at: url, pressAgainAction: pressAgainAction)
    }

    // MARK: - Persistence

    private var currentConfig: AppConfig {
        AppConfig(
            hotkeysEnabled: isHotkeysEnabled,
            modifierPreset: modifierPreset,
            pressAgainAction: pressAgainAction,
            bindings: bindings
        )
    }

    private func shortcutLabel(_ shortcut: HotKeyShortcut) -> String {
        ModifierFormatter.shortcutLabel(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
    }

    private func hasDuplicateShortcut(_ shortcut: HotKeyShortcut, excluding id: UUID) -> Bool {
        bindings.contains { $0.id != id && $0.shortcut == shortcut }
    }

    private func apply(_ config: AppConfig) {
        bindings = config.bindings
        isHotkeysEnabled = config.hotkeysEnabled
        modifierPreset = config.modifierPreset
        pressAgainAction = config.pressAgainAction
    }

    /// Saves without touching hotkey registrations or the status line.
    private func persistQuietly(_ config: AppConfig) {
        do {
            try store.save(config)
            apply(config)
        } catch {
            NSLog("keyharbor failed to persist config: %@", error.localizedDescription)
        }
    }

    @discardableResult
    private func commit(_ config: AppConfig, successMessage: String?) -> Bool {
        do {
            try store.save(config)
            apply(config)
            statusMessage = successMessage
            registerHotkeys()
            return true
        } catch {
            statusMessage = "保存配置失败：\(error.localizedDescription)"
            return false
        }
    }
}
