// DownloadsWatcher.swift: read-only Downloads folder scanner, unfinished-file filter,
// size-stability tracker, and batching watcher. Never logs, saves, or modifies files.
import Foundation

enum DownloadFilter {
    private static let unfinishedExtensions: Set<String> = [
        "crdownload", "download", "part", "tmp", "opdownload"
    ]

    static func isIgnoredFileName(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix(".") { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return unfinishedExtensions.contains(ext)
    }
}

struct FileSnapshot: Equatable {
    let url: URL
    let size: Int64
    let addedDate: Date
}

/// Pure, testable tracker that ignores launch-time files, waits until new files stop growing,
/// and batches simultaneous downloads into a single delivery.
final class DownloadStabilityTracker {
    private struct KnownMeta: Equatable {
        var date: Date
        var size: Int64
    }
    private struct Pending {
        var lastSize: Int64
        var lastDate: Date
        var stableSince: TimeInterval?
    }

    private var known: [URL: KnownMeta] = [:]
    private var pending: [URL: Pending] = [:]
    private let batchWindow: TimeInterval

    init(initialSnapshots: [FileSnapshot], batchWindow: TimeInterval = 1.2) {
        for s in initialSnapshots {
            known[s.url] = KnownMeta(date: s.addedDate, size: s.size)
        }
        self.batchWindow = batchWindow
    }

    convenience init(initialURLs: [URL], batchWindow: TimeInterval = 1.2) {
        let snaps = initialURLs.map { FileSnapshot(url: $0, size: -1, addedDate: .distantPast) }
        self.init(initialSnapshots: snaps, batchWindow: batchWindow)
    }

    var hasPending: Bool { !pending.isEmpty }

    /// Feed current directory snapshots at monotonic time `now`.
    /// Returns a batch of newly finished URLs (newest first) when ready, or `nil`.
    func poll(snapshots: [FileSnapshot], now: TimeInterval) -> [URL]? {
        var present = Set<URL>()
        var dateByURL: [URL: Date] = [:]

        for snap in snapshots {
            let name = snap.url.lastPathComponent
            if DownloadFilter.isIgnoredFileName(name) { continue }
            present.insert(snap.url)
            dateByURL[snap.url] = snap.addedDate

            if let prevKnown = known[snap.url] {
                // Skip if unchanged since baseline/last delivery; re-detect if overwritten/re-downloaded!
                let unchanged = (prevKnown.size == -1) ||
                    (prevKnown.size == snap.size && abs(prevKnown.date.timeIntervalSince(snap.addedDate)) < 0.5)
                if unchanged { continue }
            }

            if var entry = pending[snap.url] {
                if snap.size == entry.lastSize && snap.size >= 0 && abs(snap.addedDate.timeIntervalSince(entry.lastDate)) < 0.5 {
                    if entry.stableSince == nil { entry.stableSince = now }
                } else {
                    entry.lastSize = snap.size
                    entry.lastDate = snap.addedDate
                    entry.stableSince = nil
                }
                pending[snap.url] = entry
            } else {
                pending[snap.url] = Pending(lastSize: snap.size, lastDate: snap.addedDate, stableSince: nil)
            }
        }

        // Prune files that disappeared (e.g., deleted or renamed before finishing)
        for url in Array(pending.keys) where !present.contains(url) {
            pending.removeValue(forKey: url)
        }
        for url in Array(known.keys) where !present.contains(url) {
            known.removeValue(forKey: url)
        }

        guard !pending.isEmpty else { return nil }

        let stableEntries = pending.filter { $0.value.stableSince != nil }
        guard !stableEntries.isEmpty else { return nil }

        let anyStillGrowing = pending.values.contains { $0.stableSince == nil }
        let earliestStable = stableEntries.values.compactMap(\.stableSince).min() ?? now

        // Flush once nothing else is actively growing and batch window passed (or after 3s max wait)
        let ready = (!anyStillGrowing && (now - earliestStable) >= batchWindow)
            || (now - earliestStable) >= max(batchWindow * 2.5, 3.0)
        guard ready else { return nil }

        let finished = stableEntries.keys.sorted {
            (dateByURL[$0] ?? .distantPast) > (dateByURL[$1] ?? .distantPast)
        }
        for url in finished {
            if let entry = pending.removeValue(forKey: url) {
                known[url] = KnownMeta(date: entry.lastDate, size: entry.lastSize)
            }
        }
        return finished
    }
}

enum DownloadsAccessError: Error {
    case permissionDenied
    case unavailable
}

final class DownloadsWatcher {
    let directory: URL
    private(set) var accessDenied: Bool = false

    private var tracker: DownloadStabilityTracker?
    private var fd: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var pollTimer: Timer?
    private var fallbackTimer: Timer?
    private var onBatch: (([URL]) -> Void)?

    init(directory: URL? = nil) {
        self.directory = directory
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
    }

    deinit {
        stop()
    }

    /// Read-only list of up to `limit` newest downloads, sorted by addedToDirectoryDate.
    func recentDownloads(limit: Int = 6) -> Result<[URL], DownloadsAccessError> {
        switch scanDirectory() {
        case .failure(let err):
            return .failure(err)
        case .success(let snaps):
            let sorted = snaps.sorted { $0.addedDate > $1.addedDate }
            return .success(Array(sorted.prefix(limit).map(\.url)))
        }
    }

    func start(onBatch: @escaping ([URL]) -> Void) {
        stop()
        self.onBatch = onBatch
        attachWatcher()
    }

    private func attachWatcher() {
        // Baseline: files already present at launch are NOT new
        switch scanDirectory() {
        case .success(let snaps):
            accessDenied = false
            tracker = DownloadStabilityTracker(initialSnapshots: snaps)
        case .failure(let err):
            accessDenied = (err == .permissionDenied)
            tracker = DownloadStabilityTracker(initialSnapshots: [])
            // Retry periodically so granting Downloads permission doesn't require an app restart
            let retry = Timer(timeInterval: 4.0, repeats: false) { [weak self] _ in
                self?.attachWatcher()
            }
            RunLoop.main.add(retry, forMode: .common)
            pollTimer = retry
            return
        }

        // Lightweight fallback poll every 2.5s so overwrites or missed fs events never stall
        fallbackTimer?.invalidate()
        let fb = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            self?.checkNow()
        }
        fb.tolerance = 0.5
        RunLoop.main.add(fb, forMode: .common)
        fallbackTimer = fb

        fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .attrib],
            queue: .main
        )
        src.setEventHandler { [weak self] in
            self?.handleDirectoryEvent()
        }
        src.setCancelHandler { [weak self] in
            if let fd = self?.fd, fd >= 0 {
                close(fd)
                self?.fd = -1
            }
        }
        source = src
        src.resume()
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        source?.cancel()
        source = nil
    }

    private func handleDirectoryEvent() {
        checkNow()
        if pollTimer == nil {
            let t = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
                self?.checkNow()
            }
            t.tolerance = 0.15
            RunLoop.main.add(t, forMode: .common)
            pollTimer = t
        }
    }

    private func checkNow() {
        guard let tracker = tracker else { return }
        switch scanDirectory() {
        case .failure(let err):
            if err == .permissionDenied { accessDenied = true }
            pollTimer?.invalidate()
            pollTimer = nil
        case .success(let snaps):
            accessDenied = false
            let now = ProcessInfo.processInfo.systemUptime
            if let batch = tracker.poll(snapshots: snaps, now: now), !batch.isEmpty {
                onBatch?(batch)
            }
            if !tracker.hasPending {
                pollTimer?.invalidate()
                pollTimer = nil
            }
        }
    }

    private func scanDirectory() -> Result<[FileSnapshot], DownloadsAccessError> {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey, .fileSizeKey, .isHiddenKey]
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )
            var snaps: [FileSnapshot] = []
            snaps.reserveCapacity(urls.count)
            for url in urls {
                if DownloadFilter.isIgnoredFileName(url.lastPathComponent) { continue }
                let vals = try? url.resourceValues(forKeys: Set(keys))
                if vals?.isHidden == true { continue }
                let added = vals?.addedToDirectoryDate ?? .distantPast
                let mod = vals?.contentModificationDate ?? .distantPast
                let date = max(added, mod)
                let size = Int64(vals?.fileSize ?? 0)
                snaps.append(FileSnapshot(url: url, size: size, addedDate: date))
            }
            return .success(snaps)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError {
                return .failure(.permissionDenied)
            }
            if error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES)) {
                return .failure(.permissionDenied)
            }
            return .failure(.unavailable)
        }
    }
}
