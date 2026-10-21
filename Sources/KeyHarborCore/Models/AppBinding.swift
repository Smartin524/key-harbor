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
    var hotkeysEnabled: Bool
    var modifierPreset: ShortcutModifierPreset = .option
    var pressAgainAction: PressAgainAction = .hide
    var bindings: [AppBinding]
}

extension AppConfig {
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
            hotkeysEnabled: true,
            bindings: defaultBindings
        )
    }
}
