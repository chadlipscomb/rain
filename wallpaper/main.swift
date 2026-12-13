//
//  main.swift
//  Rainscreen Wallpaper
//
//  Runs the screen saver's view as a live wallpaper: one borderless window per display,
//  just above the desktop picture and below the desktop icons. With the Last Screen scene
//  the snapshot is taken from underneath that window, so the rain falls over your own
//  wallpaper. Lives in the menu bar; options are the screen saver's own sheet.
//

import AppKit
import ScreenSaver
import ServiceManagement

final class WallpaperController: NSObject, NSApplicationDelegate {
    private var windows: [NSWindow] = []
    private var statusItem: NSStatusItem?
    private var optionsWindow: NSWindow?
    private var optionsOwner: ScreenSaverView?
    private let loginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause(_:)), keyEquivalent: "")
    private var paused = UserDefaults.standard.bool(forKey: "WallpaperHidden")
    private let launched = Date()
    private var generation = 0

    private let shareItem = NSMenuItem(title: "Use These Options for the Screen Saver", action: #selector(toggleShare(_:)), keyEquivalent: "")
    private static let shareKey = "ShareWithScreenSaver"
    private let snapshotItem = NSMenuItem(title: "Show My Screen in the Screen Saver", action: #selector(toggleSnapshots(_:)), keyEquivalent: "")
    private static let snapshotKey = "ShareSnapshots"
    private let permissionItem = NSMenuItem(title: "Allow Screen Recording… (for your real wallpaper)", action: #selector(askPermission(_:)), keyEquivalent: "")
    private var snapshotTimer: Timer?
    private var lastSnapshot = Date.distantPast
    private var screenSaverRunning = false
    private var screenLocked = false

    func applicationDidFinishLaunching(_ notification: Notification) {

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = DropIcon.image(size: 18)
        item.button?.toolTip = "Rainscreen"
        let menu = NSMenu()
        let header = NSMenuItem(title: "Wallpaper", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        pauseItem.target = self
        menu.addItem(pauseItem)
        menu.addItem(withTitle: "New Rain", action: #selector(reload(_:)), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "Options…", action: #selector(showOptions(_:)), keyEquivalent: ",").target = self
        permissionItem.target = self
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        let saverHeader = NSMenuItem(title: "Screen Saver", action: nil, keyEquivalent: "")
        saverHeader.isEnabled = false
        menu.addItem(saverHeader)
        menu.addItem(withTitle: "Start Screen Saver", action: #selector(startScreenSaver(_:)), keyEquivalent: "s").target = self
        shareItem.target = self
        menu.addItem(shareItem)
        snapshotItem.target = self
        snapshotItem.toolTip = "Keeps a recent picture of your screen for the Last Screen scene. Needs Screen Recording permission."
        menu.addItem(snapshotItem)
        menu.addItem(withTitle: "Screen Saver Settings…", action: #selector(openScreenSaverSettings(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Rainscreen Wallpaper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.delegate = self
        item.menu = menu
        statusItem = item

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(saverStarted(_:)), name: Notification.Name("com.apple.screensaver.didstart"), object: nil)
        dnc.addObserver(self, selector: #selector(saverStarted(_:)), name: Notification.Name("com.apple.screensaver.willstart"), object: nil)
        dnc.addObserver(self, selector: #selector(saverEnded(_:)), name: Notification.Name("com.apple.screensaver.didstop"), object: nil)
        dnc.addObserver(self, selector: #selector(locked(_:)), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(unlocked(_:)), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        updateSnapshotTimer()

        rebuild()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(screensChanged(_:)),
                       name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // The view shuts itself down whenever the real screen saver stops (it listens for
        // that as a screen saver must); bring the wallpaper back afterwards.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenSaverStopped(_:)),
            name: Notification.Name("com.apple.screensaver.didstop"), object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenSaverStopped(_:)),
            name: Notification.Name("com.apple.screensaver.willstop"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screenSaverStopped(_:)),
            name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    /// One window per display, torn down and built again whenever the displays change.
    private func rebuild() {
        for w in windows {
            (w.contentView as? ScreenSaverView)?.stopAnimation()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: w)
            w.orderOut(nil)
        }
        windows = NSScreen.screens.map { screen in
            let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            w.backgroundColor = .black     // an empty clear window is not on screen yet, and has nothing below it
            w.setFrame(screen.frame, display: false)
            w.contentView = RainView(frame: NSRect(origin: .zero, size: screen.frame.size), isPreview: false)
            if !paused { w.orderFront(nil) }
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged(_:)),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: w)
            return w
        }
        generation += 1
        let current = generation
        guard !paused else { return }
        // The Last Screen snapshot is "everything below this window". The window server needs
        // a moment to place a new window; asked too early, it hands back the whole screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, self.generation == current, !self.paused else { return }
            for w in self.windows where w.occlusionState.contains(.visible) {
                (w.contentView as? ScreenSaverView)?.startAnimation()
            }
        }
    }

    /// Nothing is drawn for a display whose desktop is completely covered (a full-screen app).
    @objc private func occlusionChanged(_ note: Notification) {
        guard !paused, let w = note.object as? NSWindow, let view = w.contentView as? ScreenSaverView else { return }
        let visible = w.occlusionState.contains(.visible)
        if visible && !view.isAnimating { view.startAnimation() }
        if !visible && view.isAnimating { view.stopAnimation() }
    }

    @objc private func screensChanged(_ note: Notification) { rebuild() }

    @objc private func screenSaverStopped(_ note: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, !self.paused else { return }
            self.rebuild()
        }
    }

    @objc private func reload(_ sender: Any?) { rebuild() }

    @objc private func togglePause(_ sender: Any?) {
        paused.toggle()
        UserDefaults.standard.set(paused, forKey: "WallpaperHidden")
        if paused {
            for w in windows { (w.contentView as? ScreenSaverView)?.stopAnimation(); w.orderOut(nil) }
        } else {
            rebuild()
        }
    }

    /// rainscreen://options — the screen saver asks for the options when System Settings
    /// cannot show its own sheet. If that is what launched the app for the very first time,
    /// nobody asked for a wallpaper: keep the rain hidden until it is switched on in the menu.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: { $0.scheme == "rainscreen" }) else { return }
        if -launched.timeIntervalSinceNow < 3, UserDefaults.standard.object(forKey: "WallpaperHidden") == nil, !paused {
            togglePause(nil)
        }
        showOptions(nil)
    }

    @objc private func showOptions(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        if let open = optionsWindow, open.isVisible { open.makeKeyAndOrderFront(nil); return }
        let owner = (windows.first?.contentView as? ScreenSaverView) ?? RainView(frame: .zero, isPreview: true)
        guard let sheet = owner?.configureSheet else { return }
        optionsOwner = owner
        optionsWindow = sheet
        sheet.title = "Rainscreen Wallpaper"
        sheet.level = .floating
        sheet.center()
        sheet.makeKeyAndOrderFront(nil)
    }

    @objc private func startScreenSaver(_ sender: Any?) {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
    }

    @objc private func openScreenSaverSettings(_ sender: Any?) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Snapshots for the screen saver's Last Screen

    private var sharesSnapshots: Bool { UserDefaults.standard.bool(forKey: Self.snapshotKey) }

    @objc private func saverStarted(_ note: Notification) { screenSaverRunning = true }
    @objc private func saverEnded(_ note: Notification) { screenSaverRunning = false }
    @objc private func locked(_ note: Notification) { screenLocked = true }
    @objc private func unlocked(_ note: Notification) { screenLocked = false }

    /// Without Screen Recording the app cannot see the wallpaper under its own window and
    /// uses the desktop picture's file, which is only a stand-in for dynamic wallpapers.
    @objc private func askPermission(_ sender: Any?) {
        if !ScreenBackground.requestPermission(),
           let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleSnapshots(_ sender: Any?) {
        if sharesSnapshots {
            UserDefaults.standard.set(false, forKey: Self.snapshotKey)
            ScreenBackground.removeSharedSnapshots()
        } else {
            UserDefaults.standard.set(true, forKey: Self.snapshotKey)
            if !ScreenBackground.hasPermission, !ScreenBackground.requestPermission() {
                let alert = NSAlert()
                alert.messageText = "Allow Screen Recording for Rainscreen Wallpaper"
                alert.informativeText = "Turn on Rainscreen Wallpaper under Privacy & Security → Screen & System Audio Recording, then quit and reopen it. Until then the screen saver shows your desktop picture."
                alert.addButton(withTitle: "Open Settings")
                alert.addButton(withTitle: "Later")
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn,
                   let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        updateSnapshotTimer()
    }

    private func updateSnapshotTimer() {
        snapshotTimer?.invalidate()
        snapshotTimer = nil
        guard sharesSnapshots else { return }
        snapshotTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.snapshotIfDue() }
    }

    /// The screen saver wants what was on screen just before it started. Nobody announces
    /// that moment in time, so a snapshot is kept fresh while the Mac sits idle: one when
    /// the keyboard and mouse have been quiet for 15 s, then one every 30 s until the
    /// screen saver or the lock screen takes over.
    private func snapshotIfDue() {
        guard sharesSnapshots, !screenSaverRunning, !screenLocked, ScreenBackground.hasPermission else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idle >= 15, -lastSnapshot.timeIntervalSinceNow >= 30 else { return }
        lastSnapshot = Date()
        ScreenBackground.writeSharedSnapshots()
    }

    @objc private func toggleShare(_ sender: Any?) {
        let on = !RainOptions.sharesWithScreenSaver
        UserDefaults.standard.set(on, forKey: Self.shareKey)
        RainOptions.sharesWithScreenSaver = on
    }

    @objc private func toggleLogin(_ sender: Any?) {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change Open at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

extension WallpaperController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        pauseItem.title = paused ? "Show Rain" : "Hide Rain"
        shareItem.state = RainOptions.sharesWithScreenSaver ? .on : .off
        snapshotItem.state = sharesSnapshots ? .on : .off
        permissionItem.isHidden = ScreenBackground.hasPermission
    }
}

/// The menu bar icon: a raindrop that bends the light like a bead of water on glass —
/// dark where it looks up, bright along its lower rim, with a thin colour fringe at the edge.
enum DropIcon {
    static func image(size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            let w = r.width, h = r.height
            let cx = w / 2, rad = w * 0.31, cy = rad + h * 0.07
            let tip = NSPoint(x: cx, y: h * 0.97)
            let drop = NSBezierPath()
            drop.move(to: tip)
            drop.curve(to: NSPoint(x: cx + rad, y: cy),
                       controlPoint1: NSPoint(x: cx + rad * 0.22, y: h * 0.76),
                       controlPoint2: NSPoint(x: cx + rad, y: cy + rad * 0.95))
            drop.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: rad, startAngle: 0, endAngle: 180, clockwise: true)
            drop.curve(to: tip,
                       controlPoint1: NSPoint(x: cx - rad, y: cy + rad * 0.95),
                       controlPoint2: NSPoint(x: cx - rad * 0.22, y: h * 0.76))
            drop.close()

            // colour fringe: the edge splits the light a little
            for (dx, color) in [(-0.032, NSColor(red: 0.1, green: 0.95, blue: 1, alpha: 0.75)),
                                (0.032, NSColor(red: 1, green: 0.35, blue: 0.85, alpha: 0.65))] {
                let fringe = drop.copy() as! NSBezierPath
                fringe.transform(using: AffineTransform(translationByX: w * dx, byY: 0))
                color.setStroke()
                fringe.lineWidth = w * 0.055
                fringe.stroke()
            }

            // body: a drop is an upside-down lens, dark sky at the bottom of the view ends up on top
            NSGradient(colors: [NSColor(red: 0.45, green: 0.86, blue: 1.0, alpha: 0.95),
                                NSColor(red: 0.16, green: 0.52, blue: 0.95, alpha: 0.95),
                                NSColor(red: 0.07, green: 0.22, blue: 0.62, alpha: 0.95)],
                       atLocations: [0, 0.5, 1], colorSpace: .sRGB)?.draw(in: drop, angle: 90)

            NSGraphicsContext.saveGraphicsState()
            drop.addClip()
            // light gathered along the lower rim
            let rim = NSBezierPath()
            rim.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: rad * 0.68, startAngle: 205, endAngle: 335)
            rim.lineWidth = rad * 0.3
            rim.lineCapStyle = .round
            NSColor(white: 1, alpha: 0.6).setStroke()
            rim.stroke()
            // a window's reflection, upper left
            let glint = NSBezierPath(ovalIn: NSRect(x: cx - rad * 0.62, y: cy + rad * 0.25, width: rad * 0.42, height: rad * 0.62))
            NSColor(white: 1, alpha: 0.9).setFill()
            glint.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSColor(white: 1, alpha: 0.55).setStroke()
            drop.lineWidth = w * 0.035
            drop.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}

// Set before anything can ask for a view or the options: a rainscreen:// link that launches
// the app is delivered ahead of applicationDidFinishLaunching.
UserDefaults.standard.register(defaults: ["ShareWithScreenSaver": true])
RainView.usesDesktopPicture = true
RainOptions.sharesWithScreenSaver = UserDefaults.standard.bool(forKey: "ShareWithScreenSaver")

let app = NSApplication.shared
let controller = WallpaperController()
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
