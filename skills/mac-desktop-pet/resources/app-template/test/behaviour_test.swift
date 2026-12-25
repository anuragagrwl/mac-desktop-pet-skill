import Foundation

@main struct BehaviourTest {
    static func main() {
        var seed: UInt64 = 42
        func rnd() -> Double {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return Double(seed % 1_000_000) / 1_000_000
        }

        var s = Senses()
        var fails = 0
        func check(_ ok: Bool, _ msg: String) {
            print(ok ? "ok  " : "FAIL", msg)
            if !ok { fails += 1 }
        }
        func run(_ b: Brain, _ secs: Double, _ each: (Brain) -> Void = { _ in }) {
            var u = 0.0
            while u < secs {
                let dt = 1.0 / b.fps
                if s.idle > 0 { s.idle += dt }
                s.hour = (s.hour + dt / 3600).truncatingRemainder(dividingBy: 24)
                b.update(dt, s)
                each(b)
                u += dt
            }
        }

        let b = Brain(x: 500, memory: Memory(), random: rnd)
        s.hour = 10

        // 1. Stays on screen and nudges politely after 50 min
        var lo = 1e9, hi = -1e9
        run(b, 3200) { lo = min(lo, $0.x); hi = max(hi, $0.x) }
        check(lo >= 0 && hi <= 1000, "stays on screen (\(Int(lo))...\(Int(hi)))")
        check(b.nudges == 1, "nudges once politely after 50 min (\(b.nudges))")

        // 2. Returning during 3-5 min wind-down cancels 10-min nap
        s.idle = 185
        run(b, 1.0)
        check(b.action == .yawn, "starts yawning when idle > 3 min (\(b.action))")
        s.idle = 0
        run(b, 1.0)
        check(b.action == .sit, "cancels nap gently if user returns during wind-down (\(b.action))")

        // 3. Full idle -> sleep -> greet on return
        s.idle = 185
        run(b, 150)
        check(b.action == .sleep, "falls asleep when away (\(b.action))")
        s.idle = 0
        var seen = Set<Action>()
        run(b, 12) { seen.insert($0.action) }
        check(seen.contains(.greet), "greets on return after 5+ min away (\(seen.map(\.rawValue)))")
        check(b.streak < 20, "streak reset after absence")

        // 4. Negative dt (clock jump backward) & short Mac sleep don't corrupt streak
        let streakBefore = b.streak
        b.update(-500, s)
        check(b.streak >= streakBefore - 0.01, "negative dt does not subtract streak")
        b.update(180, s)   // 3 min sleep gap (real >= 5)
        check(b.streak < streakBefore + 1, "short sleep gap not counted as work streak")

        // 5. Degenerate screen (minX > maxX) never traps him walking forever
        let badSenses = Senses(idle: 0, hour: 11, minX: 60, maxX: -60, cursorX: 0, scale: 1)
        b.call()
        for _ in 0..<40 { b.update(0.05, badSenses) }
        check(b.action != .walk && b.action != .run, "never stuck walking when minX > maxX (\(b.action))")

        // 6. Drop at ground level skips .fall flash; drop from height falls and lands
        b.grab()
        check(b.action == .held, "grab enters held")
        b.drop(height: 0, senses: s)
        check(b.action == .sit, "drop at ground level skips fall flash (\(b.action))")
        b.grab()
        b.drop(height: 250, senses: s)
        check(b.action == .fall, "drop from height falls")
        run(b, 2.0)
        check(b.height == 0 && b.action == .sit, "lands cleanly after fall")

        // 7. Quiet Mode keeps him calm (no run/greet/nudge)
        b.memory.quietMode = true
        var quietActions = Set<Action>()
        run(b, 900) { quietActions.insert($0.action) }
        check(!quietActions.contains(.run) && !quietActions.contains(.greet), "quiet mode stays calm (\(quietActions.map(\.rawValue)))")

        // 8. Petting works even in Quiet Mode
        b.pet()
        check(b.action == .happy && b.memory.pets == 1, "petting triggers happy hop")

        // 9. Legacy Memory JSON decodes cleanly with bringDownloads=true
        let legacyJSON = #"{"name":"Biscuit","pets":3,"favourite":0.8,"size":1.0,"quietMode":false}"#.data(using: .utf8)!
        let decoded = try? JSONDecoder().decode(Memory.self, from: legacyJSON)
        check(decoded?.bringDownloads == true && decoded?.name == "Biscuit",
              "legacy Memory JSON decodes with bringDownloads=true")

        // 10. Holding (0.35s) vs quick click vs dragging (>5px)
        var g = PressGesture()
        g.begin(x: 100, y: 100, at: 10.0)
        check(g.move(x: 102, y: 102) == .none, "small jitter (<5px) does not start drag")
        check(g.checkHold(at: 10.20) == .none, "0.20s hold does not open fan yet")
        check(g.end() == .quickClick, "release before 0.35s without drag is quickClick (pet)")

        g.begin(x: 100, y: 100, at: 20.0)
        check(g.checkHold(at: 20.36) == .openedFan, "hold >=0.35s without moving opens fan")
        check(g.move(x: 140, y: 140) == .none, "moving after fan opened does not drag puppy")
        check(g.end() == .none, "releasing after fan opened does not pet")

        g.begin(x: 100, y: 100, at: 30.0)
        check(g.move(x: 106, y: 100) == .startedDrag, "moving >5px starts drag")
        check(g.checkHold(at: 31.0) == .none, "holding while dragging does not open fan")
        check(g.end() == .endedDrag, "releasing drag ends drag")

        // 11. Unfinished downloads, hidden files, baseline files, and batching several files at once
        let baseURL = URL(fileURLWithPath: "/tmp/old.pdf")
        let partURL = URL(fileURLWithPath: "/tmp/movie.part")
        let crdURL  = URL(fileURLWithPath: "/tmp/doc.crdownload")
        let hidURL  = URL(fileURLWithPath: "/tmp/.DS_Store")
        let f1      = URL(fileURLWithPath: "/tmp/report.pdf")
        let f2      = URL(fileURLWithPath: "/tmp/photo.png")
        let tracker = DownloadStabilityTracker(initialURLs: [baseURL], batchWindow: 1.0)
        let nowDate = Date()

        // Existing baseline + unfinished/hidden files produce nil
        let b0 = tracker.poll(snapshots: [
            FileSnapshot(url: baseURL, size: 100, addedDate: nowDate),
            FileSnapshot(url: partURL, size: 50, addedDate: nowDate),
            FileSnapshot(url: crdURL,  size: 50, addedDate: nowDate),
            FileSnapshot(url: hidURL,  size: 10, addedDate: nowDate),
        ], now: 1.0)
        check(b0 == nil, "baseline, hidden, and unfinished files are ignored")

        // Growing file f1 + newly appearing f2
        _ = tracker.poll(snapshots: [FileSnapshot(url: f1, size: 100, addedDate: nowDate)], now: 2.0)
        let growing = tracker.poll(snapshots: [
            FileSnapshot(url: f1, size: 250, addedDate: nowDate),
            FileSnapshot(url: f2, size: 500, addedDate: nowDate.addingTimeInterval(1)),
        ], now: 3.0)
        check(growing == nil, "growing file does not trigger delivery prematurely")

        // Both stabilize -> flushed together as one batch
        _ = tracker.poll(snapshots: [
            FileSnapshot(url: f1, size: 250, addedDate: nowDate),
            FileSnapshot(url: f2, size: 500, addedDate: nowDate.addingTimeInterval(1)),
        ], now: 4.0)
        let batch = tracker.poll(snapshots: [
            FileSnapshot(url: f1, size: 250, addedDate: nowDate),
            FileSnapshot(url: f2, size: 500, addedDate: nowDate.addingTimeInterval(1)),
        ], now: 5.2)
        check(batch?.count == 2 && batch?.first == f2, "several files batched into one delivery newest-first (\(batch?.count ?? 0))")

        // Re-downloading / overwriting the exact same filename triggers a new delivery
        let newerDate = nowDate.addingTimeInterval(30)
        _ = tracker.poll(snapshots: [FileSnapshot(url: f1, size: 250, addedDate: newerDate)], now: 10.0)
        _ = tracker.poll(snapshots: [FileSnapshot(url: f1, size: 250, addedDate: newerDate)], now: 10.8)
        let redownload = tracker.poll(snapshots: [FileSnapshot(url: f1, size: 250, addedDate: newerDate)], now: 12.1)
        check(redownload == [f1], "re-downloading same filename with newer timestamp triggers delivery")

        // 12. Fetch from Dock Downloads icon -> grab dip -> carry beside pointer + ignored timeout (10s)
        let ds = Senses(idle: 0, hour: 11, minX: 60, maxX: 940, cursorX: 300, scale: 1.0, downloadsX: 880)
        let db = Brain(x: 500, memory: Memory(favourite: 0.85), random: rnd)
        db.onNewDownload(count: 3, senses: ds, visible: true)
        check(db.deliveryPhase == .fetching && db.deliveryCount == 3 && !db.isCarryingDownload,
              "starts fetching toward Dock Downloads icon with count=3 (no file shown yet)")
        // Advance ~1.6s: sprints quickly to Downloads icon (x=880) and enters .grabbing dig (still no file shown!)
        for _ in 0..<32 { db.update(0.05, ds) }
        check(db.deliveryPhase == .grabbing && !db.isCarryingDownload && abs(db.x - 880) < 10,
              "digs at Downloads icon before showing file (phase=\(db.deliveryPhase), x=\(Int(db.x)))")
        // Advance ~5.5s: finishes dig, pops file into mouth, trots back beside cursor (x=395), now presenting
        for _ in 0..<115 { db.update(0.05, ds) }
        check(db.deliveryPhase == .presenting && db.isCarryingDownload && abs(db.x - 395) < 10,
              "delivers beside pointer (not under it) and presents (phase=\(db.deliveryPhase), x=\(Int(db.x)))")
        // Ignore for 11 seconds -> drops delivery and heads back to corner
        for _ in 0..<220 { db.update(0.05, ds) }
        check(db.deliveryPhase == .none && !db.isCarryingDownload,
              "ignored delivery times out after ~10s and returns to corner")

        // 13. Quiet Mode waits in corner holding download; normal mode fetches even after 10+ min
        let qb = Brain(x: 800, memory: Memory(favourite: 0.85, quietMode: true), random: rnd)
        qb.onNewDownload(count: 1, senses: ds, visible: true)
        check(qb.deliveryPhase == .waitingInCorner && qb.isCarryingDownload,
              "Quiet Mode waits in corner holding download")

        let fb = Brain(x: 500, memory: Memory(favourite: 0.85, quietMode: false), random: rnd)
        for _ in 0..<700 { fb.update(1.0, ds) }
        fb.onNewDownload(count: 1, senses: ds, visible: true)
        check(fb.deliveryPhase == .fetching && !fb.isCarryingDownload,
              "Active download fetches from Dock when Quiet Mode is off")

        // 14. Hiding mid-delivery holds delivery until visible again
        let hb = Brain(x: 800, memory: Memory(favourite: 0.85), random: rnd)
        hb.onNewDownload(count: 2, senses: ds, visible: true)
        hb.update(0.2, ds)
        hb.setVisible(false, senses: ds)
        check(hb.deliveryPhase == .none && hb.pendingDeliveryCount == 2,
              "hiding mid-delivery stashes pending count (\(hb.pendingDeliveryCount))")
        hb.setVisible(true, senses: ds)
        check(hb.deliveryPhase == .fetching && hb.deliveryCount == 2 && hb.pendingDeliveryCount == 0,
              "resumes delivery cleanly when visible again")

        // 15. Tricks: playDead runs and celebrates, ignored while held
        let tb = Brain(x: 500, memory: Memory(), random: rnd)
        tb.performTrick(.playDead)
        check(tb.action == .trick && tb.activeTrick == .playDead, "starts playDead trick")
        for _ in 0..<70 { tb.update(0.05, ds) }
        check(tb.action == .happy && tb.activeTrick == nil, "playDead completes and celebrates")
        tb.grab()
        tb.performTrick(.paw)
        check(tb.action == .held && tb.activeTrick == nil, "tricks ignored while held")

        // 16. Faces inward when resting: left when on right half, right when on left half
        let fbSide = Brain(x: 850, memory: Memory(), random: rnd)
        fbSide.drop(height: 0, senses: ds)
        check(fbSide.left == true, "faces left when sitting on right side of screen")
        fbSide.x = 150
        fbSide.drop(height: 0, senses: ds)
        check(fbSide.left == false, "faces right when sitting on left side of screen")

        print(fails == 0 ? "ALL PASS" : "\(fails) FAILED")
        exit(fails == 0 ? 0 : 1)
    }
}
