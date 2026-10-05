import AppKit
import Carbon
import Foundation

enum HotKeyAction: Equatable {
    case appBinding(UUID)
    case toggleDesktop
    case showPanel
}

struct HotKeyShortcut: Hashable {
    let keyCode: UInt32
    let modifiers: UInt32
}

struct HotKeyRequest: Equatable {
    let shortcut: HotKeyShortcut
    let action: HotKeyAction
}

protocol HotKeyRegistering: AnyObject {
    var onAction: ((HotKeyAction) -> Void)? { get set }

    /// Replaces all registered hotkeys and returns the requests the system refused
    /// (typically because another app already owns the shortcut).
    @discardableResult
    func register(_ requests: [HotKeyRequest]) -> [HotKeyRequest]
    func unregisterAll()
}

final class HotKeyManager: HotKeyRegistering {
    private struct RegisteredHotKey {
        let action: HotKeyAction
        let reference: EventHotKeyRef
    }

    var onAction: ((HotKeyAction) -> Void)?

    private var registeredHotKeys: [UInt32: RegisteredHotKey] = [:]
    private var eventHandler: EventHandlerRef?
    private var nextHotKeyID: UInt32 = 1
    private let signature = HotKeyManager.fourCharacterCode("KHBR")

    init() {
        installEventHandler()
    }

    deinit {
        unregisterAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    @discardableResult
    func register(_ requests: [HotKeyRequest]) -> [HotKeyRequest] {
        unregisterAll()
        return requests.filter { !register(keyCode: $0.shortcut.keyCode, modifiers: $0.shortcut.modifiers, action: $0.action) }
    }

    func unregisterAll() {
        for hotKey in registeredHotKeys.values {
            UnregisterEventHotKey(hotKey.reference)
        }
        registeredHotKeys.removeAll()
        nextHotKeyID = 1
    }

    private func register(keyCode: UInt32, modifiers: UInt32, action: HotKeyAction) -> Bool {
        let hotKeyIDValue = nextHotKeyID
        nextHotKeyID += 1

        var hotKeyReference: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: hotKeyIDValue)
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyReference
        )

        guard status == noErr, let hotKeyReference else {
            NSLog("keyharbor failed to register hotkey action=%@ keyCode=%u modifiers=%u status=%d", String(describing: action), keyCode, modifiers, status)
            return false
        }

        registeredHotKeys[hotKeyIDValue] = RegisteredHotKey(
            action: action,
            reference: hotKeyReference
        )
        return true
    }

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let pointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData else { return noErr }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                manager.handleHotKeyEvent(event)
                return noErr
            },
            1,
            &eventType,
            pointer,
            &eventHandler
        )
    }

    private func handleHotKeyEvent(_ event: EventRef?) {
        guard let event else { return }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )

        guard status == noErr,
              hotKeyID.signature == signature,
              let hotKey = registeredHotKeys[hotKeyID.id] else {
            return
        }

        onAction?(hotKey.action)
    }

    private static func fourCharacterCode(_ string: String) -> OSType {
        var result: UInt32 = 0
        for scalar in string.utf16.prefix(4) {
            result = (result << 8) + UInt32(scalar)
        }
        return result
    }
}
