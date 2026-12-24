import XCTest
@testable import KeyHarborCore

final class DisplayLayoutTests: XCTestCase {
    private let layout = DisplayLayout(appKitFrames: [
        CGRect(x: 0, y: 0, width: 1440, height: 900),
        CGRect(x: -1920, y: -180, width: 1920, height: 1080),
        CGRect(x: 0, y: 900, width: 1080, height: 1920)
    ])

    func testVerticalArrangementUsesPrimaryTopEdge() {
        XCTAssertEqual(layout.display(for: CGRect(x: 50, y: -1800, width: 800, height: 600)), 2)
        XCTAssertEqual(layout.display(for: CGRect(x: 50, y: 100, width: 800, height: 600)), 0)
    }

    func testSpanningWindowUsesLargestOverlap() {
        XCTAssertEqual(layout.display(for: CGRect(x: -600, y: 50, width: 800, height: 600)), 1)
        XCTAssertEqual(layout.display(for: CGRect(x: -200, y: 50, width: 800, height: 600)), 0)
    }

    func testOffscreenWindowHasNoDisplay() {
        XCTAssertNil(layout.display(for: CGRect(x: 1440, y: 0, width: 100, height: 100)))
        XCTAssertNil(layout.display(for: .zero))
    }
 
    func testLocalFocusKeepsRepeatAction() {
        let local = CGRect(x: 100, y: 10, width: 300, height: 400)
        XCTAssertNil(layout.crossDisplayTarget(front: local, frame: local, on: 0, windows: [local]) { $0 })
    }

    func testRemoteFocusSelectsFirstEligibleLocalWindow() {
        let remote = CGRect(x: -600, y: 10, width: 300, height: 400)
        let local = CGRect(x: 100, y: 10, width: 300, height: 400)
        let frames = [remote, local, local, local]
        let selected = layout.crossDisplayTarget(front: 0, frame: remote, on: 0, windows: Array(frames.indices)) {
            $0 == 1 ? nil : frames[$0]
        }
        XCTAssertEqual(selected, 2)
    }

    func testNoLocalWindowPreservesRemoteFocusInsteadOfHiding() {
        let remote = CGRect(x: -600, y: 10, width: 300, height: 400)
        let selected = layout.crossDisplayTarget(front: remote, frame: remote, on: 0, windows: [remote]) { $0 }
        XCTAssertEqual(selected, remote)
    }

    func testOffsetLowerDisplay() {
        let layout = DisplayLayout(appKitFrames: [
            CGRect(x: 0, y: 0, width: 1704, height: 958),
            CGRect(x: 234, y: -956, width: 1470, height: 956)
        ])
        XCTAssertEqual(layout.display(for: CGRect(x: 234, y: 958, width: 1470, height: 956)), 1)
        XCTAssertNil(layout.display(for: CGRect(x: 0, y: 1000, width: 200, height: 200)))
    }
}
