import AppKit
import Carbon

/// Key cap labels for the user's current keyboard layout, so AZERTY, Dvorak and
/// other layouts show the characters printed on their keys instead of ANSI QWERTY.
final class KeyLabelStore: ObservableObject {
    static let shared = KeyLabelStore()

    @Published private(set) var labels: [UInt32: String] = [:]
    private var inputSourceObserver: NSObjectProtocol?

    init() {
        refresh()
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit {
        if let inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(inputSourceObserver)
        }
    }

    func label(for keyCode: UInt32) -> String {
        labels[keyCode] ?? KeyboardLayout.label(for: keyCode)
    }

    func refresh() {
        var newLabels: [UInt32: String] = [:]
        for keyCode in KeyboardLayout.characterKeyCodes {
            if let label = Self.translate(keyCode) {
                newLabels[keyCode] = label
            }
        }
        if newLabels != labels {
            labels = newLabels
        }
    }

    private static func translate(_ keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }

        let layoutData = Unmanaged<CFData>.fromOpaque(layoutPointer).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }

        var deadKeyState: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            UCKeyTranslate(
                layout,
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
        }

        guard status == noErr, length > 0 else { return nil }
        let label = String(utf16CodeUnits: characters, count: length)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return label.isEmpty ? nil : label.uppercased()
    }
}
