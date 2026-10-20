import AppKit
import XCTest
@testable import KeyHarborCore

private final class LaunchResultApplication: NSRunningApplication, @unchecked Sendable {
    override var isTerminated: Bool { false }
}

final class ApplicationSwitcherTests: XCTestCase {
    func testCancelledColdLaunchCannotActivateAfterDesktopOrPanelRequest() {
        var completion: ((NSRunningApplication?, Error?) -> Void)?
        var activations = 0
        let switcher = ApplicationSwitcher(
            applicationOpener: { _, configuration, callback in
                XCTAssertFalse(configuration.activates)
                completion = callback
            },
            applicationActivator: { _ in activations += 1 },
            isAccessibilityTrusted: { false }
        )
        let binding = AppBinding(
            displayName: "Slow", bundleIdentifier: "test.keyharbor.\(UUID().uuidString)",
            appPath: "/nonexistent/Slow.app", keyCode: KeyCodes.n
        )
        switcher.openOrActivate(binding, at: URL(fileURLWithPath: binding.appPath), pressAgainAction: .hide)
        switcher.cancelPendingActivation()
        XCTAssertNotNil(completion)
        completion?(LaunchResultApplication(), nil)
        let completed = expectation(description: "Cancelled completion was checked")
        DispatchQueue.main.async { completed.fulfill() }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(activations, 0)
    }

    func testObsoleteColdLaunchCannotActivateAfterNewerRequest() {
        var completions: [(NSRunningApplication?, Error?) -> Void] = []
        var automaticActivations: [Bool] = []
        var activations = 0
        let switcher = ApplicationSwitcher(
            applicationOpener: { _, configuration, completion in
                automaticActivations.append(configuration.activates)
                completions.append(completion)
            },
            applicationActivator: { _ in activations += 1 },
            isAccessibilityTrusted: { false }
        )

        for name in ["Slow", "Fast"] {
            let binding = AppBinding(
                displayName: name,
                bundleIdentifier: "test.keyharbor.\(UUID().uuidString)",
                appPath: "/nonexistent/\(name).app",
                keyCode: KeyCodes.n
            )
            switcher.openOrActivate(binding, at: URL(fileURLWithPath: binding.appPath), pressAgainAction: .hide)
        }

        XCTAssertEqual(automaticActivations, [false, false], "NSWorkspace must never activate an unchecked launch")
        XCTAssertEqual(completions.count, 2)
        // A fake result avoids consulting Launch Services or touching any real app.
        let launchedApplication = LaunchResultApplication()
        completions[1](launchedApplication, nil)
        completions[0](launchedApplication, nil)
        let completed = expectation(description: "Both completion callbacks were checked")
        DispatchQueue.main.async { completed.fulfill() }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(activations, 1, "Only the latest launch may reach activation")
    }
}
