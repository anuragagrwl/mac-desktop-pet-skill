// DownloadsFan.swift: Dock-style Downloads fan above the puppy with QuickLookThumbnailing,
// Space Quick Look, read-only (.copy) dragging, Reduce Motion support, and focus handback.
import AppKit
import QuickLookThumbnailing
import Quartz

final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSURL, NSImage>()

    private init() {
        cache.countLimit = 48
    }

    func thumbnail(for url: URL, size: CGSize = CGSize(width: 48, height: 48), completion: @escaping @MainActor (NSImage) -> Void) {
        let fallback = NSWorkspace.shared.icon(forFile: url.path)
        fallback.size = size
        if let cached = cache.object(forKey: url as NSURL) {
            Task { @MainActor in completion(cached) }
            return
        }
        Task { @MainActor in completion(fallback) }

        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let req = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: scale,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            guard let rep = rep else { return }
            let img = rep.nsImage
            img.size = size
            self?.cache.setObject(img, forKey: url as NSURL)
            Task { @MainActor in completion(img) }
        }
    }
}

private final class FanPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onSpace: (() -> Void)?
    weak var fanController: DownloadsFanController?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
        } else if event.keyCode == 49 { // Space
            onSpace?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = fanController
        panel.delegate = fanController
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

private final class FanRowView: NSView, NSDraggingSource {
    let url: URL?
    let isFinderAction: Bool
    let isSettingsAction: Bool
    var onClick: (() -> Void)?
    var onHover: ((URL?) -> Void)?

    private let iconView = NSImageView()
    private let labelField = NSTextField(labelWithString: "")
    private let pill = NSVisualEffectView()
    private var hovered = false
    private var pressAt: NSPoint = .zero
    private var didDrag = false

    init(frame: NSRect, title: String, url: URL?, isFinderAction: Bool = false, isSettingsAction: Bool = false) {
        self.url = url
        self.isFinderAction = isFinderAction
        self.isSettingsAction = isSettingsAction
        super.init(frame: frame)
        wantsLayer = true

        pill.material = .hudWindow
        pill.blendingMode = .behindWindow
        pill.state = .active
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 11
        pill.layer?.borderWidth = 0.75
        pill.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        pill.frame = bounds
        pill.autoresizingMask = [.width, .height]
        addSubview(pill)

        iconView.frame = NSRect(x: 8, y: (bounds.height - 34) / 2, width: 34, height: 34)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 6
        iconView.layer?.masksToBounds = true
        pill.addSubview(iconView)

        labelField.stringValue = title
        labelField.font = NSFont.systemFont(ofSize: 12.5, weight: (isFinderAction || isSettingsAction) ? .semibold : .medium)
        labelField.textColor = .labelColor
        labelField.lineBreakMode = .byTruncatingMiddle
        labelField.maximumNumberOfLines = 1
        labelField.frame = NSRect(x: 48, y: (bounds.height - 18) / 2, width: bounds.width - 58, height: 18)
        pill.addSubview(labelField)

        if let url = url {
            ThumbnailCache.shared.thumbnail(for: url, size: CGSize(width: 44, height: 44)) { [weak self] img in
                self?.iconView.image = img
            }
        } else if isFinderAction {
            iconView.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Finder")
            iconView.contentTintColor = .systemBlue
        } else if isSettingsAction {
            iconView.image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: "Privacy Settings")
            iconView.contentTintColor = .systemOrange
        } else {
            iconView.image = NSImage(systemSymbolName: "tray", accessibilityDescription: "Empty")
            iconView.contentTintColor = .secondaryLabelColor
        }

        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        updateHighlight()
        onHover?(url)
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateHighlight()
        onHover?(nil)
    }

    private func updateHighlight() {
        pill.layer?.borderColor = hovered
            ? NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
            : NSColor.white.withAlphaComponent(0.18).cgColor
        pill.layer?.borderWidth = hovered ? 1.5 : 0.75
    }

    override func mouseDown(with event: NSEvent) {
        pressAt = event.locationInWindow
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let url = url, !didDrag else { return }
        let p = event.locationInWindow
        if hypot(p.x - pressAt.x, p.y - pressAt.y) < 4 { return }
        didDrag = true

        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let previewImg = iconView.image ?? NSWorkspace.shared.icon(forFile: url.path)
        item.setDraggingFrame(iconView.frame, contents: previewImg)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag { onClick?() }
    }

    // Read-only rule: offer drags as COPY ONLY so dropping into Finder never moves the original.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return .copy
    }
}

@MainActor
final class DownloadsFanController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private var panel: FanPanel?
    private var previousApp: NSRunningApplication?
    private var outsideMonitor: Any?
    private var hoveredURL: URL?
    private var previewURL: URL?
    private var isOpen = false

    var open: Bool { isOpen }

    func show(above anchorPoint: NSPoint, on screen: NSScreen, watcher: DownloadsWatcher) {
        close(restoreFocus: false)

        previousApp = NSWorkspace.shared.frontmostApplication
        let res = watcher.recentDownloads(limit: 6)

        var rows: [(title: String, url: URL?, isFinder: Bool, isSettings: Bool)] = []
        switch res {
        case .failure(.permissionDenied):
            rows.append(("Allow Downloads in Privacy Settings", nil, false, true))
            rows.append(("Open in Finder", nil, true, false))
        case .failure(.unavailable):
            rows.append(("Downloads folder unavailable", nil, false, false))
            rows.append(("Open in Finder", nil, true, false))
        case .success(let urls):
            if urls.isEmpty {
                rows.append(("No downloads yet", nil, false, false))
            } else {
                // Newest closest to the puppy (index 0 at bottom, ascending upward)
                for u in urls {
                    rows.append((u.lastPathComponent, u, false, false))
                }
            }
            rows.append(("Open in Finder", nil, true, false))
        }

        let rowW: CGFloat = 246
        let rowH: CGFloat = 46
        let gap: CGFloat = 6
        let arcMaxOffset: CGFloat = 26
        let pad: CGFloat = 12
        let totalH = CGFloat(rows.count) * rowH + CGFloat(max(0, rows.count - 1)) * gap + pad * 2
        let totalW = rowW + arcMaxOffset + pad * 2

        let vis = screen.visibleFrame
        let curveRight = (anchorPoint.x - vis.minX) < (vis.width * 0.5)

        var originX = anchorPoint.x - totalW / 2
        var originY = anchorPoint.y + 8
        originX = min(max(originX, vis.minX + 8), max(vis.minX + 8, vis.maxX - totalW - 8))
        originY = min(max(originY, vis.minY + 8), max(vis.minY + 8, vis.maxY - totalH - 8))

        let p = FanPanel(
            contentRect: NSRect(x: originX, y: originY, width: totalW, height: totalH),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        p.fanController = self
        p.onEscape = { [weak self] in self?.close(restoreFocus: true) }
        p.onSpace = { [weak self] in self?.toggleQuickLook() }

        let container = NSView(frame: NSRect(x: 0, y: 0, width: totalW, height: totalH))
        container.wantsLayer = true
        p.contentView = container

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let n = max(1, rows.count - 1)

        for (i, item) in rows.enumerated() {
            let frac = CGFloat(i) / CGFloat(n)
            // Gentle Dock-stack fan curve: closest item centered, upper items curve subtly inward
            let curveX = sin(frac * .pi * 0.65) * arcMaxOffset
            let targetX = curveRight ? (pad + curveX) : (pad + arcMaxOffset - curveX)
            let targetY = pad + CGFloat(i) * (rowH + gap)
            let finalFrame = NSRect(x: targetX, y: targetY, width: rowW, height: rowH)
            let startFrame = reduceMotion ? finalFrame : NSRect(x: targetX, y: pad, width: rowW, height: rowH)

            let row = FanRowView(
                frame: startFrame,
                title: item.title,
                url: item.url,
                isFinderAction: item.isFinder,
                isSettingsAction: item.isSettings
            )
            row.alphaValue = reduceMotion ? 1.0 : 0.0
            row.onHover = { [weak self] url in
                self?.hoveredURL = url
            }
            row.onClick = { [weak self] in
                if let u = item.url {
                    NSWorkspace.shared.open(u)
                    self?.close(restoreFocus: false)
                } else if item.isFinder {
                    NSWorkspace.shared.open(watcher.directory)
                    self?.close(restoreFocus: false)
                } else if item.isSettings {
                    if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                        NSWorkspace.shared.open(settingsURL)
                    }
                    self?.close(restoreFocus: false)
                }
            }
            container.addSubview(row)

            if !reduceMotion {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.20
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    row.animator().frame = finalFrame
                    row.animator().alphaValue = 1.0
                }
            }
        }

        panel = p
        isOpen = true
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)

        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, let p = self.panel else { return }
                if !p.frame.contains(NSEvent.mouseLocation) {
                    // Don't close if clicking inside Quick Look panel
                    if QLPreviewPanel.sharedPreviewPanelExists(),
                       let ql = QLPreviewPanel.shared(), ql.isVisible, ql.frame.contains(NSEvent.mouseLocation) {
                        return
                    }
                    self.close(restoreFocus: true)
                }
            }
        }
    }

    func close(restoreFocus: Bool = true) {
        guard isOpen || panel != nil else { return }
        isOpen = false
        hoveredURL = nil

        if QLPreviewPanel.sharedPreviewPanelExists(), let ql = QLPreviewPanel.shared(), ql.isVisible {
            ql.orderOut(nil)
        }
        if let m = outsideMonitor {
            NSEvent.removeMonitor(m)
            outsideMonitor = nil
        }

        let p = panel
        panel = nil
        if let p = p {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                p.orderOut(nil)
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.12
                    p.animator().alphaValue = 0.0
                }, completionHandler: {
                    Task { @MainActor in p.orderOut(nil) }
                })
            }
        }

        if restoreFocus, let prev = previousApp, prev.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            prev.activate(options: [])
        }
        previousApp = nil
    }

    private func toggleQuickLook() {
        guard let ql = QLPreviewPanel.shared() else { return }
        if ql.isVisible && previewURL == hoveredURL {
            ql.orderOut(nil)
            return
        }
        guard let url = hoveredURL else { return }
        previewURL = url
        ql.updateController()
        ql.reloadData()
        ql.makeKeyAndOrderFront(nil)
    }

    // MARK: - QLPreviewPanelDataSource
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURL == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { previewURL as NSURL? }
    }
}
