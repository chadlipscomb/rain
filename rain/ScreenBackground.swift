//
//  ScreenBackground.swift
//  rain
//
//  The two photo backgrounds that are not built in:
//   • Last Screen  – a snapshot of whatever the display showed when the screen saver took over
//   • Custom Image – a picture chosen in Options
//

import AppKit
import ImageIO
import CoreGraphics

/// Where the renderer gets the picture behind the glass from.
enum RainBackdrop {
    case image(CGImage)
    case file(URL)
}

enum ScreenBackground {

    // CGWindowListCreateImage is marked unavailable in the macOS 15+ SDK (in favour of
    // ScreenCaptureKit), but it is still exported and is the only call that can say
    // "everything underneath this window" synchronously, which is exactly what a screen
    // saver needs: its own window already covers the display by the time it starts.
    private typealias WindowListCreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let createImage: WindowListCreateImage? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(sym, to: WindowListCreateImage.self)
    }()

    private static let onScreenOnly: UInt32 = 1 << 0          // kCGWindowListOptionOnScreenOnly
    private static let onScreenBelowWindow: UInt32 = 1 << 2   // kCGWindowListOptionOnScreenBelowWindow
    private static let nominalResolution: UInt32 = 1 << 4     // kCGWindowImageNominalResolution

    /// The display's contents underneath `window` (the screen saver's own), at one pixel per
    /// point: the scene is drawn at half resolution anyway. Without a window, the whole screen.
    ///
    /// Without the Screen Recording permission macOS hands back the desktop picture only
    /// (no windows of other apps). Returns nil when nothing useful could be captured.
    static func capture(display: CGDirectDisplayID, below window: NSWindow?) -> CGImage? {
        guard let createImage else { return nil }
        let bounds = CGDisplayBounds(display)
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        var image: CGImage?
        if let number = window?.windowNumber, number > 0 {
            image = createImage(bounds, onScreenBelowWindow, UInt32(number), nominalResolution)?.takeRetainedValue()
        }
        if image == nil || isBlank(image!) {
            // the preview in System Settings, or a host that puts a shield under the saver
            guard window == nil else { return nil }
            image = createImage(bounds, onScreenOnly, 0, nominalResolution)?.takeRetainedValue()
        }
        guard let image, image.width > 8, image.height > 8, !isBlank(image) else { return nil }
        return image
    }

    /// True when the app may see other apps' windows (otherwise a capture is the desktop picture alone).
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system's Screen Recording prompt (once per host; afterwards it does nothing).
    @discardableResult
    static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    /// An all-black capture means there was nothing to see (a shield window, a sleeping display).
    private static func isBlank(_ image: CGImage) -> Bool {
        let w = 32, h = 32
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var brightest: UInt8 = 0
        for i in stride(from: 0, to: px.count, by: 4) {
            brightest = max(brightest, px[i], px[i + 1], px[i + 2])
        }
        return brightest < 6
    }

    // MARK: - Snapshots handed over by the menu bar app

    // The screen saver host is sandboxed and macOS never lets it record the screen: its
    // request does not even reach the permission system. Rainscreen Wallpaper is an ordinary
    // app that can be allowed to, so it keeps a recent snapshot of every display in a folder
    // the host may read, and the screen saver uses that for Last Screen.

    /// The real home folder: inside the sandbox `NSHomeDirectory()` is the container.
    static var sharedDirectory: URL? {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: dir))
            .appendingPathComponent("Library/Application Support/Rainscreen", isDirectory: true)
    }

    private static func sharedSnapshotFile(for display: CGDirectDisplayID) -> URL? {
        sharedDirectory?.appendingPathComponent("last-screen-\(display).jpg")
    }

    /// A snapshot the menu bar app left for this display, unless it is stale.
    static func sharedSnapshot(for display: CGDirectDisplayID, maxAge: TimeInterval = 6 * 3600) -> URL? {
        guard let file = sharedSnapshotFile(for: display),
              let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
              let date = attrs[.modificationDate] as? Date, -date.timeIntervalSinceNow < maxAge else { return nil }
        return file
    }

    /// Captures every display and leaves the pictures for the screen saver (the menu bar app only).
    static func writeSharedSnapshots() {
        guard let createImage, let dir = sharedDirectory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  let file = sharedSnapshotFile(for: id),
                  let image = createImage(CGDisplayBounds(id), onScreenOnly, 0, nominalResolution)?.takeRetainedValue(),
                  !isBlank(image),
                  let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            CGImageDestinationFinalize(dest)
        }
    }

    /// Removes the snapshots (sharing was turned off).
    static func removeSharedSnapshots() {
        guard let dir = sharedDirectory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.lastPathComponent.hasPrefix("last-screen-") { try? FileManager.default.removeItem(at: f) }
    }

    /// The desktop picture's file for a screen, when it is a plain readable image.
    static func desktopPicture(for screen: NSScreen?) -> URL? {
        guard let screen = screen ?? NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue,
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }

    // MARK: - Custom image

    /// Chosen pictures are copied here, into the screen saver host's own container: the
    /// options sheet and the saver can run in different processes, and a copy stays
    /// readable whatever happens to the original (moved, on an unplugged disk, in a
    /// folder the host is not allowed into).
    private static var storeDirectory: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("Rain", isDirectory: true)
    }

    /// Copies `source` into the store and returns where it now lives (or `source` itself if
    /// the copy failed: the host can read most of the disk). Older copies are removed.
    static func adopt(_ source: URL) -> URL {
        let fm = FileManager.default
        guard let dir = storeDirectory else { return source }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            // a new name every time, so a renderer never mistakes it for the previous picture
            let ext = source.pathExtension.isEmpty ? "img" : source.pathExtension
            let target = dir.appendingPathComponent("custom-\(Int(Date().timeIntervalSince1970)).\(ext)")
            try? fm.removeItem(at: target)
            try fm.copyItem(at: source, to: target)
            for old in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            where old.lastPathComponent.hasPrefix("custom-") && old.lastPathComponent != target.lastPathComponent {
                try? fm.removeItem(at: old)
            }
            return target
        } catch {
            NSLog("RainGlass: cannot copy \(source.lastPathComponent): \(error)")
            return source
        }
    }
}
