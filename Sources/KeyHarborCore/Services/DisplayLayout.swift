import AppKit

/// Frames use Accessibility coordinates (points, origin at the primary display's top left).
struct DisplayLayout {
    let frames: [CGRect]

    init(appKitFrames: [CGRect]) {
        let top = appKitFrames.first?.maxY ?? 0
        frames = appKitFrames.map {
            CGRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height)
        }
    }

    func display(for window: CGRect) -> Int? {
        var best: Int?
        var largest: CGFloat = 0
        for (index, frame) in frames.enumerated() {
            let overlap = window.intersection(frame)
            guard !overlap.isEmpty else { continue }
            let area = overlap.width * overlap.height
            if area > largest {
                best = index
                largest = area
            }
        }
        return best
    }

    /// A nil result leaves same-display repeat-key handling to the caller.
    func crossDisplayTarget<Window>(
        front: Window, frame: CGRect, on target: Int,
        windows: @autoclosure () -> [Window],
        eligibleFrame: (Window) -> CGRect?
    ) -> Window? {
        guard let source = display(for: frame), source != target else { return nil }
        return windows().first { window in
            guard let frame = eligibleFrame(window) else { return false }
            return display(for: frame) == target
        } ?? front
    }

    static func underPointer() -> (layout: DisplayLayout, target: Int)? {
        let screens = NSScreen.screens.map(\.frame)
        let pointer = NSEvent.mouseLocation
        guard screens.count > 1,
              let target = screens.firstIndex(where: { $0.contains(pointer) }) else {
            return nil
        }
        return (DisplayLayout(appKitFrames: screens), target)
    }
}
