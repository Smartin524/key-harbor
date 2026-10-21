import AppKit

/// Renders app icons for the key caps.
///
/// Icons are looked up by stored path, then by bundle identifier, so a moved app keeps
/// its icon. Apps that ship a plain `.icns` (e.g. self-made AppleScript launchers) are
/// read straight from the bundle instead of going through Icon Services, which can hand
/// back the generic placeholder for them. Every successful render is pinned to disk and
/// used whenever the app can't be found, and placeholders are never cached.
final class AppIconRenderer {
    enum Source: Equatable {
        case bundleIconFile
        case workspace
        case pinned
        case placeholder
    }

    static let shared = AppIconRenderer()

    private let cache = NSCache<NSString, NSImage>()
    private let renderedSize = NSSize(width: 64, height: 64)
    private let locator: AppLocator
    private let pinnedDirectory: URL
    private let fileManager: FileManager

    init(
        locator: AppLocator = AppLocator(),
        pinnedDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.locator = locator
        self.fileManager = fileManager
        self.pinnedDirectory = pinnedDirectory ?? Self.defaultPinnedDirectory(fileManager: fileManager)
    }

    func icon(for binding: AppBinding, appearanceName: NSAppearance.Name) -> NSImage {
        resolveIcon(for: binding, appearanceName: appearanceName).image
    }

    func resolveIcon(for binding: AppBinding, appearanceName: NSAppearance.Name) -> (image: NSImage, source: Source) {
        let cacheKey = "\(binding.bundleIdentifier)|\(binding.appPath)|\(appearanceName.rawValue)" as NSString
        if let cachedIcon = cache.object(forKey: cacheKey) {
            return (cachedIcon, .workspace)
        }

        if let appURL = locator.resolve(binding) {
            let (sourceIcon, source) = sourceIcon(forAppAt: appURL)
            let rendered = render(sourceIcon, appearanceName: appearanceName)
            cache.setObject(rendered, forKey: cacheKey)
            pin(rendered, for: binding, appearanceName: appearanceName)
            return (rendered, source)
        }

        // Not cached: once the app is reachable again, its real icon takes over.
        if let pinnedIcon = pinnedIcon(for: binding, appearanceName: appearanceName) {
            return (pinnedIcon, .pinned)
        }
        return (NSWorkspace.shared.icon(for: .applicationBundle), .placeholder)
    }

    private func sourceIcon(forAppAt appURL: URL) -> (NSImage, Source) {
        if let iconFileURL = Self.bundleIconFileURL(forAppAt: appURL),
           let image = NSImage(contentsOf: iconFileURL) {
            return (image, .bundleIconFile)
        }
        return (NSWorkspace.shared.icon(forFile: appURL.path), .workspace)
    }

    /// The bundle's `.icns`, but only for apps without an asset-catalog icon
    /// (`CFBundleIconName`), whose system-styled icon must come from Icon Services.
    static func bundleIconFileURL(forAppAt appURL: URL) -> URL? {
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: infoURL),
              info["CFBundleIconName"] == nil,
              let iconFile = info["CFBundleIconFile"] as? String,
              !iconFile.isEmpty else {
            return nil
        }

        let fileName = (iconFile as NSString).pathExtension.isEmpty ? "\(iconFile).icns" : iconFile
        let url = appURL.appendingPathComponent("Contents/Resources/\(fileName)")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func render(_ sourceIcon: NSImage, appearanceName: NSAppearance.Name) -> NSImage {
        guard let appearance = NSAppearance(named: appearanceName) else { return sourceIcon }

        let renderedIcon = NSImage(size: renderedSize)
        appearance.performAsCurrentDrawingAppearance {
            renderedIcon.lockFocus()
            defer { renderedIcon.unlockFocus() }

            NSGraphicsContext.current?.imageInterpolation = .high
            sourceIcon.draw(
                in: NSRect(origin: .zero, size: renderedSize),
                from: .zero,
                operation: .copy,
                fraction: 1
            )
        }
        renderedIcon.isTemplate = false
        return renderedIcon
    }

    // MARK: - Pinned copies

    private func pinnedURL(for binding: AppBinding, appearanceName: NSAppearance.Name) -> URL {
        let safeIdentifier = binding.bundleIdentifier.replacingOccurrences(of: "/", with: "_")
        let suffix = appearanceName == .darkAqua ? "dark" : "light"
        return pinnedDirectory.appendingPathComponent("\(safeIdentifier)-\(suffix).png")
    }

    private func pin(_ image: NSImage, for binding: AppBinding, appearanceName: NSAppearance.Name) {
        guard let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            return
        }
        do {
            try fileManager.createDirectory(at: pinnedDirectory, withIntermediateDirectories: true)
            try png.write(to: pinnedURL(for: binding, appearanceName: appearanceName), options: .atomic)
        } catch {
            NSLog("keyharbor failed to pin icon for %@: %@", binding.bundleIdentifier, error.localizedDescription)
        }
    }

    private func pinnedIcon(for binding: AppBinding, appearanceName: NSAppearance.Name) -> NSImage? {
        NSImage(contentsOf: pinnedURL(for: binding, appearanceName: appearanceName))
    }

    private static func defaultPinnedDirectory(fileManager: FileManager) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("keyharbor", isDirectory: true)
            .appendingPathComponent("icons", isDirectory: true)
    }
}
