import AppKit
import SwiftUI

/// Spotlight-style panel: Esc, ⌘W or the close button hides it, ⌘Q quits, and it
/// hides itself when it loses focus.
final class KeyHarborPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKeyDown(event) {
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])

        if flags.isEmpty, event.keyCode == UInt16(KeyCodes.escape) {
            orderOut(nil)
            return true
        }

        guard flags == .command,
              let characters = event.charactersIgnoringModifiers?.lowercased() else {
            return false
        }

        switch characters {
        case "q":
            NSApp.terminate(nil)
            return true
        case "w":
            orderOut(nil)
            return true
        default:
            return false
        }
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let appState: AppState
    private var window: NSWindow?

    init(appState: AppState) {
        self.appState = appState
    }

    func showWindow() {
        if window == nil {
            window = makeWindow()
        }

        guard let window else { return }
        appState.refreshSystemStatus()
        appState.refreshStaleAppPaths()
        prepareForSpotlightStylePresentation(window)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate()
    }

    func toggleWindow() {
        if let window, window.isVisible {
            window.orderOut(nil)
        } else {
            showWindow()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Defer so a modal picker or system prompt that just took focus is visible to the check.
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window,
                  window.isVisible,
                  !window.isKeyWindow,
                  NSApp.modalWindow == nil,
                  !(NSApp.keyWindow is NSOpenPanel) else {
                return
            }
            window.orderOut(nil)
        }
    }

    private func makeWindow() -> NSWindow {
        let hostingView = NSHostingView(rootView: KeyboardSettingsView(appState: appState))

        let window = KeyHarborPanel(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 482),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "快捷虾"
        window.titleVisibility = .hidden
        // An empty unified toolbar gives the window the system's standard traffic-light
        // size, inset and corner radius, matching apps like Notes.
        let toolbar = NSToolbar(identifier: "KeyHarborPanelToolbar")
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true
        // A grey backdrop (as behind pages in Preview) gives the light glass key caps contrast.
        window.backgroundColor = .underPageBackgroundColor
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.isRestorable = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.level = .floating
        window.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
            .transient
        ]
        window.contentView = hostingView
        window.delegate = self
        return window
    }

    private func prepareForSpotlightStylePresentation(_ window: NSWindow) {
        window.collectionBehavior.formUnion([
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle,
            .transient
        ])
        center(window, on: activeScreen())
    }

    private func center(_ window: NSWindow, on screen: NSScreen?) {
        guard let screen else {
            window.center()
            return
        }

        let frame = window.frame
        let visibleFrame = screen.visibleFrame
        let origin = NSPoint(
            x: visibleFrame.midX - frame.width / 2,
            y: visibleFrame.midY - frame.height / 2
        )
        window.setFrameOrigin(origin)
    }

    private func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { screen in
            screen.frame.contains(mouseLocation)
        } ?? NSScreen.main ?? NSScreen.screens.first
    }
}
