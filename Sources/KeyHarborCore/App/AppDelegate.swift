import AppKit

public enum KeyHarborApp {
    private static let appDelegate = AppDelegate()

    public static func run() {
        let application = NSApplication.shared
        application.delegate = appDelegate
        application.setActivationPolicy(.accessory)
        appDelegate.startIfNeeded()
        application.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appState = AppState()
    private var settingsWindowController: SettingsWindowController?
    private var hasStarted = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        startIfNeeded()

        // Stay out of the way when macOS starts us as a login item; show the panel
        // on first launch or when the user opened the app themselves.
        guard appState.isFirstLaunch || !LaunchContext.isLikelyLoginLaunch() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.showSettingsWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettingsWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.unregisterHotkeys()
    }

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true

        settingsWindowController = SettingsWindowController(appState: appState)
        appState.onShowPanel = { [weak self] in
            self?.toggleSettingsWindow()
        }
        appState.registerHotkeys()
        appState.applyDefaultLaunchAtLogin()
    }

    private func showSettingsWindow() {
        settingsWindowController?.showWindow()
    }

    private func toggleSettingsWindow() {
        settingsWindowController?.toggleWindow()
    }
}

enum LaunchContext {
    private static let loginLaunchUptimeThreshold: TimeInterval = 120

    /// Best-effort detection of a launch performed by macOS at login.
    /// Must be called while the launch Apple event is being handled
    /// (e.g. from `applicationDidFinishLaunching`).
    static func isLikelyLoginLaunch(
        event: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent,
        systemUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        if let event,
           event.eventID == AEEventID(kAEOpenApplication),
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            return true
        }
        return systemUptime < loginLaunchUptimeThreshold
    }
}
