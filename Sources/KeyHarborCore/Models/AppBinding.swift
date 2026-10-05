import Carbon
import Foundation

struct AppBinding: Identifiable, Codable, Equatable {
    var id: UUID
    var displayName: String
    var bundleIdentifier: String
    var appPath: String
    var keyCode: UInt32
    var modifiers: UInt32

    init(
        id: UUID = UUID(),
        displayName: String,
        bundleIdentifier: String,
        appPath: String,
        keyCode: UInt32,
        modifiers: UInt32 = UInt32(optionKey)
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.appPath = appPath
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    var shortcut: HotKeyShortcut {
        HotKeyShortcut(keyCode: keyCode, modifiers: modifiers)
    }
}

/// The modifier combination shared by every app binding and the desktop shortcut.
enum ShortcutModifierPreset: String, Codable, CaseIterable {
    case option
    case controlOption
    case controlOptionCommand
    case hyper

    var modifiers: UInt32 {
        switch self {
        case .option:
            return UInt32(optionKey)
        case .controlOption:
            return UInt32(controlKey) | UInt32(optionKey)
        case .controlOptionCommand:
            return UInt32(controlKey) | UInt32(optionKey) | UInt32(cmdKey)
        case .hyper:
            return UInt32(controlKey) | UInt32(optionKey) | UInt32(shiftKey) | UInt32(cmdKey)
        }
    }

    var menuTitle: String {
        switch self {
        case .option:
            return "⌥ Option（默认）"
        case .controlOption:
            return "⌃⌥ Control + Option"
        case .controlOptionCommand:
            return "⌃⌥⌘ Control + Option + Command"
        case .hyper:
            return "⌃⌥⇧⌘ Hyper"
        }
    }
}

/// What happens when the shortcut of an app that is already frontmost is pressed again.
enum PressAgainAction: String, Codable, CaseIterable {
    case hide
    case closeWindow

    var menuTitle: String {
        switch self {
        case .hide:
            return "隐藏 App"
        case .closeWindow:
            return "关闭前台窗口（需辅助功能权限）"
        }
    }
}

struct AppConfig: Codable, Equatable {
    var version: Int
    var hotkeysEnabled: Bool
    var modifierPreset: ShortcutModifierPreset
    var pressAgainAction: PressAgainAction
    var bindings: [AppBinding]

    init(
        version: Int,
        hotkeysEnabled: Bool,
        modifierPreset: ShortcutModifierPreset = .option,
        pressAgainAction: PressAgainAction = .hide,
        bindings: [AppBinding]
    ) {
        self.version = version
        self.hotkeysEnabled = hotkeysEnabled
        self.modifierPreset = modifierPreset
        self.pressAgainAction = pressAgainAction
        self.bindings = bindings
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case hotkeysEnabled
        case modifierPreset
        case pressAgainAction
        case bindings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        hotkeysEnabled = try container.decodeIfPresent(Bool.self, forKey: .hotkeysEnabled) ?? true
        modifierPreset = (try? container.decodeIfPresent(ShortcutModifierPreset.self, forKey: .modifierPreset)) ?? .option
        pressAgainAction = (try? container.decodeIfPresent(PressAgainAction.self, forKey: .pressAgainAction)) ?? .hide
        bindings = try container.decode([AppBinding].self, forKey: .bindings)
    }
}

extension AppConfig {
    static let currentVersion = 3

    private static var defaultBindings: [AppBinding] {
        [
            AppBinding(
                displayName: "WeChat",
                bundleIdentifier: "com.tencent.xinWeChat",
                appPath: "/Applications/WeChat.app",
                keyCode: KeyCodes.w
            ),
            AppBinding(
                displayName: "ChatGPT",
                bundleIdentifier: "com.openai.codex",
                appPath: "/Applications/ChatGPT.app",
                keyCode: KeyCodes.c
            ),
            AppBinding(
                displayName: "Mail",
                bundleIdentifier: "com.apple.mail",
                appPath: "/System/Applications/Mail.app",
                keyCode: KeyCodes.e
            ),
            AppBinding(
                displayName: "Music",
                bundleIdentifier: "com.apple.Music",
                appPath: "/System/Applications/Music.app",
                keyCode: KeyCodes.m
            ),
            AppBinding(
                displayName: "Google Chrome",
                bundleIdentifier: "com.google.Chrome",
                appPath: "/Applications/Google Chrome.app",
                keyCode: KeyCodes.b
            )
        ]
    }

    static func defaults() -> AppConfig {
        AppConfig(
            version: currentVersion,
            hotkeysEnabled: true,
            bindings: defaultBindings
        )
    }

    func migratedToCurrentVersion() -> AppConfig {
        guard version < Self.currentVersion else { return self }

        var migrated = self

        if version < 2 {
            if let chatGPTIndex = migrated.bindings.firstIndex(where: {
                $0.bundleIdentifier == "com.openai.codex"
            }) {
                migrated.bindings[chatGPTIndex].displayName = "ChatGPT"
                migrated.bindings[chatGPTIndex].appPath = "/Applications/ChatGPT.app"
            }

            for defaultBinding in Self.defaultBindings {
                let keyIsAlreadyBound = migrated.bindings.contains {
                    $0.keyCode == defaultBinding.keyCode && $0.modifiers == defaultBinding.modifiers
                }
                let appIsAlreadyBound = migrated.bindings.contains {
                    $0.bundleIdentifier == defaultBinding.bundleIdentifier
                }

                if !keyIsAlreadyBound && !appIsAlreadyBound {
                    migrated.bindings.append(defaultBinding)
                }
            }
        }

        // Version 3 adds `modifierPreset` and `pressAgainAction`; decoding already
        // filled in their defaults (Option, hide), so only the version changes.
        migrated.version = Self.currentVersion
        return migrated
    }
}
