// Brain.swift: calm, desktop-friendly puppy state machine (zero AppKit dependencies).
import Foundation

enum Trick: String, CaseIterable {
    case paw
    case beg
    case playDead
    case bow
    case speak

    var title: String {
        switch self {
        case .paw:      return "Give Paw"
        case .beg:      return "Sit Pretty"
        case .playDead: return "Play Dead"
        case .bow:      return "Play Bow"
        case .speak:    return "Speak"
        }
    }

    var duration: Double {
        switch self {
        case .paw:      return 2.0
        case .beg:      return 2.4
        case .playDead: return 3.2
        case .bow:      return 2.0
        case .speak:    return 1.6
        }
    }
}

enum Action: String, CaseIterable {
    case sit, tilt, walk, run, lie, sleep, yawn, happy, greet, held, fall, trick

    var fps: Double {
        switch self {
        case .sleep: return 6
        case .lie: return 8
        case .sit: return 12
        case .walk, .run: return 60
        case .trick: return 30
        default: return 30
        }
    }
}

struct Senses {
    var idle: Double = 0.0             // seconds since last user input (>= 0)
    var hour: Double = 12.0            // 0..<24
    var minX: Double = 0.0
    var maxX: Double = 1000.0
    var cursorX: Double = 500.0
    var scale: Double = 1.0
    var downloadsX: Double? = nil      // X coordinate of the Downloads icon on the macOS Dock
}

struct Memory: Codable {
    var name: String = "Mochi"
    var pets: Int = 0
    var favourite: Double = 0.82       // 0 = far left, 1 = far right
    var size: Double = 1.0
    var quietMode: Bool = false
    var bringDownloads: Bool = true

    init(name: String = "Mochi", pets: Int = 0, favourite: Double = 0.82, size: Double = 1.0, quietMode: Bool = false, bringDownloads: Bool = true) {
        self.name = name; self.pets = pets; self.favourite = favourite
        self.size = size; self.quietMode = quietMode
        self.bringDownloads = bringDownloads
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Mochi"
        pets = try c.decodeIfPresent(Int.self, forKey: .pets) ?? 0
        favourite = try c.decodeIfPresent(Double.self, forKey: .favourite) ?? 0.82
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? 1.0
        quietMode = try c.decodeIfPresent(Bool.self, forKey: .quietMode) ?? false
        bringDownloads = try c.decodeIfPresent(Bool.self, forKey: .bringDownloads) ?? true
    }
}

enum DeliveryPhase: Equatable {
    case none
    case fetching          // running to the Downloads icon on the Dock (or nearest edge)
    case grabbing          // dipping nose at the Downloads icon to pluck the file
    case delivering        // trotting back with file in mouth toward pointer
    case presenting        // sitting beside pointer offering file (10s timeout)
    case waitingInCorner   // focus (10+ min) or Quiet Mode: waiting calmly in corner with file
}

/// Pure, testable gesture classifier: quick click (<0.35s, <=5px) vs hold (>=0.35s, <=5px) vs drag (>5px).
struct PressGesture {
    enum Outcome: Equatable { case none, startedDrag, openedFan, quickClick, endedDrag }

    static let holdSeconds: Double = 0.35
    static let dragPixels: Double = 5.0

    private(set) var active = false
    private(set) var dragging = false
    private(set) var fanOpened = false
    private var startX = 0.0
    private var startY = 0.0
    private var startTime = 0.0

    mutating func begin(x: Double, y: Double, at now: Double) {
        active = true; dragging = false; fanOpened = false
        startX = x; startY = y; startTime = now
    }

    mutating func move(x: Double, y: Double) -> Outcome {
        guard active, !dragging, !fanOpened else { return .none }
        if hypot(x - startX, y - startY) > Self.dragPixels {
            dragging = true
            return .startedDrag
        }
        return .none
    }

    mutating func checkHold(at now: Double) -> Outcome {
        guard active, !dragging, !fanOpened else { return .none }
        if now - startTime >= Self.holdSeconds {
            fanOpened = true
            return .openedFan
        }
        return .none
    }

    mutating func end() -> Outcome {
        guard active else { return .none }
        let wasDrag = dragging
        let wasFan = fanOpened
        active = false; dragging = false; fanOpened = false
        if wasDrag { return .endedDrag }
        if wasFan { return .none }
        return .quickClick
    }
}

enum Tuning {
    static let napWhenIdle: Double = 180.0      // 3 min away: yawn -> lie -> sleep
    static let greetAfter: Double = 300.0       // 5 min away (or Mac sleep): happy greet on return
    static let breakDecayIdle: Double = 120.0   // 2+ min pause decays work streak
    static let focusAfter: Double = 10 * 60.0   // 10 min steady work: settle down calmly
    static let nudgeAfter: Double = 50 * 60.0   // 50 min nonstop: gentle corner cue (never steals cursor)
    static let nudgeAgain: Double = 30 * 60.0
}

final class Brain {
    enum Step {
        case act(Action, Double)
        case go(Double, run: Bool)
        case goToCursor(run: Bool)
    }

    private(set) var action: Action = .sit
    private(set) var activeTrick: Trick? = nil
    private(set) var t: Double = 0.0
    private(set) var left: Bool = false
    var x: Double
    var height: Double = 0.0
    var memory: Memory

    private(set) var tired: Double = 0.0
    private(set) var energy: Double = 0.8
    private(set) var streak: Double = 0.0
    private(set) var nudges: Int = 0

    // Download delivery state
    private(set) var deliveryPhase: DeliveryPhase = .none
    private(set) var deliveryCount: Int = 0
    private(set) var pendingDeliveryCount: Int = 0
    private var presentTimeLeft: Double = 0.0
    private var grabTimeLeft: Double = 0.0

    var isCarryingDownload: Bool {
        deliveryPhase == .delivering || deliveryPhase == .presenting || deliveryPhase == .waitingInCorner
    }

    private var sinceNudge: Double = 1e9
    private var away: Bool = false
    private var headingToBed: Bool = false
    private var pendingCall: Bool = false
    private var fallSpeed: Double = 0.0
    private var plan: [Step] = []
    private var stepLeft: Double = 0.0
    private var target: Double?
    private var rng: () -> Double

    init(x: Double, memory: Memory = Memory(), random: @escaping () -> Double = { Double.random(in: 0..<1) }) {
        self.x = x
        self.memory = memory
        self.rng = random
        self.plan = [.act(.greet, 1.5), .act(.sit, 6.0)]
        next(Senses(cursorX: x))
    }

    var fps: Double { deliveryPhase == .grabbing ? 30 : action.fps }

    func favouriteX(in s: Senses) -> Double {
        let hi = max(s.minX, s.maxX)
        return s.minX + min(1, max(0, memory.favourite)) * (hi - s.minX)
    }

    static func tiredness(_ hour: Double) -> Double {
        let h = hour < 12 ? hour + 24 : hour
        if h < 22 || h >= 30.5 { return 0 }
        if h < 25 { return (h - 22) / 3 }
        return h < 29 ? 1 : (30.5 - h) / 1.5
    }

    // MARK: - User interactions

    func pet() {
        guard action != .held, action != .fall else { return }
        memory.pets += 1
        energy = min(1, energy + 0.05)
        headingToBed = false
        plan = [.act(.happy, 1.8), .act(.sit, 5.0)]
        target = nil
        next(Senses(cursorX: x))
    }

    func grab() {
        plan = []
        target = nil
        headingToBed = false
        pendingCall = false
        begin(.held)
    }

    func drop(height h: Double, senses s: Senses) {
        let hi = max(s.minX, s.maxX)
        x = min(max(x, s.minX), hi)
        height = max(0, h)
        fallSpeed = 0
        plan = [.act(.sit, 4.0)]
        let span = max(1, hi - s.minX)
        memory.favourite = memory.favourite * 0.6 + min(1, max(0, (x - s.minX) / span)) * 0.4
        faceInward(in: s)
        if height > 2 {
            begin(.fall)
        } else {
            height = 0
            next(s)
        }
    }

    func call() {
        headingToBed = false
        plan = [.goToCursor(run: true), .act(.greet, 1.6), .act(.sit, 6.0)]
        stepLeft = 0
        target = nil
        pendingCall = true
    }

    func performTrick(_ trick: Trick) {
        guard action != .held, action != .fall else { return }
        headingToBed = false
        pendingCall = false
        target = nil
        activeTrick = trick
        plan = [.act(.trick, trick.duration), .act(.happy, 1.2), .act(.sit, 6.0)]
        next(Senses(cursorX: x))
    }

    func performRandomTrick() {
        let all = Trick.allCases
        let idx = min(all.count - 1, Int(rng() * Double(all.count)))
        performTrick(all[idx])
    }

    func markWakeFromSleep(elapsed: Double) {
        if elapsed >= Tuning.greetAfter {
            away = true
            streak = 0
        } else if elapsed >= Tuning.breakDecayIdle {
            streak = max(0, streak - elapsed * 2)
        }
    }

    // MARK: - Download Delivery

    func onNewDownload(count: Int, senses s: Senses, visible: Bool) {
        guard memory.bringDownloads, count > 0 else { return }
        if !visible {
            pendingDeliveryCount += count
            return
        }
        // If already actively fetching/digging/delivering, fold into the active trip with updated count
        if deliveryPhase == .fetching || deliveryPhase == .grabbing || deliveryPhase == .delivering {
            deliveryCount += count
            return
        }

        deliveryCount = count
        headingToBed = false
        if memory.quietMode {
            deliveryPhase = .waitingInCorner
            presentTimeLeft = 30.0
            let bed = favouriteX(in: s)
            if abs(x - bed) > 25 {
                plan = [.go(bed, run: false), .act(.sit, 30.0)]
            } else {
                plan = [.act(.sit, 30.0)]
            }
            next(s)
        } else {
            deliveryPhase = .fetching
            let hi = max(s.minX, s.maxX)
            let fetchX: Double
            if let dx = s.downloadsX {
                fetchX = min(max(dx, s.minX), hi)
            } else {
                fetchX = abs(x - s.minX) <= abs(hi - x)
                    ? (s.minX - 95.0 * s.scale)
                    : (hi + 95.0 * s.scale)
            }
            target = fetchX
            left = fetchX < x
            plan = []
            begin(.run)
        }
    }

    func setVisible(_ visible: Bool, senses s: Senses) {
        if !visible {
            if deliveryPhase != .none {
                pendingDeliveryCount += deliveryCount
                deliveryPhase = .none
                deliveryCount = 0
                presentTimeLeft = 0
                target = nil
                plan = [.act(.sit, 4.0)]
                let hi = max(s.minX, s.maxX)
                x = min(max(x, s.minX), hi)
                begin(.sit)
            }
        } else if pendingDeliveryCount > 0 {
            let count = pendingDeliveryCount
            pendingDeliveryCount = 0
            onNewDownload(count: count, senses: s, visible: true)
        }
    }

    func claimDelivery() {
        guard deliveryPhase != .none else { return }
        deliveryPhase = .none
        deliveryCount = 0
        presentTimeLeft = 0
        plan = [.act(.happy, 1.4), .act(.sit, 5.0)]
        target = nil
        next(Senses(cursorX: x))
    }

    // MARK: - Tick

    func update(_ dtReal: Double, _ s: Senses) {
        let real = max(0, dtReal)
        let dt = min(real, 0.25)
        let idle = max(0, s.idle)
        let hi = max(s.minX, s.maxX)

        t += dt
        tired = Brain.tiredness(s.hour)
        sinceNudge += real
        energy += dt * (action == .sleep ? 1 / 400 : action == .run ? -1 / 90 : -1 / 2400)
        energy = min(1, max(0, energy))

        // Work-streak tracking: ignore sleep gaps (real >= 5) and decay on 2+ min breaks.
        if idle > Tuning.greetAfter || real > Tuning.greetAfter {
            away = true
            streak = 0
        } else if idle >= Tuning.breakDecayIdle {
            streak = max(0, streak - dt * 2.5)
        } else if idle < 60 && real < 5 {
            streak += real
        }

        if action == .held { return }

        if action == .fall {
            fallSpeed += 1500 * dt
            height -= fallSpeed * dt
            if height <= 0 {
                height = 0
                next(s)
            }
            return
        }

        if pendingCall {
            pendingCall = false
            next(s)
            return
        }

        // Active download delivery handling
        if deliveryPhase == .fetching, let goal = target {
            let speed = 260.0 * s.scale * dt
            if abs(goal - x) <= speed {
                x = goal
                target = nil
                deliveryPhase = .grabbing
                grabTimeLeft = 0.95
                begin(.sit)
            } else {
                x += goal > x ? speed : -speed
            }
            return
        }

        if deliveryPhase == .grabbing {
            grabTimeLeft -= dt
            if grabTimeLeft <= 0 {
                deliveryPhase = .delivering
                let side = s.cursorX > x ? -1.0 : 1.0
                let dest = min(max(s.cursorX + side * 95.0 * s.scale, s.minX), hi)
                target = dest
                left = dest < x
                begin(.walk)
            }
            return
        }

        if deliveryPhase == .delivering, let goal = target {
            let speed = 115.0 * s.scale * dt
            let g = min(max(goal, s.minX), hi)
            if abs(g - x) <= speed {
                x = g
                target = nil
                deliveryPhase = .presenting
                presentTimeLeft = 10.0
                left = s.cursorX < x
                begin(.sit)
            } else {
                x += g > x ? speed : -speed
            }
            return
        }

        if deliveryPhase == .presenting {
            presentTimeLeft -= dt
            if presentTimeLeft <= 0 {
                // Ignored for ~10s: drop delivery and wander back to corner (file stays in fan)
                deliveryPhase = .none
                deliveryCount = 0
                let bed = favouriteX(in: s)
                plan = [.go(bed, run: false), .act(.sit, 8.0)]
                next(s)
            }
            return
        }

        if deliveryPhase == .waitingInCorner {
            if let goal = target {
                let speed = 50.0 * s.scale * dt
                let g = min(max(goal, s.minX), hi)
                if abs(g - x) <= speed {
                    x = g; target = nil; begin(.sit)
                } else {
                    x += g > x ? speed : -speed
                }
            } else {
                presentTimeLeft -= dt
                if presentTimeLeft <= 0 {
                    deliveryPhase = .none
                    deliveryCount = 0
                }
            }
            x = min(max(x, s.minX), hi)
            return
        }

        // User returned after 5+ min away
        if away && idle < 5 {
            away = false
            headingToBed = false
            if memory.quietMode || tired > 0.65 {
                plan = [.act(.sit, 1.5), .act(.yawn, 2.0), .act(.sit, 8.0)]
            } else {
                plan = [.goToCursor(run: true), .act(.greet, 1.9), .act(.sit, 6.0)]
            }
            next(s)
            return
        }

        // User returned during the 3-5 min wind-down: cancel the 10-min nap gently
        if headingToBed && idle < 5 {
            headingToBed = false
            plan = [.act(.sit, 6.0)]
            next(s)
            return
        }

        // User stepped away for 3+ min: curl up
        if idle > Tuning.napWhenIdle && action != .sleep && !headingToBed {
            plan = [.act(.yawn, 2.0), .act(.lie, 4.0), .act(.sleep, 600.0)]
            headingToBed = true
            next(s)
            return
        }

        // Advance active movement or timed step
        if action == .trick, let _ = activeTrick {
            stepLeft -= dt
            if stepLeft <= 0 {
                height = 0
                activeTrick = nil
                next(s)
            }
        } else if let goal = target {
            let speed = (action == .run ? 148 : 50) * s.scale * dt
            let g = min(max(goal, s.minX), hi)
            if abs(g - x) <= speed {
                x = g
                target = nil
                next(s)
            } else {
                x += g > x ? speed : -speed
            }
        } else {
            stepLeft -= dt
            if stepLeft <= 0 { next(s) }
        }

        x = min(max(x, s.minX), hi)
    }

    // MARK: - Planner

    private func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * rng() }

    private func begin(_ a: Action) {
        if a != .trick {
            activeTrick = nil
            if a != .fall { height = 0 }
        }
        if a != action || a == .happy || a == .yawn || a == .tilt || a == .greet || a == .trick {
            t = 0
        }
        action = a
    }

    private func faceInward(in s: Senses) {
        let hi = max(s.minX, s.maxX)
        let mid = (s.minX + hi) * 0.5
        left = x > mid
    }

    private func next(_ s: Senses) {
        if plan.isEmpty { choose(s) }
        let step = plan.removeFirst()
        switch step {
        case .act(let a, let d):
            target = nil
            stepLeft = d
            if a == .sit || a == .lie || a == .sleep || a == .yawn || a == .tilt || a == .happy || a == .greet {
                faceInward(in: s)
            }
            begin(a)
        case .go(let gx, let run):
            head(for: gx, run, s)
        case .goToCursor(let run):
            let side = s.cursorX > x ? -1.0 : 1.0
            head(for: s.cursorX + side * 95 * s.scale, run, s)
        }
    }

    private func head(for gx: Double, _ run: Bool, _ s: Senses) {
        let hi = max(s.minX, s.maxX)
        let g = min(max(gx, s.minX), hi)
        if abs(g - x) < 12 {
            stepLeft = 0
            target = nil
            if plan.isEmpty { plan = [.act(.sit, 4.0)] }
            next(s)
            return
        }
        left = g < x
        target = g
        begin(run ? .run : .walk)
    }

    private func choose(_ s: Senses) {
        headingToBed = false
        let idle = max(0, s.idle)
        let hi = max(s.minX, s.maxX)
        let bed = s.minX + memory.favourite * (hi - s.minX)

        if idle > Tuning.napWhenIdle {
            headingToBed = true
            plan = [.act(.sleep, 600.0)]
            return
        }

        // Quiet mode: stay calm in his corner (sit / lie / sleep only)
        if memory.quietMode {
            let r = rng()
            if abs(x - bed) > 30 {
                plan = [.go(bed, run: false), .act(.lie, between(60, 140))]
            } else if r < 0.45 {
                plan = [.act(.sleep, between(180, 420))]
            } else if r < 0.85 {
                plan = [.act(.lie, between(60, 150))]
            } else {
                plan = [.act(.sit, between(20, 45))]
            }
            return
        }

        // Polite break cue after 50 min nonstop: gentle tilt + yawn in place (never hijacks cursor)
        if streak > Tuning.nudgeAfter && sinceNudge > Tuning.nudgeAgain {
            sinceNudge = 0
            nudges += 1
            plan = [.act(.sit, 1.5), .act(.tilt, 2.4), .act(.yawn, 2.0), .act(.sit, 15.0)]
            return
        }

        if action == .sleep {
            plan = [.act(.yawn, 2.0), .act(.sit, between(6, 14))]
            return
        }

        let r = rng()
        let focus = streak > Tuning.focusAfter

        if tired > 0.8 || energy < 0.2 {
            plan = r < 0.75
                ? [.act(.yawn, 2.0), .go(bed, run: false), .act(.lie, between(8, 18)), .act(.sleep, between(240, 600))]
                : [.act(.sit, between(10, 22)), .act(.yawn, 2.0)]
        } else if focus {
            // Deep focus: mostly calm resting in peripheral vision
            if r < 0.55 {
                plan = [.act(.lie, between(70, 180))]
            } else if r < 0.85 {
                plan = [.go(bed, run: false), .act(.lie, 12), .act(.sleep, between(120, 300))]
            } else {
                plan = [.act(.sit, between(25, 55))]
            }
        } else {
            // Light browsing: warm, low-distraction presence
            if r < 0.40 {
                plan = [.act(.sit, between(10, 24))]
            } else if r < 0.55 {
                plan = [.act(.sit, 2.0), .act(.tilt, 2.4), .act(.sit, between(6, 12))]
            } else if r < 0.75 {
                let offset = (rng() < 0.5 ? -1.0 : 1.0) * between(70, 280)
                plan = [.go(x + offset, run: false), .act(.sit, between(8, 18))]
            } else {
                plan = [.act(.lie, between(25, 70))]
            }
        }
    }
}
