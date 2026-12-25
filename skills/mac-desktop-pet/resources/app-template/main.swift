// main.swift: macOS 13+ AppKit desktop puppy host.
// Zero networking, zero keylogging, alpha-accurate click-through, notch-safe fullscreen detection.
import AppKit
import ApplicationServices
import Carbon
import ServiceManagement

final class PuppyWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PuppyView: NSView, NSDraggingSource {
    weak var app: AppDelegate?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let app = app, let g = NSGraphicsContext.current?.cgContext else { return }
        let carriedImg = app.brain.isCarryingDownload ? app.carriedCGImage : nil
        app.rig.draw(
            in: g,
            bounds: bounds,
            action: app.brain.action,
            t: app.brain.t,
            left: app.brain.left,
            trick: app.brain.activeTrick,
            grabbingDownload: app.brain.deliveryPhase == .grabbing,
            carriedImage: carriedImg,
            carriedCount: app.brain.deliveryCount
        )
    }

    override func mouseDown(with event: NSEvent) { app?.pressed(event: event) }
    override func mouseDragged(with event: NSEvent) { app?.dragged(event: event) }
    override func mouseUp(with event: NSEvent) { app?.released() }
    override func rightMouseDown(with event: NSEvent) {
        guard let app = app else { return }
        NSMenu.popUpContextMenu(app.makeMenu(), with: event, for: self)
    }

    // Read-only rule: dragging a delivered file from his mouth offers COPY ONLY.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .copy
    }
}

enum AppNote {
    static let toggle = Notification.Name("DesktopPuppyToggle")
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let shared = AppDelegate()

    var brain: Brain!
    let rig = SpriteRig()
    let watcher = DownloadsWatcher()
    let fan = DownloadsFanController()

    private(set) var carriedURL: URL?
    private(set) var carriedImage: NSImage?
    var carriedCGImage: CGImage? {
        carriedImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private var window: PuppyWindow!
    private var view: PuppyView!
    private var status: NSStatusItem!
    private var screenFrame: NSRect = .zero

    private var hidden = false
    private var covered = false
    private var gesture = PressGesture()
    private var holdTimer: Timer?
    private var pressingCarried = false
    private var draggedCarried = false
    private var pressAt = NSPoint.zero
    private var pressOrigin = NSPoint.zero

    private var timer: Timer?
    private var currentTimerFPS: Double = 0
    private var lastUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var lastWallSleep: Date?
    private var lastCoverCheck: TimeInterval = 0
    private var lastHourCheck: TimeInterval = -999
    private var cachedHour: Double = 12.0

    private var globalMoveMonitor: Any?
    private var localMoveMonitor: Any?
    private var hotKey: EventHotKeyRef?
    private var hotKeyRegistered = false

    private var scale: Double { brain.memory.size }
    private var windowSide: Double { SpriteRig.baseSize * scale }

    private var screen: NSScreen? {
        NSScreen.screens.first { $0.frame == screenFrame } ?? NSScreen.screens.first
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        var memory = Memory()
        if let d = UserDefaults.standard.data(forKey: "memory"),
           let m = try? JSONDecoder().decode(Memory.self, from: d) {
            memory = m
        }

        let startScreen = NSScreen.screens.first
        screenFrame = startScreen?.frame ?? .zero
        let area = startScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        brain = Brain(x: Double(area.minX) + memory.favourite * Double(area.width), memory: memory)

        view = PuppyView(frame: .zero)
        view.app = self

        window = PuppyWindow(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.contentView = view

        resize()
        checkFullScreen()
        syncVisibility()

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.title = "🐶"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu

        NotificationCenter.default.addObserver(self, selector: #selector(toggleHidden), name: AppNote.toggle, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        ws.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            Task { @MainActor in self?.updateHitTest() }
        }
        localMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] ev in
            Task { @MainActor in self?.updateHitTest() }
            return ev
        }

        registerHotKey()
        watcher.start { [weak self] batch in
            Task { @MainActor in self?.handleNewDownloads(batch) }
        }
        lastUptime = ProcessInfo.processInfo.systemUptime
        ensureTimer(fps: targetFPS(idle: idleSeconds()))
    }

    func applicationWillTerminate(_ notification: Notification) {
        remember()
        watcher.stop()
        fan.close(restoreFocus: false)
        holdTimer?.invalidate()
        timer?.invalidate()
        if let m = globalMoveMonitor { NSEvent.removeMonitor(m) }
        if let m = localMoveMonitor { NSEvent.removeMonitor(m) }
    }

    private func handleNewDownloads(_ batch: [URL]) {
        guard let newest = batch.first, brain.memory.bringDownloads else { return }
        carriedURL = newest
        ThumbnailCache.shared.thumbnail(for: newest, size: CGSize(width: 64, height: 64)) { [weak self] img in
            self?.carriedImage = img
            self?.view.needsDisplay = true
        }
        let now = ProcessInfo.processInfo.systemUptime
        let visible = !hidden && !covered
        brain.onNewDownload(count: batch.count, senses: senses(idle: idleSeconds(), now: now), visible: visible)
        ensureTimer(fps: targetFPS(idle: idleSeconds()))
    }

    // MARK: - Clock & Battery-Friendly Scheduling

    private func targetFPS(idle: Double) -> Double {
        if hidden { return 0 }
        if covered { return 1 }
        if idle > 600 { return 1 }
        return brain.fps
    }

    private func ensureTimer(fps: Double) {
        if fps <= 0 {
            timer?.invalidate()
            timer = nil
            currentTimerFPS = 0
            return
        }
        if abs(fps - currentTimerFPS) < 0.01, timer != nil { return }
        timer?.invalidate()
        currentTimerFPS = fps
        let interval = 1.0 / fps
        let t = Timer(timeInterval: interval, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        t.tolerance = fps >= 30 ? 0.0 : interval * 0.15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = max(0, now - lastUptime)
        lastUptime = now

        let idle = idleSeconds()
        brain.update(dt, senses(idle: idle, now: now))
        if !brain.isCarryingDownload && brain.deliveryPhase == .none && brain.pendingDeliveryCount == 0 {
            carriedURL = nil
            carriedImage = nil
        }

        if !gesture.dragging { place() }
        if now - lastCoverCheck >= 2.0 {
            lastCoverCheck = now
            checkFullScreen()
        }
        if !covered && !hidden {
            view.needsDisplay = true
            updateHitTest()
        }
        ensureTimer(fps: targetFPS(idle: idle))
    }

    // MARK: - Senses & System Events

    private func idleSeconds() -> Double {
        guard let any = CGEventType(rawValue: UInt32.max) else { return 0 }
        let s = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
        return s.isFinite && s >= 0 ? s : 0
    }

    private func currentHour(now: TimeInterval) -> Double {
        if now - lastHourCheck >= 30.0 {
            lastHourCheck = now
            let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
            cachedHour = Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60.0
        }
        return cachedHour
    }

    private func senses(idle: Double, now: TimeInterval) -> Senses {
        let s = screen
        let area = s?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let margin = windowSide * 0.42
        let minX = Double(area.minX) + margin
        let maxX = max(minX, Double(area.maxX) - margin)
        let dlX = s.map { dockDownloadsX(on: $0) }
        return Senses(
            idle: idle,
            hour: currentHour(now: now),
            minX: minX,
            maxX: maxX,
            cursorX: Double(NSEvent.mouseLocation.x),
            scale: scale,
            downloadsX: dlX
        )
    }

    /// Locates the X coordinate of the Downloads stack on the macOS Dock.
    /// Uses Accessibility (AXUIElement) for exact pixel coordinates when already trusted (never prompts),
    /// and falls back cleanly to com.apple.dock UserDefaults + screen geometry.
    private func dockDownloadsX(on s: NSScreen) -> Double {
        if AXIsProcessTrusted(), let exactX = exactAXDockDownloadsX(on: s) {
            return exactX
        }
        let dock = UserDefaults(suiteName: "com.apple.dock")
        let orientation = dock?.string(forKey: "orientation") ?? "bottom"
        if orientation == "left" { return Double(s.visibleFrame.minX) + windowSide * 0.45 }
        if orientation == "right" { return Double(s.visibleFrame.maxX) - windowSide * 0.45 }

        // Bottom Dock: compute centered Dock width and Downloads icon slot (usually right next to Trash)
        let persistentApps = (dock?.array(forKey: "persistent-apps") as? [[String: Any]]) ?? []
        let recentApps = (dock?.bool(forKey: "show-recents") ?? true)
            ? ((dock?.array(forKey: "recent-apps") as? [[String: Any]]) ?? [])
            : []
        let others = (dock?.array(forKey: "persistent-others") as? [[String: Any]]) ?? []

        // Count running regular apps not already pinned in persistent-apps
        var pinnedBundleIDs = Set<String>(["com.apple.finder"])
        for entry in persistentApps {
            if let td = entry["tile-data"] as? [String: Any], let bid = td["bundle-identifier"] as? String {
                pinnedBundleIDs.insert(bid.lowercased())
            }
        }
        let extraRunning = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && !pinnedBundleIDs.contains((app.bundleIdentifier ?? "").lowercased())
        }.count

        // Find Downloads index in persistent-others (default to 0 if not explicitly labeled)
        var dlOtherIdx = 0
        for (i, entry) in others.enumerated() {
            if let td = entry["tile-data"] as? [String: Any],
               let label = td["file-label"] as? String,
               label.localizedCaseInsensitiveContains("download") {
                dlOtherIdx = i
                break
            }
        }

        let leftCount = 1 + persistentApps.count + extraRunning + recentApps.count // Finder + apps + recents
        let rightCount = max(1, others.count) + 1                                  // others + Trash
        let totalSlots = Double(leftCount + rightCount) + 0.5                      // +0.5 for divider
        let dockH = Double(s.visibleFrame.minY - s.frame.minY)
        let rawTile = dock?.double(forKey: "tilesize") ?? 0
        let tile = rawTile > 16 ? rawTile : max(44.0, min(68.0, dockH > 20 ? dockH - 14.0 : 54.0))
        let maxTile = (Double(s.frame.width) * 0.92) / max(1.0, totalSlots)
        let effTile = min(tile, maxTile)
        let dockW = totalSlots * effTile
        let dockStartX = Double(s.frame.midX) - dockW / 2.0
        let dlSlot = Double(leftCount) + 0.5 + Double(dlOtherIdx) + 0.5
        return dockStartX + dlSlot * effTile
    }

    private func exactAXDockDownloadsX(on s: NSScreen) -> Double? {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return nil
        }
        let appEl = AXUIElementCreateApplication(dockApp.processIdentifier)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return nil }

        for child in children {
            var listChildrenRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXChildrenAttribute as CFString, &listChildrenRef) == .success,
                  let items = listChildrenRef as? [AXUIElement] else { continue }
            for item in items {
                var titleRef: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef)
                let title = (titleRef as? String) ?? ""
                if title.localizedCaseInsensitiveContains("download") {
                    var posRef: CFTypeRef?
                    var sizeRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &posRef) == .success,
                       AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &sizeRef) == .success,
                       let posVal = posRef, let sizeVal = sizeRef {
                        var pt = CGPoint.zero
                        var sz = CGSize.zero
                        AXValueGetValue(posVal as! AXValue, .cgPoint, &pt)
                        AXValueGetValue(sizeVal as! AXValue, .cgSize, &sz)
                        let cx = Double(pt.x + sz.width / 2.0)
                        if cx >= Double(s.frame.minX) && cx <= Double(s.frame.maxX) {
                            return cx
                        }
                    }
                }
            }
        }
        return nil
    }

    private func checkFullScreen() {
        guard let s = screen, let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return
        }
        let top = primary.frame.maxY - s.frame.maxY
        let menuBarVisible = (s.frame.maxY - s.visibleFrame.maxY) > s.safeAreaInsets.top + 0.5
        let maxTopY = Double(top + (menuBarVisible ? 0 : s.safeAreaInsets.top)) + 1.5
        let myPID = ProcessInfo.processInfo.processIdentifier

        var full = NSApp.currentSystemPresentationOptions.contains(.fullScreen)
        if !full {
            for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
                if (w[kCGWindowOwnerPID as String] as? pid_t) == myPID { continue }
                if let alpha = w[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { continue }
                guard let b = w[kCGWindowBounds as String] as? [String: Any],
                      let x = b["X"] as? Double, let y = b["Y"] as? Double,
                      let wd = b["Width"] as? Double, let ht = b["Height"] as? Double else { continue }
                if abs(x - Double(s.frame.minX)) < 1.5,
                   wd >= Double(s.frame.width) - 1.5,
                   y <= maxTopY,
                   y + ht >= Double(top + s.frame.height) - 1.5 {
                    full = true
                    break
                }
            }
        }
        if full != covered {
            covered = full
            syncVisibility()
        }
    }

    private func syncVisibility() {
        let now = ProcessInfo.processInfo.systemUptime
        let visible = !hidden && !covered
        brain.setVisible(visible, senses: senses(idle: idleSeconds(), now: now))
        if !visible {
            fan.close(restoreFocus: false)
            window.orderOut(nil)
        } else {
            window.orderFrontRegardless()
            view.needsDisplay = true
        }
    }

    @objc private func screensChanged() {
        if let s = screen { screenFrame = s.frame }
        place()
        checkFullScreen()
    }

    @objc private func spaceChanged() {
        lastCoverCheck = ProcessInfo.processInfo.systemUptime
        checkFullScreen()
    }

    @objc private func willSleep() {
        lastWallSleep = Date()
    }

    @objc private func didWake() {
        let elapsed = lastWallSleep.map { Date().timeIntervalSince($0) } ?? 0
        lastWallSleep = nil
        lastUptime = ProcessInfo.processInfo.systemUptime
        brain.markWakeFromSleep(elapsed: max(0, elapsed))
        checkFullScreen()
        ensureTimer(fps: targetFPS(idle: idleSeconds()))
    }

    // MARK: - Window & Alpha Hit-Testing

    private func resize() {
        let side = CGFloat(windowSide)
        let size = NSSize(width: side, height: side)
        window.setContentSize(size)
        view.frame = NSRect(origin: .zero, size: size)
        place()
        view.needsDisplay = true
    }

    private var groundY: Double {
        let minY = Double(screen?.visibleFrame.minY ?? 0)
        // Sit neatly on the Dock / bottom screen edge (compensating for transparent bottom margin in PNG)
        return minY - windowSide * 0.10
    }

    private func place() {
        window.setFrameOrigin(NSPoint(x: brain.x - windowSide / 2.0, y: groundY + brain.height))
    }

    private func updateHitTest() {
        guard !gesture.active, !pressingCarried, !covered, !hidden else { return }
        let m = NSEvent.mouseLocation
        let f = window.frame
        let through: Bool
        if f.contains(m) {
            let local = NSPoint(x: m.x - f.minX, y: m.y - f.minY)
            let onCarried = brain.isCarryingDownload
                && rig.carriedRect(in: view.bounds, action: brain.action, t: brain.t, left: brain.left).contains(local)
            let onPuppy = rig.hitTest(pointInWindow: local, bounds: view.bounds, action: brain.action, t: brain.t, left: brain.left)
            through = !(onCarried || onPuppy)
        } else {
            through = true
        }
        if window.ignoresMouseEvents != through {
            window.ignoresMouseEvents = through
        }
    }

    func pressed(event: NSEvent) {
        let m = NSEvent.mouseLocation
        pressAt = m
        pressOrigin = window.frame.origin

        // Check if clicking directly on the carried download preview in his mouth
        let local = view.convert(event.locationInWindow, from: nil)
        if brain.isCarryingDownload, carriedURL != nil,
           rig.carriedRect(in: view.bounds, action: brain.action, t: brain.t, left: brain.left).contains(local) {
            pressingCarried = true
            draggedCarried = false
            return
        }

        pressingCarried = false
        let now = ProcessInfo.processInfo.systemUptime
        gesture.begin(x: Double(m.x), y: Double(m.y), at: now)
        holdTimer?.invalidate()
        let ht = Timer(timeInterval: PressGesture.holdSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.checkHoldElapsed() }
        }
        RunLoop.main.add(ht, forMode: .common)
        holdTimer = ht
    }

    private func checkHoldElapsed() {
        holdTimer = nil
        if gesture.checkHold(at: ProcessInfo.processInfo.systemUptime) == .openedFan {
            if let s = screen {
                let anchor = NSPoint(x: window.frame.midX, y: window.frame.maxY - windowSide * 0.15)
                fan.show(above: anchor, on: s, watcher: watcher)
            }
        }
    }

    func dragged(event: NSEvent) {
        let m = NSEvent.mouseLocation
        let dx = m.x - pressAt.x
        let dy = m.y - pressAt.y

        if pressingCarried {
            guard !draggedCarried, let url = carriedURL, hypot(dx, dy) > 4 else { return }
            draggedCarried = true
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let rect = rig.carriedRect(in: view.bounds, action: brain.action, t: brain.t, left: brain.left)
            item.setDraggingFrame(rect, contents: carriedImage ?? NSWorkspace.shared.icon(forFile: url.path))
            view.beginDraggingSession(with: [item], event: event, source: view)
            brain.claimDelivery()
            carriedURL = nil
            carriedImage = nil
            view.needsDisplay = true
            return
        }

        if gesture.move(x: Double(m.x), y: Double(m.y)) == .startedDrag {
            holdTimer?.invalidate()
            holdTimer = nil
            brain.grab()
            ensureTimer(fps: brain.fps)
        }
        if gesture.dragging {
            window.setFrameOrigin(NSPoint(x: pressOrigin.x + dx, y: pressOrigin.y + dy))
        }
    }

    func released() {
        holdTimer?.invalidate()
        holdTimer = nil

        if pressingCarried {
            pressingCarried = false
            if !draggedCarried, let url = carriedURL {
                NSWorkspace.shared.open(url)
                brain.claimDelivery()
                carriedURL = nil
                carriedImage = nil
                view.needsDisplay = true
            }
            draggedCarried = false
            return
        }

        let outcome = gesture.end()
        let now = ProcessInfo.processInfo.systemUptime
        switch outcome {
        case .endedDrag:
            let m = NSEvent.mouseLocation
            if let s = NSScreen.screens.first(where: { $0.frame.contains(m) }) {
                screenFrame = s.frame
            }
            brain.x = Double(window.frame.midX)
            brain.drop(height: Double(window.frame.minY) - groundY, senses: senses(idle: 0, now: now))
        case .quickClick:
            brain.pet()
        case .none, .startedDrag, .openedFan:
            break
        }
        remember()
        view.needsDisplay = true
        ensureTimer(fps: targetFPS(idle: 0))
    }

    private func remember() {
        if let d = try? JSONEncoder().encode(brain.memory) {
            UserDefaults.standard.set(d, forKey: "memory")
        }
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }
    func makeMenu() -> NSMenu { let m = NSMenu(); fill(m); return m }

    private func fill(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ title: String, _ action: Selector?, on: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
            m.addItem(i)
            return i
        }

        let n = brain.memory.pets
        _ = add("\(brain.memory.name) · petted \(n) time\(n == 1 ? "" : "s")", nil)
        m.addItem(.separator())
        let tricksItem = NSMenuItem(title: "Tricks", action: nil, keyEquivalent: "")
        let tricksMenu = NSMenu()
        for trick in Trick.allCases {
            let ti = NSMenuItem(title: trick.title, action: hidden ? nil : #selector(doTrick(_:)), keyEquivalent: "")
            ti.target = self
            ti.representedObject = trick.rawValue
            tricksMenu.addItem(ti)
        }
        tricksMenu.addItem(.separator())
        let randItem = NSMenuItem(title: "Surprise Trick!", action: hidden ? nil : #selector(doRandomTrick), keyEquivalent: "")
        randItem.target = self
        tricksMenu.addItem(randItem)
        tricksItem.submenu = tricksMenu
        m.addItem(tricksItem)

        _ = add("Bring Me New Downloads", #selector(toggleBringDownloads), on: brain.memory.bringDownloads)
        _ = add("Quiet Mode (Stay Cozy)", #selector(toggleQuiet), on: brain.memory.quietMode)
        let h = add(hidden ? "Bring \(brain.memory.name) Back" : "Hide \(brain.memory.name)", #selector(toggleHidden))
        if hotKeyRegistered {
            h.keyEquivalent = "p"
            h.keyEquivalentModifierMask = [.control, .option]
        }
        m.addItem(.separator())
        for (title, size) in [("Small", 0.78), ("Medium", 1.0), ("Large", 1.35)] {
            add(title, #selector(setSize(_:)), on: abs(brain.memory.size - size) < 0.01).representedObject = size
        }
        m.addItem(.separator())
        _ = add("Rename…", #selector(rename))
        let loginStatus = SMAppService.mainApp.status
        let loginTitle = loginStatus == .requiresApproval ? "Open at Login (Approve in Settings…)" : "Open at Login"
        _ = add(loginTitle, #selector(toggleLogin), on: loginStatus == .enabled)
        _ = add("Quit", #selector(quit))
    }

    @objc private func doTrick(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let trick = Trick(rawValue: raw) else { return }
        brain.performTrick(trick)
        ensureTimer(fps: brain.fps)
    }

    @objc private func doRandomTrick() {
        brain.performRandomTrick()
        ensureTimer(fps: brain.fps)
    }

    @objc private func toggleBringDownloads() {
        brain.memory.bringDownloads.toggle()
        remember()
    }

    @objc private func toggleQuiet() {
        brain.memory.quietMode.toggle()
        remember()
    }

    @objc private func toggleHidden() {
        if gesture.active || pressingCarried { released() }
        hidden.toggle()
        if hidden {
            ensureTimer(fps: 0)
            syncVisibility()
        } else {
            lastUptime = ProcessInfo.processInfo.systemUptime
            checkFullScreen()
            syncVisibility()
            ensureTimer(fps: targetFPS(idle: idleSeconds()))
        }
    }

    @objc private func setSize(_ item: NSMenuItem) {
        guard let s = item.representedObject as? Double else { return }
        brain.memory.size = s
        resize()
        remember()
    }

    @objc private func rename() {
        let a = NSAlert()
        a.messageText = "What's his name?"
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        f.stringValue = brain.memory.name
        a.accessoryView = f
        a.window.initialFirstResponder = f
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            brain.memory.name = String(name.prefix(24))
            remember()
            brain.pet()
        }
    }

    @objc private func toggleLogin() {
        do {
            switch SMAppService.mainApp.status {
            case .enabled:
                try SMAppService.mainApp.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't change Open at Login"
            a.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
    }

    @objc private func quit() {
        remember()
        NSApp.terminate(nil)
    }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let hStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            NotificationCenter.default.post(name: AppNote.toggle, object: nil)
            return noErr
        }, 1, &spec, nil, nil)
        let rStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_P),
            UInt32(controlKey | optionKey),
            EventHotKeyID(signature: 0x50555059, id: 1),
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        hotKeyRegistered = (hStatus == noErr && rStatus == noErr)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = AppDelegate.shared
    app.run()
}
