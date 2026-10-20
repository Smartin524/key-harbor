import AppKit
import Foundation

protocol DesktopPresenting: AnyObject {
    func toggleDesktop()
}

/// A desktop session always restores on the next press, regardless of Finder's state.
struct DesktopToggleState {
    private(set) var isShowingDesktop = false

    @discardableResult
    mutating func beginShowingDesktop() -> Bool {
        guard !isShowingDesktop else { return false }
        isShowingDesktop = true
        return true
    }

    func shouldReset(afterActivatingDesktopContext: Bool) -> Bool {
        isShowingDesktop && !afterActivatingDesktopContext
    }

    mutating func reset() {
        isShowingDesktop = false
    }
}

/// Local windows are captured before activation so the settings panel cannot cover the desktop.
struct DesktopWindowSnapshot {
    let wasKeyWindow: Bool
    let hide: () -> Void
    let restore: (_ makeKey: Bool) -> Void
}

/// Public AppKit operations, injectable so tests never hide or activate real applications.
struct DesktopEnvironment {
    var currentProcessIdentifier: pid_t = ProcessInfo.processInfo.processIdentifier
    var runningApplications: () -> [NSRunningApplication] = { NSWorkspace.shared.runningApplications }
    var frontmostApplication: () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }
    var activateCurrentApp: () -> Void = { ApplicationActivation.activateCurrentApp() }
    var visibleWindows: () -> [DesktopWindowSnapshot] = {
        (NSApp?.windows ?? []).filter(\.isVisible).map { window in
            DesktopWindowSnapshot(
                wasKeyWindow: window.isKeyWindow,
                hide: { [weak window] in window?.orderOut(nil) },
                restore: { [weak window] makeKey in
                    if makeKey { window?.makeKeyAndOrderFront(nil) }
                    else { window?.orderFront(nil) }
                }
            )
        }
    }
    var activationNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter
}

final class DesktopPresenter: DesktopPresenting {
    private let applicationSwitcher: ApplicationSwitching
    private let environment: DesktopEnvironment
    private var lastFocusedApplication: NSRunningApplication?
    private var wasFrontmost = false
    private var hiddenApplications: [NSRunningApplication] = []
    private var hiddenWindows: [DesktopWindowSnapshot] = []
    private var pendingShowDesktopWorkItem: DispatchWorkItem?
    private var state = DesktopToggleState()
    private var activationObserver: NSObjectProtocol?

    init(applicationSwitcher: ApplicationSwitching, environment: DesktopEnvironment = DesktopEnvironment()) {
        self.applicationSwitcher = applicationSwitcher
        self.environment = environment
        activationObserver = environment.activationNotifications.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.handleActivation(of: app)
        }
    }

    deinit {
        pendingShowDesktopWorkItem?.cancel()
        if let activationObserver {
            environment.activationNotifications.removeObserver(activationObserver)
        }
    }

    func toggleDesktop() {
        if state.isShowingDesktop {
            restoreDesktopSession(restoreFocus: true)
        } else {
            showDesktop()
        }
    }

    private func handleActivation(of app: NSRunningApplication?) {
        guard let app,
              state.shouldReset(afterActivatingDesktopContext: isDesktopContext(app)),
              // Ignore delayed notifications for apps that are no longer frontmost.
              environment.frontmostApplication()?.processIdentifier == app.processIdentifier else { return }
        restoreDesktopSession(restoreFocus: false)
    }

    private func isDesktopContext(_ app: NSRunningApplication) -> Bool {
        app.processIdentifier == environment.currentProcessIdentifier || app.bundleIdentifier == "com.apple.finder"
    }

    private func showDesktop() {
        guard state.beginShowingDesktop() else { return }
        applicationSwitcher.cancelPendingActivation()
        let frontmost = environment.frontmostApplication()
        wasFrontmost = frontmost?.processIdentifier == environment.currentProcessIdentifier
        lastFocusedApplication = frontmost.flatMap { shouldHide($0) ? $0 : nil }
        // Freeze the snapshot once. A delayed retry must not hide newly opened apps.
        hiddenApplications = environment.runningApplications().filter { shouldHide($0) && !$0.isHidden }
        hiddenWindows = environment.visibleWindows()
        hiddenWindows.forEach { $0.hide() }
        environment.activateCurrentApp()
        hideSnapshot()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.state.isShowingDesktop else { return }
            let frontmost = self.environment.frontmostApplication()
            if frontmost?.processIdentifier == self.environment.currentProcessIdentifier {
                self.hideSnapshot()
            } else if frontmost?.bundleIdentifier != "com.apple.finder" {
                self.restoreDesktopSession(restoreFocus: false)
            }
            // Clicking the desktop activates Finder. Keep the session and do not hide it again.
        }
        pendingShowDesktopWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: workItem)
    }

    private func shouldHide(_ app: NSRunningApplication) -> Bool {
        app.activationPolicy == .regular && !app.isTerminated
            && app.processIdentifier != environment.currentProcessIdentifier
    }

    private func hideSnapshot() {
        for app in hiddenApplications where !app.isTerminated && !app.isHidden {
            app.hide()
        }
    }

    private func restoreDesktopSession(restoreFocus: Bool) {
        let applications = hiddenApplications
        let windows = hiddenWindows
        let previous = lastFocusedApplication
        let restoreOwnFocus = restoreFocus && wasFrontmost
        // Clear first: restoring windows can itself produce activation notifications.
        resetDesktopState()
        for app in applications where !app.isTerminated && app.isHidden {
            app.unhide()
        }
        // The floating settings panel normally stays hidden after focus leaves the app.
        // Restore it only for an explicit second toggle, not when the user selects another app.
        guard restoreFocus else { return }
        for window in windows {
            window.restore(restoreOwnFocus && window.wasKeyWindow)
        }
        if let previous, !previous.isTerminated {
            applicationSwitcher.activate(previous)
        } else if restoreOwnFocus {
            environment.activateCurrentApp()
        }
    }

    private func resetDesktopState() {
        pendingShowDesktopWorkItem?.cancel()
        pendingShowDesktopWorkItem = nil
        lastFocusedApplication = nil
        wasFrontmost = false
        hiddenApplications.removeAll()
        hiddenWindows.removeAll()
        state.reset()
    }
}
