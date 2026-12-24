import AppKit
import ApplicationServices

protocol ApplicationSwitching: AnyObject {
    func openOrActivate(_ binding: AppBinding, at url: URL, pressAgainAction: PressAgainAction)
    func activate(_ runningApp: NSRunningApplication)
    func cancelPendingActivation()
}

/// Finds a binding's app on disk, falling back to its bundle identifier when the
/// stored path is stale (the app was moved, renamed or reinstalled elsewhere).
struct AppLocator {
    var fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    var urlForBundleIdentifier: (String) -> URL? = {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
    }

    func resolve(_ binding: AppBinding) -> URL? {
        if fileExists(binding.appPath) {
            return URL(fileURLWithPath: binding.appPath)
        }
        return urlForBundleIdentifier(binding.bundleIdentifier)
    }
}

final class ApplicationSwitcher: ApplicationSwitching {
    typealias ApplicationOpener = (
        URL, NSWorkspace.OpenConfiguration, @escaping (NSRunningApplication?, Error?) -> Void
    ) -> Void

    private let focusRetryDelays: [TimeInterval] = [0.08, 0.24, 0.50]
    private let applicationOpener: ApplicationOpener
    private let applicationActivator: (NSRunningApplication) -> Void
    private let isAccessibilityTrusted: () -> Bool
    private var requestGeneration = 0
    private var pendingFocusWorkItems: [DispatchWorkItem] = []

    init(
        applicationOpener: @escaping ApplicationOpener = { url, configuration, completion in
            NSWorkspace.shared.openApplication(
                at: url, configuration: configuration, completionHandler: completion
            )
        },
        applicationActivator: @escaping (NSRunningApplication) -> Void = { app in
            app.unhide()
            app.activate(options: [.activateAllWindows])
        },
        isAccessibilityTrusted: @escaping () -> Bool = { AccessibilityPermission.isTrusted }
    ) {
        self.applicationOpener = applicationOpener
        self.applicationActivator = applicationActivator
        self.isAccessibilityTrusted = isAccessibilityTrusted
    }

    deinit {
        cancelPendingFocusWorkItems()
    }

    func openOrActivate(_ binding: AppBinding, at url: URL, pressAgainAction: PressAgainAction) {
        let generation = beginRequest()

        if let runningApp = runningApplication(bundleIdentifier: binding.bundleIdentifier) {
            if let target = crossDisplayTarget(for: runningApp) {
                activate(runningApp, generation: generation, target: target)
                return
            }
            if runningApp.isActive {
                handlePressAgain(runningApp, action: pressAgainAction)
                return
            }
        }

        openApplication(
            at: url,
            bundleIdentifier: binding.bundleIdentifier,
            generation: generation
        )
    }

    func activate(_ runningApp: NSRunningApplication) {
        let generation = beginRequest()
        activate(runningApp, generation: generation)
    }

    func cancelPendingActivation() {
        _ = beginRequest()
    }

    private func activate(_ runningApp: NSRunningApplication, generation: Int, target: AXUIElement? = nil) {
        guard isCurrentRequest(generation), !runningApp.isTerminated else { return }
        applicationActivator(runningApp)
        if let target {
            focusFrontWindow(of: runningApp, target: target)
            if runningApp.isActive && isFocused(target, in: runningApp) { return }
        }
        scheduleFocusRetries(for: runningApp, generation: generation, target: target)
    }

    private func openApplication(
        at url: URL,
        bundleIdentifier: String,
        generation: Int
    ) {
        let configuration = NSWorkspace.OpenConfiguration()
        // Launch in the background. Only the latest request may activate its result;
        // an obsolete, slow launch must not steal focus before its completion is checked.
        configuration.activates = false
        applicationOpener(url, configuration) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self, self.isCurrentRequest(generation) else { return }

                guard error == nil,
                      let runningApp = app ?? self.runningApplication(bundleIdentifier: bundleIdentifier) else {
                    NSSound.beep()
                    return
                }

                self.activate(runningApp, generation: generation)
            }
        }
    }

    private func scheduleFocusRetries(for runningApp: NSRunningApplication, generation: Int, target: AXUIElement? = nil) {
        guard isAccessibilityTrusted() else {
            return
        }

        for delay in focusRetryDelays {
            let workItem = DispatchWorkItem { [weak self, weak runningApp] in
                guard let self,
                      let runningApp,
                      self.isCurrentRequest(generation),
                      !runningApp.isTerminated,
                      runningApp.isActive else {
                    return
                }

                self.focusFrontWindow(of: runningApp, target: target)
                if let target, self.isFocused(target, in: runningApp) {
                    self.cancelPendingFocusWorkItems()
                }
            }
            pendingFocusWorkItems.append(workItem)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    private func beginRequest() -> Int {
        cancelPendingFocusWorkItems()
        requestGeneration &+= 1
        return requestGeneration
    }

    private func isCurrentRequest(_ generation: Int) -> Bool {
        generation == requestGeneration
    }

    private func cancelPendingFocusWorkItems() {
        pendingFocusWorkItems.forEach { $0.cancel() }
        pendingFocusWorkItems.removeAll()
    }

    private func handlePressAgain(_ runningApp: NSRunningApplication, action: PressAgainAction) {
        switch action {
        case .hide:
            runningApp.hide()
        case .closeWindow:
            guard isAccessibilityTrusted(),
                  closeFrontWindow(of: runningApp) else {
                runningApp.hide()
                return
            }
        }
    }

    private func closeFrontWindow(of runningApp: NSRunningApplication) -> Bool {
        let appElement = AXUIElementCreateApplication(runningApp.processIdentifier)
        guard let window = preferredWindow(from: appElement),
              let closeButton = copyAttribute(kAXCloseButtonAttribute, from: window, as: AXUIElement.self) else {
            return false
        }

        return AXUIElementPerformAction(closeButton, kAXPressAction as CFString) == .success
    }

    /// Resolve once at key-down so a later mouse move cannot redirect focus retries.
    private func crossDisplayTarget(for app: NSRunningApplication) -> AXUIElement? {
        guard let (layout, target) = DisplayLayout.underPointer(), isAccessibilityTrusted() else {
            return nil
        }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard let front = preferredWindow(from: element),
              let frame = front.windowFrame else { return nil }
        if copyAttribute(kAXModalAttribute, from: front, as: Bool.self) == true {
            return layout.display(for: frame) == target ? nil : front
        }

        return layout.crossDisplayTarget(
            front: front, frame: frame, on: target,
            windows: copyAttribute(kAXWindowsAttribute, from: element, as: [AXUIElement].self) ?? []
        ) { window in
            guard !isMinimized(window),
                  copyAttribute(kAXSubroleAttribute, from: window, as: String.self) == kAXStandardWindowSubrole
            else { return nil }
            return window.windowFrame
        }
    }

    private func isFocused(_ window: AXUIElement, in app: NSRunningApplication) -> Bool {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard let focused = copyAttribute(kAXFocusedWindowAttribute, from: element, as: AXUIElement.self)
        else { return false }
        return CFEqual(focused, window)
    }

    private func focusFrontWindow(of runningApp: NSRunningApplication, target: AXUIElement?) {
        let appElement = AXUIElementCreateApplication(runningApp.processIdentifier)
        guard let window = target ?? preferredWindow(from: appElement) else { return }

        unminimize(window)
        if target != nil {
            AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
        AXUIElementSetAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, window)
        AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    private func preferredWindow(from appElement: AXUIElement) -> AXUIElement? {
        if let focusedWindow = copyAttribute(kAXFocusedWindowAttribute, from: appElement, as: AXUIElement.self) {
            return focusedWindow
        }

        if let mainWindow = copyAttribute(kAXMainWindowAttribute, from: appElement, as: AXUIElement.self) {
            return mainWindow
        }

        let windows = copyAttribute(kAXWindowsAttribute, from: appElement, as: [AXUIElement].self) ?? []
        return windows.first { !isMinimized($0) } ?? windows.first
    }

    private func unminimize(_ window: AXUIElement) {
        guard isMinimized(window) else { return }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    private func isMinimized(_ window: AXUIElement) -> Bool {
        copyAttribute(kAXMinimizedAttribute, from: window, as: Bool.self) ?? false
    }

    private func runningApplication(bundleIdentifier: String) -> NSRunningApplication? {
        NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleIdentifier)
            .first
    }

    private func copyAttribute<T>(_ attribute: String, from element: AXUIElement, as type: T.Type) -> T? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)

        guard error == .success, let value else {
            return nil
        }

        return value as? T
    }
}
