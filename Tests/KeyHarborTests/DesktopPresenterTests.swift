import AppKit
import XCTest
@testable import KeyHarborCore

private final class DesktopTestApplication: NSRunningApplication, @unchecked Sendable {
    let testID: pid_t
    let policy: NSApplication.ActivationPolicy
    var testHidden: Bool
    var hideCalls = 0
    var unhideCalls = 0

    init(id: pid_t, policy: NSApplication.ActivationPolicy = .regular, hidden: Bool = false) {
        self.testID = id
        self.policy = policy
        self.testHidden = hidden
        super.init()
    }

    override var processIdentifier: pid_t { testID }
    override var activationPolicy: NSApplication.ActivationPolicy { policy }
    override var isTerminated: Bool { false }
    override var isHidden: Bool { testHidden }
    override var bundleIdentifier: String? { testID == 2 ? "com.apple.finder" : "test.desktop.\(testID)" }
    override func hide() -> Bool { hideCalls += 1; testHidden = true; return true }
    override func unhide() -> Bool { unhideCalls += 1; testHidden = false; return true }
}

private final class DesktopTestSwitcher: ApplicationSwitching {
    var activations: [pid_t] = []
    var pendingActivationCancellations = 0
    func openOrActivate(_ binding: AppBinding, at url: URL, pressAgainAction: PressAgainAction) {
        XCTFail("Showing the desktop must not launch an application")
    }
    func activate(_ runningApp: NSRunningApplication) { activations.append(runningApp.processIdentifier) }
    func cancelPendingActivation() { pendingActivationCancellations += 1 }
}

private final class DesktopFixture {
    let ownApp = DesktopTestApplication(id: 1, policy: .accessory)
    let finder = DesktopTestApplication(id: 2)
    let editor = DesktopTestApplication(id: 3)
    let previouslyHidden = DesktopTestApplication(id: 4, hidden: true)
    let notifications = NotificationCenter()
    let switcher = DesktopTestSwitcher()
    var applications: [NSRunningApplication] = []
    var frontmost: NSRunningApplication?
    var panelVisible = true
    var panelRestoreFocus: [Bool] = []
    var selfActivations = 0
    var presenter: DesktopPresenter!

    init(frontmostIsSelf: Bool = false) {
        applications = [ownApp, finder, editor, previouslyHidden]
        frontmost = frontmostIsSelf ? ownApp : editor
        let environment = DesktopEnvironment(
            currentProcessIdentifier: 1,
            runningApplications: { [weak self] in self?.applications ?? [] },
            frontmostApplication: { [weak self] in self?.frontmost },
            activateCurrentApp: { [weak self] in
                guard let self else { return }
                XCTAssertEqual(self.switcher.pendingActivationCancellations, 1)
                if self.selfActivations == 0 {
                    XCTAssertFalse(self.panelVisible, "Hide local windows before activating the controller")
                }
                self.selfActivations += 1
                self.frontmost = self.ownApp
            },
            visibleWindows: { [weak self] in
                guard let self, self.panelVisible else { return [] }
                return [DesktopWindowSnapshot(
                    wasKeyWindow: true,
                    hide: { [weak self] in self?.panelVisible = false },
                    restore: { [weak self] makeKey in
                        self?.panelVisible = true
                        self?.panelRestoreFocus.append(makeKey)
                    }
                )]
            },
            activationNotifications: notifications
        )
        presenter = DesktopPresenter(applicationSwitcher: switcher, environment: environment)
    }

    func activateManually(_ app: NSRunningApplication) {
        frontmost = app
        notifications.post(
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: app]
        )
    }
}

final class DesktopPresenterTests: XCTestCase {
    func testSettingsWindowRestoresItsOwnFocusOnSecondPress() {
        let fixture = DesktopFixture(frontmostIsSelf: true)
        fixture.presenter.toggleDesktop()
        XCTAssertFalse(fixture.panelVisible)

        fixture.presenter.toggleDesktop()
        XCTAssertTrue(fixture.panelVisible)
        XCTAssertEqual(fixture.panelRestoreFocus, [true])
        XCTAssertEqual(fixture.selfActivations, 2)
        XCTAssertTrue(fixture.switcher.activations.isEmpty)
    }

    func testDesktopIncludesFinderAndSecondPressRestoresOnlyOriginalVisibleApps() {
        let fixture = DesktopFixture()
        fixture.presenter.toggleDesktop()

        XCTAssertTrue(fixture.finder.isHidden)
        XCTAssertTrue(fixture.editor.isHidden)
        XCTAssertEqual(fixture.previouslyHidden.hideCalls, 0)
        XCTAssertFalse(fixture.panelVisible)
        XCTAssertEqual(fixture.selfActivations, 1)

        // The second press restores even though Finder is hidden and not frontmost.
        fixture.presenter.toggleDesktop()
        XCTAssertFalse(fixture.finder.isHidden)
        XCTAssertFalse(fixture.editor.isHidden)
        XCTAssertTrue(fixture.previouslyHidden.isHidden)
        XCTAssertEqual(fixture.previouslyHidden.unhideCalls, 0)
        XCTAssertTrue(fixture.panelVisible)
        XCTAssertEqual(fixture.panelRestoreFocus, [false])
        XCTAssertEqual(fixture.switcher.activations, [fixture.editor.testID])
    }

    func testManualDepartureRestoresHiddenAppsWithoutStealingFocus() {
        let fixture = DesktopFixture()
        fixture.presenter.toggleDesktop()
        let selected = DesktopTestApplication(id: 5)

        fixture.activateManually(selected)

        XCTAssertFalse(fixture.finder.isHidden)
        XCTAssertFalse(fixture.editor.isHidden)
        XCTAssertTrue(fixture.previouslyHidden.isHidden)
        XCTAssertEqual(fixture.frontmost?.processIdentifier, selected.testID)
        XCTAssertTrue(fixture.switcher.activations.isEmpty)
        XCTAssertEqual(fixture.selfActivations, 1)
        XCTAssertFalse(fixture.panelVisible, "A floating settings panel must not cover the newly selected app")
        XCTAssertTrue(fixture.panelRestoreFocus.isEmpty)
    }

    func testClickingDesktopKeepsSessionAndDoesNotHideFinderAgain() {
        let fixture = DesktopFixture()
        fixture.presenter.toggleDesktop()
        fixture.finder.testHidden = false
        fixture.activateManually(fixture.finder)

        let retried = expectation(description: "Retry respects the Finder activation")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { retried.fulfill() }
        wait(for: [retried], timeout: 2)

        XCTAssertTrue(fixture.editor.isHidden, "A desktop click must not restore all other apps")
        XCTAssertEqual(fixture.finder.hideCalls, 1, "Do not hide Finder again after a desktop click")
        XCTAssertFalse(fixture.panelVisible)
        XCTAssertTrue(fixture.switcher.activations.isEmpty)

        fixture.presenter.toggleDesktop()
        XCTAssertFalse(fixture.editor.isHidden)
        XCTAssertTrue(fixture.panelVisible)
        XCTAssertEqual(fixture.switcher.activations, [fixture.editor.testID])
    }

    func testDelayedRetryUsesFrozenSnapshotAndDoesNotActivateAgain() {
        let fixture = DesktopFixture()
        fixture.presenter.toggleDesktop()
        let newlyOpened = DesktopTestApplication(id: 5)
        fixture.applications.append(newlyOpened)
        fixture.finder.testHidden = false

        let retried = expectation(description: "The 120 ms retry completed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { retried.fulfill() }
        wait(for: [retried], timeout: 2)

        XCTAssertEqual(fixture.finder.hideCalls, 2)
        XCTAssertEqual(newlyOpened.hideCalls, 0)
        XCTAssertEqual(fixture.selfActivations, 1)
        fixture.presenter.toggleDesktop()
    }
}
