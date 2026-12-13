//
//  RainView.swift
//  rain
//
//  Screen saver entry point. Hosts a CAMetalLayer and drives RainRenderer.
//

import ScreenSaver
import QuartzCore
import Metal
import notify
import os

// The Objective-C name must differ from the original Rain's `RainView`: both savers can be
// loaded into the same legacyScreenSaver process, and the first class registered would win.
@objc(RainscreenView)
final class RainView: ScreenSaverView {

    /// legacyScreenSaver creates a new view on every activation without releasing
    /// the old ones, so live instances are tracked to shut stale ones down.
    private static let instances = NSHashTable<RainView>.weakObjects()

    /// One activation spans every display: all screens started within a few seconds
    /// of the first one share the seed, so they show the same randomly built scene.
    /// The window is fixed from the first screen's start — it must not slide, or a
    /// long-lived host process would keep handing out the same seed forever.
    private static var sharedSeed: UInt64 = 0
    private static var sharedSeedStart: CFTimeInterval = -1_000

    private static func activationSeed() -> UInt64 {
        let now = CACurrentMediaTime()
        if now - sharedSeedStart > 3 {
            sharedSeed = UInt64.random(in: 1...UInt64.max)
            sharedSeedStart = now
        }
        return sharedSeed
    }

    /// This run's seed, taken once when the run starts.
    private var runSeed: UInt64?

    /// The seed this view builds its world from: the activation's shared seed, so all
    /// displays show the same scene, or — with "Different view on each display" — that
    /// seed mixed with the display's own number, so each one gets its own random take.
    private func worldSeed() -> UInt64 {
        let base = runSeed ?? UInt64.random(in: 1...UInt64.max)
        guard !isPreview, RainOptions.differentViews, let id = displayID else { return base }
        var z = base &+ UInt64(id) &* 0x9E37_79B9_7F4A_7C15          // splitmix64 step
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return (z ^ (z >> 31)) | 1
    }

    /// The display this view is on (nil while it is not in a window yet).
    private var displayID: UInt32? {
        (window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Set by Rainscreen Wallpaper: the view is the wallpaper, so "Last Screen" is the desktop
    /// picture itself, read from its file. No snapshot, and no Screen Recording permission.
    static var usesDesktopPicture = false

    private let metalLayer = CAMetalLayer()
    private var renderer: RainRenderer?
    private var lastTimestamp: CFTimeInterval = 0
    private var halted = false
    private var optionNotificationTokens: [Int32] = []

    /// Saving energy (on battery / Low Power Mode, with the option on): 30 fps, 75 % resolution.
    private var economy = false
    private var frameCount: UInt64 = 0

    /// Intel integrated graphics: economy always on (see PowerState.isWeakGPU).
    private lazy var weakGPU = PowerState.isWeakGPU(metalLayer.device)

    /// Dynamic resolution: if the GPU can't keep up, draw fewer pixels (down to half the
    /// resolution), and climb back slowly once it has room again. 1 on any Mac with headroom.
    private var dynamicScale: CGFloat = 1
    private var scaleCooldown = 0
    private var roomyChecks = 0

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    deinit {
        for token in optionNotificationTokens { notify_cancel(token) }
        DistributedNotificationCenter.default().removeObserver(self)
    }

    private func commonInit() {
        animationTimeInterval = 1.0 / 60.0

        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.pixelFormat = .bgra8Unorm_srgb
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.maximumDrawableCount = 3
        metalLayer.backgroundColor = NSColor.black.cgColor
        wantsLayer = true
        updateDrawableSize()

        Self.instances.add(self)

        // legacyScreenSaver (macOS 14+) does not reliably call stopAnimation;
        // this notification is the dependable "dismissed" signal.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(screenSaverWillStop(_:)),
            name: Notification.Name("com.apple.screensaver.willstop"),
            object: nil)

        // System Settings can run the options sheet and the preview in separate
        // legacyScreenSaver processes; preferences alone do not reach the live view.
        observeOptionChanges()
    }

    private func observeOptionChanges() {
        for key in RainOptionNotification.keys {
            var token: Int32 = 0
            let status = notify_register_dispatch(RainOptionNotification.name(for: key),
                                                  &token, DispatchQueue.main) { [weak self] _ in
                self?.applyOptionsChange(key)
            }
            if status == 0 { optionNotificationTokens.append(token) }
        }
    }

    // MARK: - Layer

    override func makeBackingLayer() -> CALayer { metalLayer }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { /* Metal renders into the layer */ }
    override func draw(_ rect: NSRect) { /* Metal renders into the layer */ }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
        // saving energy or a struggling GPU: fewer pixels, and the layer scales them up to fill the display
        let k = (economy ? (weakGPU ? PowerState.weakGPUScale : PowerState.economyScale) : 1) * dynamicScale
        metalLayer.drawableSize = CGSize(width: max(1, (bounds.width * scale * k).rounded()),
                                         height: max(1, (bounds.height * scale * k).rounded()))
    }

    // MARK: - Animation

    override func startAnimation() {
        super.startAnimation()
        // A fresh run makes an older instance stale only on the same display —
        // with several displays, each one has its own live instance.
        if !isPreview, let mine = displayID {
            for view in Self.instances.allObjects
            where view !== self && !view.isPreview && view.displayID == mine {
                view.shutDown()
            }
        }
        halted = false
        lastTimestamp = 0
        runSeed = isPreview ? UInt64.random(in: 1...UInt64.max) : Self.activationSeed()
        // A preview host can outlive the options sheet process, so re-read the
        // preferences at the start of every run instead of trusting its cache.
        RainOptions.refresh()
        ensureRenderer()
    }

    override func stopAnimation() {
        super.stopAnimation()
        shutDown()
    }

    override func animateOneFrame() {
        guard !halted else { return }
        if frameCount % 30 == 0 {            // twice a second is plenty (the setting is read from disk)
            let saving = weakGPU || (RainOptions.powerSaving && PowerState.constrained)
            if saving != economy {
                economy = saving
                dynamicScale = 1
                scaleCooldown = 4
                updateDrawableSize()         // the renderer rebuilds its textures for the new size
            } else {
                adjustResolution()
            }
        }
        frameCount &+= 1
        if economy && frameCount % 2 == 1 { return }   // every other frame: 30 fps
        ensureRenderer()
        guard let renderer else { return }
        let now = CACurrentMediaTime()
        let dt = lastTimestamp == 0 ? 1.0 / 60.0 : now - lastTimestamp
        lastTimestamp = now
        renderer.render(dt: Float(min(max(dt, 0.0), 0.1)))
    }

    /// Checked twice a second: the frame's GPU time against what the frame rate allows.
    /// The GPU lowers its own clock when it has room, so a busy but fitting GPU is normal;
    /// only a frame that no longer fits at all (over budget) means it can't keep up.
    /// Down quickly (10 % steps), back up slowly (5 %, after 3 s with plenty of room).
    private func adjustResolution() {
        guard !isPreview, let renderer else { return }
        if scaleCooldown > 0 { scaleCooldown -= 1; return }          // let a new size settle first
        let gpu = renderer.gpuFrameTime
        guard gpu > 0 else { return }
        let budget = (economy ? 2.0 : 1.0) / 60.0
        var next = dynamicScale
        if gpu > budget * 1.05 {
            next = max(0.5, dynamicScale - 0.1)
            roomyChecks = 0
        } else if gpu < budget * 0.5 && dynamicScale < 1 {
            roomyChecks += 1
            if roomyChecks >= 6 { next = min(1, dynamicScale + 0.05); roomyChecks = 0 }
        } else {
            roomyChecks = 0
        }
        if abs(next - dynamicScale) > 0.001 {
            dynamicScale = next
            scaleCooldown = 4
            updateDrawableSize()
        }
    }

    /// A new renderer per run also means a new random street every time.
    private func ensureRenderer() {
        guard renderer == nil else { return }
        updateDrawableSize()
        renderer = RainRenderer(layer: metalLayer,
                                bundle: Bundle(for: RainView.self),
                                isPreview: isPreview,
                                scene: RainOptions.scene,
                                worldSeed: worldSeed(),
                                backdrop: backdrop(for: RainOptions.scene))
        renderer?.clockEnabled = RainOptions.showClock
        renderer?.heavyRain = RainOptions.heavyRain
        renderer?.stillCamera = RainOptions.stillCamera
        renderer?.backdropDim = Float(RainOptions.backdropDim)
        renderer?.timeOfDay = RainOptions.timeOfDay
    }

    /// This run's snapshot of the display, taken once: a renderer rebuilt mid-run (an option
    /// changed) must not capture the screen saver's own picture.
    private var screenSnapshot: CGImage?
    private var screenSnapshotTaken = false
    private var screenSnapshotFile: URL?

    /// The picture for the Last Screen and Custom Image scenes. Last Screen without a usable
    /// capture shows the custom image if there is one; with no picture at all the renderer
    /// falls back to the street.
    private func backdrop(for scene: RainScene) -> RainBackdrop? {
        guard scene.isPicture else { return nil }
        if scene == .screen {
            // the wallpaper itself: the desktop picture, straight from its file
            // (with Screen Recording allowed, the snapshot below is the real one, dynamic
            // wallpapers included; the file can be a stand-in for those)
            if Self.usesDesktopPicture, !ScreenBackground.hasPermission,
               let url = ScreenBackground.desktopPicture(for: window?.screen) { return .file(url) }
            if !screenSnapshotTaken {
                screenSnapshotTaken = true
                let display = displayID ?? CGMainDisplayID()
                if !Self.usesDesktopPicture, let shared = ScreenBackground.sharedSnapshot(for: display) {
                    // left by Rainscreen Wallpaper, which may record the screen (this host may not)
                    screenSnapshotFile = shared
                } else {
                    // the small preview sits inside System Settings: show the whole screen there
                    screenSnapshot = ScreenBackground.capture(display: display, below: isPreview ? nil : window)
                }
                rainLog.debug("screen snapshot: \(self.screenSnapshotFile != nil ? "shared file" : self.screenSnapshot.map { "\($0.width)x\($0.height)" } ?? "none", privacy: .public)")
            }
            if let screenSnapshotFile { return .file(screenSnapshotFile) }
            if let screenSnapshot { return .image(screenSnapshot) }
            if let url = ScreenBackground.desktopPicture(for: window?.screen) { return .file(url) }
        }
        return RainOptions.customImage.map { .file($0) }
    }

    /// Stops drawing and releases GPU resources; the view can be restarted later.
    private func shutDown() {
        halted = true
        renderer = nil
        runSeed = nil
        screenSnapshot = nil
        screenSnapshotTaken = false
        screenSnapshotFile = nil
    }

    private func applyOptionsChange(_ key: String) {
        RainOptions.refresh()
        rainLog.debug("options changed: \(key, privacy: .public) (scene now \(RainOptions.scene.rawValue, privacy: .public))")
        switch key {
        case RainOptionKey.showClock:
            renderer?.clockEnabled = RainOptions.showClock
        case RainOptionKey.heavyRain:
            renderer?.heavyRain = RainOptions.heavyRain
        case RainOptionKey.stillCamera:
            renderer?.stillCamera = RainOptions.stillCamera
        case RainOptionKey.backdropDim:
            renderer?.backdropDim = Float(RainOptions.backdropDim)
        case RainOptionKey.timeOfDay:
            renderer?.timeOfDay = RainOptions.timeOfDay
        case RainOptionKey.scene, RainOptionKey.differentViews, RainOptionKey.customImage:
            // These change which world is built, so the next frame starts a new renderer.
            // (This process's own change arrives here too: the sheet doesn't rebuild anything itself.)
            guard renderer != nil else { return }
            renderer = nil
            lastTimestamp = 0
        case RainOptionKey.powerSaving:
            PowerState.invalidate()
        default:
            break                            // every key above is handled; nothing else is posted
        }
    }

    @objc private func screenSaverWillStop(_ note: Notification) {
        // The small thumbnail in System Settings keeps running.
        guard !isPreview else { return }
        shutDown()
    }

    // MARK: - Options

    private static var optionsSheet: RainOptionsSheet?

    override var hasConfigureSheet: Bool { true }

    /// A fresh sheet for every request. Reusing one window is fragile: if System Settings
    /// lost track of the previous one (closed without Done, a preview in between, a
    /// restarted host), handing the same window back silently shows nothing. The old one
    /// is dismissed first and the new one kept alive here until the next request.
    override var configureSheet: NSWindow? {
        rainLog.debug("options sheet requested (previous still visible: \(Self.optionsSheet?.window.isVisible ?? false))")
        if let old = Self.optionsSheet, !old.isDismissed { old.dismiss() }
        let sheet = RainOptionsSheet()
        Self.optionsSheet = sheet
        // every live view in this process (the thumbnail in System Settings included) reacts
        // immediately; other processes follow through the option's notification
        sheet.onClockChange = { on in
            for view in RainView.instances.allObjects { view.renderer?.clockEnabled = on }
        }
        sheet.onStillCameraChange = { on in
            for view in RainView.instances.allObjects { view.renderer?.stillCamera = on }
        }
        sheet.onHeavyRainChange = { on in
            for view in RainView.instances.allObjects { view.renderer?.heavyRain = on }
        }
        sheet.onPowerSavingChange = { _ in
            PowerState.invalidate()          // takes effect on the next frame
        }
        // Scene and "different view on each display" rebuild the world: that is left to the
        // option's notification (see applyOptionsChange), which reaches every process, this
        // one included, so doing it here as well would rebuild twice.
        // System Settings sometimes hands the host a window that never reaches the screen
        // (after the Screen Saver panel was closed and opened again). A sheet begun on it is
        // invisible and System Settings waits for it for ever. If the sheet has not appeared
        // shortly after it was asked for, the menu bar app is asked to show the options instead.
        // (The small preview in that panel stays black in the same situation; nothing a
        // screen saver does can reach a window that is never shown.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak sheet] in
            guard let sheet, !sheet.isDismissed, Self.optionsSheet === sheet, !Self.usesDesktopPicture else { return }
            // A sheet that works is visible, like the host window it hangs on; on a dead host
            // neither is (the window server's own list cannot tell: it never shows this
            // process's windows, they are drawn inside System Settings).
            let window = sheet.window
            let hostVisible = window.sheetParent?.occlusionState.contains(.visible) ?? false
            guard !window.occlusionState.contains(.visible), !hostVisible else { return }
            rainLog.info("options sheet never appeared on screen: handing over to Rainscreen Wallpaper")
            sheet.handOverToApp()
        }
        return sheet.window
    }
}
