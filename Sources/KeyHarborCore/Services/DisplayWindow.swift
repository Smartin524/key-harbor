import ApplicationServices
import Foundation

extension AXUIElement {
    var windowFrame: CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard readValue(kAXPositionAttribute, type: .cgPoint, into: &origin),
              readValue(kAXSizeAttribute, type: .cgSize, into: &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func readValue(_ attribute: String, type: AXValueType, into output: UnsafeMutableRawPointer) -> Bool {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return AXValueGetValue(raw as! AXValue, type, output)
    }
}
