import AppKit
import Carbon
import SwiftUI
import UniformTypeIdentifiers

struct KeyboardSettingsView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        VStack(spacing: 14) {
            KeyboardView(appState: appState)

            GeometryReader { geometry in
                CompactActionBar(appState: appState)
                    .frame(width: KeyboardSizing.contentWidth(for: geometry.size.width))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 48)
        }
        .padding(.top, 8)
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .foregroundStyle(.primary)
        .background(Color.clear)
    }
}

private enum KeyboardSizing {
    static func unit(for width: CGFloat) -> CGFloat {
        let available = max(width, 320)
        return min(50, floor(available / CGFloat(KeyboardLayout.totalEffectiveWidth)))
    }

    static func spacing(for unit: CGFloat) -> CGFloat {
        unit * CGFloat(KeyboardLayout.gapUnit)
    }

    static func contentWidth(for availableWidth: CGFloat) -> CGFloat {
        unit(for: availableWidth) * CGFloat(KeyboardLayout.totalEffectiveWidth)
    }
}

private struct KeyboardView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        GeometryReader { geometry in
            let unit = KeyboardSizing.unit(for: geometry.size.width)
            let spacing = KeyboardSizing.spacing(for: unit)

            // Spacing 0 keeps neighbouring glass key caps from merging into each other.
            GlassEffectContainer(spacing: 0) {
            VStack(spacing: spacing) {
                ForEach(Array(KeyboardLayout.rows.enumerated()), id: \.offset) { _, row in
                    KeyboardRowView(
                        keys: row,
                        unit: unit,
                        spacing: spacing,
                        appState: appState
                    )
                }

                MacBookBottomRowView(
                    unit: unit,
                    spacing: spacing,
                    appState: appState
                )
            }
            }
            .frame(width: KeyboardSizing.contentWidth(for: geometry.size.width))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(minHeight: 340)
    }
}

private struct KeyboardRowView: View {
    let keys: [KeyboardKey]
    let unit: CGFloat
    let spacing: CGFloat
    @ObservedObject var appState: AppState

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(keys) { key in
                KeyCapButton(
                    key: key,
                    unit: unit,
                    appState: appState
                )
            }
        }
    }
}

private struct MacBookBottomRowView: View {
    let unit: CGFloat
    let spacing: CGFloat
    @ObservedObject var appState: AppState

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(KeyboardLayout.bottomLeadingKeys) { key in
                KeyCapButton(
                    key: key,
                    unit: unit,
                    appState: appState
                )
            }

            KeyCapButton(
                key: KeyboardLayout.leftArrow,
                unit: unit,
                appState: appState
            )

            VStack(spacing: max(2, spacing * 0.45)) {
                KeyCapButton(
                    key: KeyboardLayout.upArrow,
                    unit: unit,
                    height: arrowHalfHeight,
                    appState: appState
                )
                KeyCapButton(
                    key: KeyboardLayout.downArrow,
                    unit: unit,
                    height: arrowHalfHeight,
                    appState: appState
                )
            }

            KeyCapButton(
                key: KeyboardLayout.rightArrow,
                unit: unit,
                appState: appState
            )
        }
    }

    private var arrowHalfHeight: CGFloat {
        (unit - max(2, spacing * 0.45)) / 2
    }
}

private struct KeyCapButton: View {
    let key: KeyboardKey
    let unit: CGFloat
    var height: CGFloat?
    @ObservedObject var appState: AppState
    @ObservedObject private var labelStore = KeyLabelStore.shared

    var body: some View {
        KeyCapView(
            key: key,
            label: displayLabel,
            binding: key.keyCode.flatMap { appState.binding(for: $0) },
            isSelected: key.keyCode == appState.selectedKeyCode,
            isFailed: key.keyCode.map { appState.failedKeyCodes.contains($0) } ?? false,
            isBlocked: appState.isBlockedShortcutKey(key.keyCode),
            unit: unit,
            height: height ?? unit
        )
        .overlay(
            KeyClickOverlay { clickCount in
                guard let keyCode = key.keyCode else { return }
                appState.select(keyCode: keyCode)

                guard clickCount == 2,
                      !appState.isReservedShortcutKey(keyCode) else {
                    return
                }

                DispatchQueue.main.async {
                    AppPicker.chooseApplication { url in
                        appState.bindApplication(at: url, to: keyCode)
                    }
                }
            }
        )
        .transaction { transaction in
            transaction.animation = nil
        }
        .help(helpText)
    }

    private var displayLabel: String {
        guard let keyCode = key.keyCode, KeyboardLayout.isCharacterKey(keyCode) else {
            return key.label
        }
        return labelStore.label(for: keyCode)
    }

    private var helpText: String {
        guard let keyCode = key.keyCode else { return "" }
        if appState.isBlockedShortcutKey(keyCode) {
            return "已被其他快捷键占用，不能绑定"
        }
        guard appState.failedKeyCodes.contains(keyCode) else { return "" }
        return "快捷键注册失败，可能已被其他 App 占用"
    }
}

private struct KeyClickOverlay: NSViewRepresentable {
    let onMouseDown: (Int) -> Void

    func makeNSView(context: Context) -> ClickCaptureView {
        let view = ClickCaptureView()
        view.onMouseDown = onMouseDown
        return view
    }

    func updateNSView(_ nsView: ClickCaptureView, context: Context) {
        nsView.onMouseDown = onMouseDown
    }

    final class ClickCaptureView: NSView {
        var onMouseDown: ((Int) -> Void)?

        override var acceptsFirstResponder: Bool {
            true
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func mouseDown(with event: NSEvent) {
            onMouseDown?(event.clickCount)
        }
    }
}

private struct KeyCapView: View {
    let key: KeyboardKey
    let label: String
    let binding: AppBinding?
    let isSelected: Bool
    let isFailed: Bool
    let isBlocked: Bool
    let unit: CGFloat
    let height: CGFloat

    private var isBindable: Bool {
        key.keyCode != nil && !isBlocked
    }

    var body: some View {
        VStack(spacing: 2) {
            if let binding {
                AppIconView(binding: binding)
                    .frame(width: iconSize, height: iconSize)
            } else {
                Text(label)
                    .font(.system(size: keyLabelSize, weight: .medium, design: .rounded))
                    .foregroundStyle(isBindable ? Color.primary.opacity(0.82) : Color.secondary.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .frame(width: unit * key.width, height: height)
        .modifier(KeyCapSurface(
            isBindable: isBindable,
            isBlocked: isBlocked,
            isSelected: isSelected,
            isFailed: isFailed
        ))
        .contentShape(RoundedRectangle(cornerRadius: KeyCapSurface.cornerRadius))
        .transaction { transaction in
            transaction.animation = nil
        }
    }

    private var keyLabelSize: CGFloat {
        if isSymbolLabel {
            return 17
        }
        return key.width > 1.7 ? 11 : 13
    }

    private var isSymbolLabel: Bool {
        ["⌫", "⇥", "⇪", "↩", "⇧", "⌃", "⌥", "⌘", "←", "↑", "↓", "→"].contains(key.label)
    }

    private var iconSize: CGFloat {
        key.width > 1.3 ? 36 : 34
    }

}

/// Liquid Glass key caps; unavailable keys are drawn recessed instead.
private struct KeyCapSurface: ViewModifier {
    static let cornerRadius: CGFloat = 9

    let isBindable: Bool
    let isBlocked: Bool
    let isSelected: Bool
    let isFailed: Bool

    func body(content: Content) -> some View {
        if !isBindable {
            // Unavailable keys are recessed rather than glass, so they read as inactive
            // in both appearances; blocked shortcuts also get a dashed outline.
            content
                .background(
                    RoundedRectangle(cornerRadius: Self.cornerRadius)
                        .fill(Color.primary.opacity(isSelected ? 0.10 : 0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Self.cornerRadius)
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.7) : Color.primary.opacity(isBlocked ? 0.28 : 0.08),
                            style: StrokeStyle(lineWidth: isBlocked || isSelected ? 1.2 : 1, dash: isBlocked ? [4, 3] : [])
                        )
                )
        } else {
            content
                .glassEffect(glass, in: RoundedRectangle(cornerRadius: Self.cornerRadius))
        }
    }

    private var glass: Glass {
        if isFailed { return .regular.tint(.red.opacity(0.45)) }
        if isSelected { return .regular.tint(.accentColor.opacity(0.55)) }
        // Clear glass renders brighter than regular, so keycaps stand off the grey backdrop.
        return .clear
    }


}

private struct AppIconView: View {
    let binding: AppBinding
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .accessibilityLabel(binding.displayName)
    }

    private var icon: NSImage {
        AppIconRenderer.shared.icon(
            for: binding,
            appearanceName: colorScheme == .dark ? .darkAqua : .aqua
        )
    }
}

private struct CompactActionBar: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var deleteButtonHoverState = DeleteButtonHoverState()

    var body: some View {
        HStack(spacing: 12) {
            selectedKeySummary
                .frame(width: 230, alignment: .leading)
                .frame(height: 34)

            Spacer(minLength: 12)

            Text(statusText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 180, alignment: .trailing)

            Button(role: .destructive) {
                clearSelectedBinding()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 30, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(
                DeleteIconButtonStyle(
                    isEnabled: selectedBinding != nil,
                    isHovering: deleteButtonHoverState.isHovering
                )
            )
            .onHover { deleteButtonHoverState.isHovering = $0 }
            .help("清除当前按键绑定")
            .disabled(selectedBinding == nil)

            SettingsMenu(appState: appState)
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .glassEffect(.clear, in: RoundedRectangle(cornerRadius: 14))
    }

    private var selectedKeySummary: some View {
        HStack(spacing: 10) {
            Text(shortcutLabel)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .frame(minWidth: 48, alignment: .leading)

            if appState.isBlockedShortcutKey(appState.selectedKeyCode) {
                Image(systemName: "nosign")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)

                Text("已被其他快捷键占用")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            } else if appState.isPanelShortcutKey(appState.selectedKeyCode) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.accentColor)

                Text("打开面板")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            } else if appState.isDesktopShortcutKey(appState.selectedKeyCode) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color.accentColor)

                Text("显示/返回")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            } else if let selectedBinding {
                AppIconView(binding: selectedBinding)
                    .frame(width: 28, height: 28)

                Text(selectedBinding.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text("未绑定")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 34, alignment: .center)
    }

    private var statusText: String {
        if let statusMessage = appState.statusMessage {
            return statusMessage
        }
        return appState.isHotkeysEnabled ? "" : "切换快捷键已暂停"
    }

    private var shortcutLabel: String {
        guard let keyCode = appState.selectedKeyCode else {
            return "未选"
        }
        return ModifierFormatter.shortcutLabel(
            keyCode: keyCode,
            modifiers: appState.shortcutModifiers(for: keyCode)
        )
    }

    private var selectedBinding: AppBinding? {
        guard let keyCode = appState.selectedKeyCode else { return nil }
        return appState.binding(for: keyCode)
    }

    private func clearSelectedBinding() {
        guard let keyCode = appState.selectedKeyCode else { return }
        appState.clearBinding(for: keyCode)
    }
}

private struct SettingsMenu: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Menu {
            Toggle("启用切换快捷键", isOn: Binding(
                get: { appState.isHotkeysEnabled },
                set: { appState.setHotkeysEnabled($0) }
            ))

            Picker("修饰键", selection: Binding(
                get: { appState.modifierPreset },
                set: { appState.setModifierPreset($0) }
            )) {
                ForEach(ShortcutModifierPreset.allCases, id: \.self) { preset in
                    Text(preset.menuTitle).tag(preset)
                }
            }

            Picker("再次按下已在前台的 App", selection: Binding(
                get: { appState.pressAgainAction },
                set: { appState.setPressAgainAction($0) }
            )) {
                ForEach(PressAgainAction.allCases, id: \.self) { action in
                    Text(action.menuTitle).tag(action)
                }
            }

            Divider()

            Toggle(launchAtLoginTitle, isOn: Binding(
                get: { appState.isLaunchAtLoginEnabled },
                set: { appState.setLaunchAtLogin($0) }
            ))
            .disabled(!appState.canConfigureLaunchAtLogin)

            if appState.launchAtLoginNeedsApproval {
                Button("在系统设置中允许开机启动…") {
                    appState.openLoginItemsSettings()
                }
            }

            if appState.isAccessibilityTrusted {
                Button("辅助功能已授权") {}
                    .disabled(true)
            } else {
                Button("授权辅助功能…") {
                    appState.requestAccessibilityPermission()
                }
            }

            Divider()

            Button("退出快捷虾") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.secondary.opacity(0.72))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 30, height: 28)
        .help("设置")
        .onAppear { appState.refreshSystemStatus() }
    }

    private var launchAtLoginTitle: String {
        appState.canConfigureLaunchAtLogin ? "开机启动" : "开机启动（需安装到“应用程序”）"
    }
}

private final class DeleteButtonHoverState: ObservableObject {
    @Published var isHovering = false
}

private struct DeleteIconButtonStyle: ButtonStyle {
    let isEnabled: Bool
    let isHovering: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foregroundColor(isPressed: configuration.isPressed))
            .background(
                Circle()
                    .fill(backgroundColor(isPressed: configuration.isPressed))
            )
            .scaleEffect(configuration.isPressed && isEnabled ? 0.94 : 1)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    private func backgroundColor(isPressed: Bool) -> Color {
        guard isEnabled else { return .clear }
        if isPressed { return Color.red.opacity(0.10) }
        return isHovering ? Color.primary.opacity(0.08) : .clear
    }

    private func foregroundColor(isPressed: Bool) -> Color {
        guard isEnabled else {
            return Color.secondary.opacity(0.28)
        }
        return isPressed ? .red : Color.secondary.opacity(0.72)
    }
}

private enum AppPicker {
    static func chooseApplication(onSelect: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "选择要绑定的 App"
        panel.prompt = "绑定"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        onSelect(url)
    }
}
