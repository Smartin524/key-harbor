import AppKit
import Foundation

protocol DesktopPresenting: AnyObject {
    func toggleDesktop()
}

/// Pure state machine behind the show/return desktop shortcut.
struct DesktopToggleState {
    /// A second press within this interval always returns, even if Finder isn't frontmost yet.
    static let rapidToggleInterval: TimeInterval = 0.35
    /// App activations right after showing the desktop come from our own hiding and
    /// Finder activation, so they must not be mistaken for the user leaving the desktop.
    static let settleInterval: TimeInterval = 0.6

    private(set) var isShowingDesktop = false
    private(set) var requestedAt: Date?

    /// Returns true when this starts a fresh desktop session (previously hidden apps can be forgotten).
    mutating func beginShowingDesktop(at now: Date) -> Bool {
        let isFresh = !isShowingDesktop
        isShowingDesktop = true
        requestedAt = now
        return isFresh
    }

    func shouldRestore(frontmostIsFinder: Bool, hasRestoreTarget: Bool, now: Date) -> Bool {
        guard isShowingDesktop else { return false }
        if frontmostIsFinder { return true }
        guard hasRestoreTarget, let requestedAt else { return false }
        return now.timeIntervalSince(requestedAt) <= Self.rapidToggleInterval
    }

    /// Whether activating another app means the user left the desktop on their own.
    func shouldReset(afterActivatingFinderOrSelf: Bool, now: Date) -> Bool {
        guard isShowingDesktop, !afterActivatingFinderOrSelf else { return false }
        guard let requestedAt else { return true }
        return now.timeIntervalSince(requestedAt) > Self.settleInterval
    }

    mutating func reset() {
        isShowingDesktop = false
        requestedAt = nil
    }
}

final class DesktopPresenter: DesktopPresenting {
    private let finderBundleIdentifier = "com.apple.finder"
    private let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
    private let applicationSwitcher: ApplicationSwitching
    private var lastFocusedApplication: NSRunningApplication?
    private var hiddenApplications: [NSRunningApplication] = []
    private var pendingShowDesktopWorkItem: DispatchWorkItem?
    private var state = DesktopToggleState()
    private var activationObserver: NSObjectProtocol?

    init(applicationSwitcher: ApplicationSwitching) {
        self.applicationSwitcher = applicationSwitcher
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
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
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
    }

    func toggleDesktop() {
        let shouldRestore = state.shouldRestore(
            frontmostIsFinder: NSWorkspace.shared.frontmostApplication?.bundleIdentifier == finderBundleIdentifier,
            hasRestoreTarget: restoreTarget != nil,
            now: Date()
        )

        if shouldRestore {
            restorePreviousApplication()
        } else {
            showDesktop()
        }
    }

    private func handleActivation(of app: NSRunningApplication?) {
        guard let app else { return }
        let isFinderOrSelf = app.bundleIdentifier == finderBundleIdentifier
            || app.processIdentifier == ProcessInfo.processInfo.processIdentifier

        if state.shouldReset(afterActivatingFinderOrSelf: isFinderOrSelf, now: Date()) {
            resetDesktopState()
        }
    }

    private func restorePreviousApplication() {
        pendingShowDesktopWorkItem?.cancel()
        let app = restoreTarget
        restoreHiddenApplications()
        resetDesktopState()
        if let app {
            applicationSwitcher.activate(app)
        }
    }

    private var restoreTarget: NSRunningApplication? {
        guard let lastFocusedApplication, !lastFocusedApplication.isTerminated else { return nil }
        return lastFocusedApplication
    }

    private func activateFinder() {
        if let finder = NSRunningApplication
            .runningApplications(withBundleIdentifier: finderBundleIdentifier)
            .first {
            finder.unhide()
            ApplicationActivation.activate(finder)
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: finderURL, configuration: configuration) { _, error in
            if error != nil {
                NSSound.beep()
            }
        }
    }

    private func hideVisibleApplications() {
        let visibleApplications = NSWorkspace.shared.runningApplications.filter {
            shouldHide($0) && !$0.isHidden
        }

        for app in visibleApplications {
            rememberHiddenApplication(app)
            app.hide()
        }
    }

    private func rememberHiddenApplication(_ app: NSRunningApplication) {
        guard !hiddenApplications.contains(where: { $0.processIdentifier == app.processIdentifier }) else {
            return
        }
        hiddenApplications.append(app)
    }

    private func restoreHiddenApplications() {
        for app in hiddenApplications where !app.isTerminated {
            app.unhide()
        }
    }

    private func shouldHide(_ app: NSRunningApplication) -> Bool {
        guard app.activationPolicy == .regular else { return false }
        return app.bundleIdentifier != finderBundleIdentifier
    }

    private func showDesktop() {
        pendingShowDesktopWorkItem?.cancel()
        if state.beginShowingDesktop(at: Date()) {
            hiddenApplications.removeAll()
        }

        lastFocusedApplication = frontmostRestorableApplication()
        hideVisibleApplications()
        activateFinder()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.state.isShowingDesktop else { return }
            self.hideVisibleApplications()
            self.activateFinder()
        }
        pendingShowDesktopWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: workItem)
    }

    private func frontmostRestorableApplication() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              shouldHide(app) else {
            return nil
        }

        return app
    }

    private func resetDesktopState() {
        pendingShowDesktopWorkItem?.cancel()
        pendingShowDesktopWorkItem = nil
        lastFocusedApplication = nil
        hiddenApplications.removeAll()
        state.reset()
    }
}
