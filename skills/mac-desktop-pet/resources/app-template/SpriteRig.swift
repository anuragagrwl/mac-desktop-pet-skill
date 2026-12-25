// SpriteRig.swift: loads transparent PNG poses/frame sequences, renders smooth
// procedural squash-and-stretch/breathing/tilt, and provides pixel-accurate alpha hit-testing.
import AppKit
import CoreGraphics

final class SpriteFrame {
    let image: CGImage
    let hitW: Int
    let hitH: Int
    let hitMask: [UInt8]   // 1 where alpha > 16, 0 where transparent

    init(_ image: CGImage) {
        self.image = image
        let mw = 64, mh = 64
        self.hitW = mw
        self.hitH = mh
        var rgba = [UInt8](repeating: 0, count: mw * mh * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(
            data: &rgba, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: mw * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) {
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: mw, height: mh))
        }
        var mask = [UInt8](repeating: 0, count: mw * mh)
        for i in 0..<(mw * mh) {
            mask[i] = rgba[i * 4 + 3] > 16 ? 1 : 0
        }
        self.hitMask = mask
    }

    /// Point in normalized image coordinates (0...1, 0...1), origin at bottom-left.
    func contains(nx: Double, ny: Double) -> Bool {
        guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return false }
        let px = min(hitW - 1, max(0, Int(nx * Double(hitW))))
        // CGContext drew with origin bottom-left, so row 0 in memory is top (ny = 1)
        let py = min(hitH - 1, max(0, Int((1.0 - ny) * Double(hitH))))
        return hitMask[py * hitW + px] != 0
    }
}

final class SpriteRig {
    static let baseSize: Double = 152.0   // default desktop window width/height in pt (~130 px puppy inside)

    private var poses: [String: SpriteFrame] = [:]
    private var sequences: [Action: [SpriteFrame]] = [:]

    init() {
        loadAll()
    }

    private func posesDirectory() -> URL? {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("poses"),
           FileManager.default.fileExists(atPath: res.path) {
            return res
        }
        let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/poses")
        if FileManager.default.fileExists(atPath: local.path) {
            return local
        }
        return nil
    }

    private func loadPNG(_ url: URL) -> SpriteFrame? {
        guard let ns = NSImage(contentsOf: url),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return SpriteFrame(cg)
    }

    private func loadAll() {
        guard let dir = posesDirectory(),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        let pngs = files.filter { $0.pathExtension.lowercased() == "png" }.sorted { $0.lastPathComponent < $1.lastPathComponent }

        // 1. Load named individual poses (e.g., 01_sit.png -> key "sit", 02_sit_blink.png -> "sit_blink")
        let keyMap: [(suffix: String, key: String)] = [
            ("01_sit.png", "sit"),
            ("02_sit_blink.png", "sit_blink"),
            ("03_sit_happy.png", "sit_happy"),
            ("04_sit_yawn.png", "sit_yawn"),
            ("05_walk_1.png", "walk_1"),
            ("06_walk_2.png", "walk_2"),
            ("07_walk_3.png", "walk_3"),
            ("08_lie.png", "lie"),
            ("09_sleep.png", "sleep"),
            ("10_held.png", "held"),
            ("grab_dig.png", "grab_dig"),
            ("grab_dig_1.png", "grab_dig_1"),
            ("grab_dig_2.png", "grab_dig_2"),
            ("trick_paw.png", "trick_paw"),
            ("trick_beg.png", "trick_beg"),
            ("trick_play_dead.png", "trick_play_dead"),
            ("trick_bow.png", "trick_bow"),
        ]
        for file in pngs {
            let name = file.lastPathComponent.lowercased()
            for entry in keyMap where name == entry.suffix || name == "\(entry.key).png" {
                if let frame = loadPNG(file) { poses[entry.key] = frame }
            }
        }

        // 2. Auto-discover full frame sequences if present (e.g. walk_00.png, walk_01.png, ...)
        for action in Action.allCases {
            let prefix = "\(action.rawValue)_"
            let seqFiles = pngs.filter {
                let n = $0.deletingPathExtension().lastPathComponent.lowercased()
                return n.hasPrefix(prefix) && Int(n.dropFirst(prefix.count)) != nil
            }
            if !seqFiles.isEmpty {
                let frames = seqFiles.compactMap { loadPNG($0) }
                if !frames.isEmpty { sequences[action] = frames }
            }
        }
    }

    private func isBlinking(_ t: Double) -> Bool {
        let phase = t.truncatingRemainder(dividingBy: 4.5)
        return (phase > 4.05 && phase < 4.20) || (phase > 4.28 && phase < 4.38)
    }

    /// Returns primary frame, optional next frame for smooth crossfade, blend factor (0...1), and whether from a full sequence.
    private func selectFrames(action: Action, t: Double, trick: Trick? = nil) -> (primary: SpriteFrame?, next: SpriteFrame?, blend: Double, fromSequence: Bool) {
        if action == .walk || action == .run, sequences[action] == nil {
            let walkKeys = ["walk_1", "walk_2", "walk_3", "walk_2"].compactMap { poses[$0] }
            if walkKeys.count >= 2 {
                let period = action == .run ? 0.36 : 0.58
                let cyclePos = (t / period).truncatingRemainder(dividingBy: 1.0)
                let scaled = max(0, cyclePos) * Double(walkKeys.count)
                let idx = Int(floor(scaled)) % walkKeys.count
                let nextIdx = (idx + 1) % walkKeys.count
                let frac = scaled - floor(scaled)
                // Smooth crossfade during the last 38% of each stride beat
                let blend: Double
                if frac > 0.62 {
                    let u = (frac - 0.62) / 0.38
                    blend = u * u * (3 - 2 * u)
                } else {
                    blend = 0
                }
                return (walkKeys[idx], walkKeys[nextIdx], blend, false)
            }
        }
        let (f, seq) = selectFrame(action: action, t: t, trick: trick)
        return (f, nil, 0, seq)
    }

    private func selectFrame(action: Action, t: Double, trick: Trick? = nil) -> (frame: SpriteFrame?, fromSequence: Bool) {
        if action == .trick, let tr = trick {
            let fallback = poses["sit"] ?? poses.values.first
            switch tr {
            case .paw:
                let p = min(1.0, t / tr.duration)
                return ((p > 0.10 && p < 0.88) ? (poses["trick_paw"] ?? fallback) : (poses["sit_happy"] ?? fallback), false)
            case .beg:
                let p = min(1.0, t / tr.duration)
                return ((p > 0.08 && p < 0.90) ? (poses["trick_beg"] ?? fallback) : (poses["sit_happy"] ?? fallback), false)
            case .playDead:
                let p = min(1.0, t / tr.duration)
                if p < 0.12 { return (poses["sit"] ?? fallback, false) }
                if p < 0.86 { return (poses["trick_play_dead"] ?? poses["sleep"] ?? fallback, false) }
                return (poses["sit_happy"] ?? fallback, false)
            case .bow:
                let p = min(1.0, t / tr.duration)
                return ((p > 0.10 && p < 0.88) ? (poses["trick_bow"] ?? poses["grab_dig"] ?? fallback) : (poses["sit_happy"] ?? fallback), false)
            case .speak:
                let p = min(1.0, t / tr.duration)
                let barking = (p > 0.12 && p < 0.36) || (p > 0.52 && p < 0.78)
                return (barking ? (poses["sit_yawn"] ?? fallback) : (poses["sit_happy"] ?? fallback), false)
            }
        }
        if let seq = sequences[action], !seq.isEmpty {
            let idx = Int(floor(t * action.fps)) % seq.count
            return (seq[max(0, idx)], true)
        }
        let fallback = poses["sit"] ?? poses.values.first
        switch action {
        case .sit:
            if isBlinking(t), let b = poses["sit_blink"] { return (b, false) }
            return (poses["sit"] ?? fallback, false)
        case .tilt:
            return (poses["sit"] ?? fallback, false)
        case .yawn:
            return (poses["sit_yawn"] ?? poses["sit"] ?? fallback, false)
        case .happy, .greet:
            return (poses["sit_happy"] ?? poses["sit"] ?? fallback, false)
        case .walk, .run:
            let walkKeys = ["walk_1", "walk_2", "walk_3", "walk_2"].compactMap { poses[$0] }
            if walkKeys.count >= 2 {
                let period = action == .run ? 0.36 : 0.62
                let idx = Int(floor((t / period) * Double(walkKeys.count))) % walkKeys.count
                return (walkKeys[max(0, idx)], false)
            }
            return (action == .run ? (poses["sit_happy"] ?? fallback) : (poses["sit"] ?? fallback), false)
        case .lie:
            if let lie = poses["lie"] { return (lie, false) }
            return (poses["sleep"] ?? fallback, false)
        case .sleep:
            return (poses["sleep"] ?? fallback, false)
        case .held, .fall, .trick:
            return (poses["held"] ?? poses["sit"] ?? fallback, false)
        }
    }

    /// Subtle procedural transform so still keyframe poses feel genuinely alive.
    private func motionTransform(action: Action, t: Double, fromSequence: Bool, trick: Trick? = nil) -> (dx: Double, dy: Double, sx: Double, sy: Double, rot: Double, centerPivot: Bool) {
        if fromSequence { return (0, 0, 1, 1, 0, false) }
        switch action {
        case .sit:
            let b = sin(t / 2.8 * 2 * .pi)
            return (0, 0, 1.0 - b * 0.010, 1.0 + b * 0.016, 0, false)
        case .tilt:
            let ramp = min(1.0, min(t / 0.28, max(0.0, (2.4 - t) / 0.35)))
            let k = ramp * ramp * (3 - 2 * ramp)
            return (0, 0, 1.0, 1.0 + 0.015 * k, 0.16 * k, false)
        case .yawn:
            let ramp = min(1.0, min(t / 0.35, max(0.0, (2.0 - t) / 0.40)))
            let k = ramp * ramp * (3 - 2 * ramp)
            return (0, 0, 1.0 - 0.02 * k, 1.0 + 0.04 * k, -0.05 * k, false)
        case .walk, .run:
            // Phase-locked to the exact same period as selectFrames (0.58s walk, 0.36s run)
            let period = action == .run ? 0.36 : 0.58
            let phase = (t / period) * 2 * .pi
            // Gentle double-beat vertical stride bob (peaks on passing frames) with zero jittery rocking
            let bob = (1.0 - cos(phase * 2.0)) * 0.5
            let hop = bob * (action == .run ? 5.5 : 2.2)
            let lean = action == .run ? -0.025 : 0.0
            return (0, hop, 1.0, 1.0 + bob * (action == .run ? 0.025 : 0.010), lean, false)
        case .lie:
            let b = sin(t / 3.4 * 2 * .pi)
            return (0, 0, 1.0 + b * 0.012, 1.0 + b * 0.018, 0, false)
        case .sleep:
            let b = sin(t / 4.2 * 2 * .pi)
            return (0, 0, 1.0 + b * 0.015, 1.0 + b * 0.024, 0, false)
        case .happy, .greet:
            let hop = abs(sin(t / 0.42 * .pi))
            let amp = action == .greet ? 16.0 : 12.0
            let sy = 1.0 + (hop - 0.35) * 0.09
            let sx = 1.0 - (hop - 0.35) * 0.06
            let wobble = sin(t / 0.42 * .pi) * 0.06
            return (0, hop * amp, sx, sy, wobble, false)
        case .held:
            let sway = sin(t / 1.1 * 2 * .pi) * 0.09
            return (0, 0, 0.96, 1.05, sway, false)
        case .fall:
            return (0, 0, 0.94, 1.07, 0.04, false)
        case .trick:
            guard let tr = trick else { return (0, 0, 1, 1, 0, false) }
            let p = min(1.0, max(0.0, t / tr.duration))
            switch tr {
            case .paw:
                let wave = sin(p * 3.0 * .pi) * 0.03
                let lift = sin(min(1.0, p / 0.25) * .pi * 0.5) * 2.5
                return (0, lift, 1.0, 1.0 + 0.02 * abs(sin(p * 2 * .pi)), wave, false)
            case .beg:
                let sway = sin(p * 4.0 * .pi) * 0.035
                let bounce = abs(sin(p * 3.0 * .pi)) * 4.5
                return (0, bounce, 0.99, 1.02, sway, false)
            case .playDead:
                if p < 0.14 {
                    let a = p / 0.14
                    return (0, sin(a * .pi) * 10.0, 1.0, 1.0, 0, false)
                } else if p < 0.86 {
                    let b = sin(p * 4.0 * .pi) * 0.008
                    return (0, 0, 1.0 + b, 1.0 - b, 0, false)
                } else {
                    let a = (p - 0.86) / 0.14
                    return (0, sin(a * .pi) * 10.0, 1.0, 1.0, 0, false)
                }
            case .bow:
                let wag = abs(sin(p * 4.0 * .pi)) * 3.5
                return (0, wag, 1.02, 0.98, sin(p * 4.0 * .pi) * 0.025, false)
            case .speak:
                let bark1 = (p > 0.10 && p < 0.38) ? sin((p - 0.10) / 0.28 * .pi) : 0.0
                let bark2 = (p > 0.50 && p < 0.80) ? sin((p - 0.50) / 0.30 * .pi) : 0.0
                let k = max(bark1, bark2)
                return (0, k * 8.0, 1.0 - 0.04 * k, 1.0 + 0.06 * k, -0.05 * k, false)
            }
        }
    }

    /// Hop lift formula from spec: for 0.30 < q < 0.80, a = (q - 0.30)/0.50, lift = 4*a*(1-a)*h
    /// where h = 11 for walk and 16 for run (in 160x140 units).
    static func hopLift(action: Action, t: Double) -> Double {
        let period: Double
        let h: Double
        switch action {
        case .walk: period = 0.54; h = 11.0
        case .run:  period = 0.34; h = 16.0
        default:    return 0.0
        }
        let q = (t / period).truncatingRemainder(dividingBy: 1.0)
        guard q > 0.30 && q < 0.80 else { return 0.0 }
        let a = (q - 0.30) / 0.50
        return 4.0 * a * (1.0 - a) * h
    }

    /// Rect of the carried file preview in view coordinates (bottom-left origin).
    func carriedRect(in bounds: CGRect, action: Action, t: Double, left: Bool) -> CGRect {
        let pad = bounds.width * 0.06
        let drawSize = bounds.width - pad * 2
        // Mouth is at (90, 85) in 160x140 (y-down) -> normalized (0.5625, yUp = 1 - 85/140 = 0.393)
        let mouthNX: CGFloat = left ? (1.0 - 90.0 / 160.0) : (90.0 / 160.0)
        let mouthNY: CGFloat = 1.0 - 85.0 / 140.0
        let liftUnits = CGFloat(SpriteRig.hopLift(action: action, t: t))
        let liftPx = liftUnits * (drawSize / 140.0)

        let cardSize = drawSize * 0.30
        let cx = pad + mouthNX * drawSize
        let cy = pad * 0.5 + mouthNY * drawSize + liftPx
        return CGRect(x: cx - cardSize / 2, y: cy - cardSize / 2, width: cardSize, height: cardSize)
    }

    func draw(in ctx: CGContext, bounds: CGRect, action: Action, t: Double, left: Bool, trick: Trick? = nil, grabbingDownload: Bool = false, carriedImage: CGImage? = nil, carriedCount: Int = 0) {
        ctx.clear(bounds)
        var (baseFrame, nextFrame, blend, fromSeq) = selectFrames(action: action, t: t, trick: trick)
        if grabbingDownload {
            let p = min(1.0, max(0.0, t / 0.95))
            if p >= 0.80, let happy = poses["sit_happy"] {
                baseFrame = happy; nextFrame = nil; blend = 0
            } else if let d1 = poses["grab_dig_1"], let d2 = poses["grab_dig_2"] {
                let stroke = (t / 0.14).truncatingRemainder(dividingBy: 2.0)
                let first = stroke < 1.0
                let frac = stroke - floor(stroke)
                baseFrame = first ? d1 : d2
                nextFrame = first ? d2 : d1
                blend = frac > 0.65 ? (frac - 0.65) / 0.35 : 0
            } else if let d = poses["grab_dig"] {
                baseFrame = d; nextFrame = nil; blend = 0
            }
        }
        guard let frame = baseFrame else { return }

        var m = motionTransform(action: action, t: t, fromSequence: fromSeq, trick: trick)
        if grabbingDownload {
            // Crisp 2-frame alternating paw-digging with subtle forward energy + happy pop-up
            let p = min(1.0, max(0.0, t / 0.95))
            if p < 0.80 {
                let dig = abs(sin(t / 0.14 * .pi))
                m = (0, -dig * 2.0, 1.0 + dig * 0.018, 1.0 - dig * 0.022, 0, false)
            } else {
                let a = (p - 0.80) / 0.20
                let pop = sin(a * .pi)
                m = (0, pop * 11.0, 1.0 - pop * 0.04, 1.0 + pop * 0.06, 0, false)
            }
        }
        let pad: CGFloat = bounds.width * 0.06
        let drawSize = bounds.width - pad * 2
        // Align walk/run/dig paws to the exact same ground line as sit (eliminates vertical pop)
        let isLowStance = (action == .walk || action == .run) || (grabbingDownload && t / 0.95 < 0.80)
        let groundAlignY: CGFloat = isLowStance ? (-drawSize * 0.055) : 0

        ctx.saveGState()
        ctx.interpolationQuality = .high
        let drawRect: CGRect
        if m.centerPivot {
            let cx = bounds.midX + CGFloat(m.dx)
            let cy = pad * 0.5 + drawSize * 0.48 + CGFloat(m.dy) + groundAlignY
            ctx.translateBy(x: cx, y: cy)
            if left { ctx.scaleBy(x: -1, y: 1) }
            ctx.rotate(by: CGFloat(m.rot))
            ctx.scaleBy(x: CGFloat(m.sx), y: CGFloat(m.sy))
            drawRect = CGRect(x: -drawSize / 2, y: -drawSize * 0.48, width: drawSize, height: drawSize)
        } else {
            let anchorX = bounds.midX + CGFloat(m.dx)
            let anchorY = pad * 0.5 + CGFloat(m.dy) + groundAlignY
            ctx.translateBy(x: anchorX, y: anchorY)
            if left { ctx.scaleBy(x: -1, y: 1) }
            ctx.rotate(by: CGFloat(m.rot))
            ctx.scaleBy(x: CGFloat(m.sx), y: CGFloat(m.sy))
            drawRect = CGRect(x: -drawSize / 2, y: 0, width: drawSize, height: drawSize)
        }

        if let nf = nextFrame, blend > 0.01 {
            ctx.setAlpha(CGFloat(1.0 - blend))
            ctx.draw(frame.image, in: drawRect)
            ctx.setAlpha(CGFloat(blend))
            ctx.draw(nf.image, in: drawRect)
            ctx.setAlpha(1.0)
        } else {
            ctx.draw(frame.image, in: drawRect)
        }
        ctx.restoreGState()

        if let preview = carriedImage {
            let cardRect = carriedRect(in: bounds, action: action, t: t, left: left)
            drawCarriedPreview(preview, count: carriedCount, in: ctx, rect: cardRect, left: left)
        }

        drawOverlayEffects(in: ctx, bounds: bounds, action: action, t: t, left: left, trick: trick, grabbingDownload: grabbingDownload)
    }

    private func drawCarriedPreview(_ image: CGImage, count: Int, in ctx: CGContext, rect: CGRect, left: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY)
        ctx.rotate(by: left ? 0.14 : -0.14)
        let local = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
        let path = CGPath(roundedRect: local, cornerWidth: 6, cornerHeight: 6, transform: nil)

        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 5, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)

        let inset = local.insetBy(dx: 2.5, dy: 2.5)
        let innerPath = CGPath(roundedRect: inset, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.saveGState()
        ctx.addPath(innerPath)
        ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(image, in: inset)
        ctx.restoreGState()

        // Count badge when multiple files arrived at once
        if count > 1 {
            let badgeSize: CGFloat = max(16, rect.width * 0.42)
            let badgeRect = CGRect(x: local.maxX - badgeSize * 0.65, y: local.maxY - badgeSize * 0.65, width: badgeSize, height: badgeSize)
            ctx.setFillColor(CGColor(red: 0.14, green: 0.48, blue: 0.98, alpha: 1.0))
            ctx.fillEllipse(in: badgeRect)

            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            let text = NSAttributedString(
                string: "\(min(count, 99))",
                attributes: [
                    .font: NSFont.systemFont(ofSize: badgeSize * 0.58, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
            )
            let sz = text.size()
            text.draw(at: NSPoint(x: badgeRect.midX - sz.width / 2, y: badgeRect.midY - sz.height / 2))
            NSGraphicsContext.restoreGraphicsState()
        }
        ctx.restoreGState()
    }

    private func drawOverlayEffects(in ctx: CGContext, bounds: CGRect, action: Action, t: Double, left: Bool, trick: Trick? = nil, grabbingDownload: Bool = false) {
        let s = bounds.width / 152.0
        if grabbingDownload {
            // Cute little rummaging puffs / paper-sparkle flecks flying up while digging in Downloads
            let p = min(1.0, max(0.0, t / 0.95))
            if p > 0.14 && p < 0.84 {
                let dir: CGFloat = left ? -1.0 : 1.0
                for i in 0..<4 {
                    let localP = ((p - 0.14) / 0.70 + Double(i) * 0.22).truncatingRemainder(dividingBy: 1.0)
                    let px = bounds.midX + dir * (18.0 + CGFloat(localP) * 26.0 + CGFloat(i % 2) * 8.0) * s
                    let py = bounds.height * 0.16 + CGFloat(sin(localP * .pi) * 24.0 + Double(i) * 3.0) * s
                    let rad = CGFloat(3.2 * (1.0 - localP * 0.6)) * s
                    let alpha = CGFloat(sin(localP * .pi)) * 0.78
                    ctx.saveGState()
                    ctx.setFillColor(CGColor(red: 0.98, green: 0.95, blue: 0.88, alpha: alpha))
                    ctx.fillEllipse(in: CGRect(x: px - rad, y: py - rad, width: rad * 2, height: rad * 2))
                    ctx.restoreGState()
                }
            }
            return
        }
        if action == .trick && trick == .speak {
            let p = min(1.0, t / Trick.speak.duration)
            let show = (p > 0.12 && p < 0.42) || (p > 0.52 && p < 0.86)
            if show {
                let bx = left ? bounds.width * 0.14 : bounds.width * 0.56
                let by = bounds.height * 0.74
                let pill = CGRect(x: bx, y: by, width: 46 * s, height: 20 * s)
                let path = CGPath(roundedRect: pill, cornerWidth: 10 * s, cornerHeight: 10 * s, transform: nil)
                ctx.saveGState()
                ctx.addPath(path)
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.94))
                ctx.fillPath()
                ctx.addPath(path)
                ctx.setStrokeColor(CGColor(red: 0.35, green: 0.25, blue: 0.18, alpha: 0.35))
                ctx.setLineWidth(1.0)
                ctx.strokePath()
                let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = nsCtx
                let word = NSAttributedString(
                    string: p < 0.48 ? "woof!" : "arf!",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 10.5 * s, weight: .bold),
                        .foregroundColor: NSColor(calibratedRed: 0.28, green: 0.18, blue: 0.12, alpha: 1)
                    ]
                )
                let sz = word.size()
                word.draw(at: NSPoint(x: pill.midX - sz.width / 2, y: pill.midY - sz.height / 2))
                NSGraphicsContext.restoreGraphicsState()
                ctx.restoreGState()
            }
            return
        }
        if action == .happy {
            for (i, xFrac) in [0.34, 0.66, 0.50].enumerated() {
                let q = (t - Double(i) * 0.26) / 1.25
                if q > 0 && q < 1 {
                    let cx = bounds.width * CGFloat(xFrac) + CGFloat(sin(q * 6) * 3.0) * s
                    let cy = bounds.height * 0.72 + CGFloat(q * 26.0) * s
                    let r = CGFloat(4.2 + 2.0 * min(1, q * 4)) * s
                    let alpha = CGFloat(min(1, (1 - q) * 2.5))
                    drawHeart(in: ctx, cx: cx, cy: cy, r: r, alpha: alpha)
                }
            }
        } else if action == .sleep {
            for i in 0..<2 {
                let q = (t / 3.8 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                if t > 1.9 || i == 0 {
                    let baseX = left ? bounds.width * 0.25 - CGFloat(q * 14) * s : bounds.width * 0.75 + CGFloat(q * 14) * s
                    let baseY = bounds.height * 0.58 + CGFloat(q * 34) * s
                    let r = CGFloat(3.0 + q * 2.5) * s
                    let alpha = CGFloat(min(1, min(q * 4, (1 - q) * 3))) * 0.85
                    drawZ(in: ctx, cx: baseX, cy: baseY, r: r, alpha: alpha)
                }
            }
        }
    }

    private func drawHeart(in ctx: CGContext, cx: CGFloat, cy: CGFloat, r: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        let p = CGMutablePath()
        p.move(to: CGPoint(x: cx, y: cy - r))
        p.addCurve(to: CGPoint(x: cx - r * 1.4, y: cy + r * 0.2),
                   control1: CGPoint(x: cx - r * 1.4, y: cy - r * 0.3),
                   control2: CGPoint(x: cx - r * 1.4, y: cy + r * 0.2))
        p.addCurve(to: CGPoint(x: cx, y: cy + r * 0.45),
                   control1: CGPoint(x: cx - r * 1.0, y: cy + r * 1.25),
                   control2: CGPoint(x: cx, y: cy + r * 0.9))
        p.addCurve(to: CGPoint(x: cx + r * 1.4, y: cy + r * 0.2),
                   control1: CGPoint(x: cx, y: cy + r * 0.9),
                   control2: CGPoint(x: cx + r * 1.0, y: cy + r * 1.25))
        p.addCurve(to: CGPoint(x: cx, y: cy - r),
                   control1: CGPoint(x: cx + r * 1.4, y: cy - r * 0.3),
                   control2: CGPoint(x: cx, y: cy - r))
        p.closeSubpath()
        ctx.addPath(p)
        ctx.setFillColor(CGColor(red: 1.0, green: 0.43, blue: 0.53, alpha: alpha))
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawZ(in ctx: CGContext, cx: CGFloat, cy: CGFloat, r: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: cx - r, y: cy + r))
        p.addLine(to: CGPoint(x: cx + r, y: cy + r))
        p.addLine(to: CGPoint(x: cx - r, y: cy - r))
        p.addLine(to: CGPoint(x: cx + r, y: cy - r))
        ctx.addPath(p)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha * 0.7))
        ctx.setLineWidth(3.2)
        ctx.strokePath()
        ctx.addPath(p)
        ctx.setStrokeColor(CGColor(red: 0.48, green: 0.56, blue: 0.86, alpha: alpha))
        ctx.setLineWidth(1.6)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Pixel-accurate hit test against the active PNG's alpha mask.
    func hitTest(pointInWindow p: NSPoint, bounds: CGRect, action: Action, t: Double, left: Bool) -> Bool {
        let (frameOpt, fromSeq) = selectFrame(action: action, t: t)
        guard let frame = frameOpt else { return false }
        let m = motionTransform(action: action, t: t, fromSequence: fromSeq)
        let pad = Double(bounds.width) * 0.06
        let drawSize = Double(bounds.width) - pad * 2
        guard drawSize > 1 else { return false }

        var nx = (Double(p.x) - (Double(bounds.midX) + m.dx - drawSize / 2)) / drawSize
        let ny = (Double(p.y) - (pad * 0.5 + m.dy)) / drawSize
        if left { nx = 1.0 - nx }
        return frame.contains(nx: nx, ny: ny)
    }
}
