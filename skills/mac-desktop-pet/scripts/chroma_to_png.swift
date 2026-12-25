import Foundation
import AppKit
import CoreGraphics

// Usage: swift chroma_to_png.swift <input_jpg> <output_png> [preview_png]
guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: swift chroma_to_png.swift <input> <output_png> [preview_png]\n", stderr)
    exit(1)
}

let inputPath = CommandLine.arguments[1]
let outputPath = CommandLine.arguments[2]
let previewPath = CommandLine.arguments.count >= 4 ? CommandLine.arguments[3] : nil

guard let nsImg = NSImage(contentsOfFile: inputPath),
      let cgImage = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to load \(inputPath)\n", stderr)
    exit(1)
}

let w = cgImage.width
let h = cgImage.height
var pixels = [UInt8](repeating: 0, count: w * h * 4)
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: &pixels,
    width: w,
    height: h,
    bitsPerComponent: 8,
    bytesPerRow: w * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { exit(1) }
ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

// Sample corner background green color
func sampleCorner(_ x: Int, _ y: Int) -> (Double, Double, Double) {
    let p = (y * w + x) * 4
    return (Double(pixels[p])/255.0, Double(pixels[p+1])/255.0, Double(pixels[p+2])/255.0)
}
let c1 = sampleCorner(4, 4), c2 = sampleCorner(w-5, 4), c3 = sampleCorner(4, h-5), c4 = sampleCorner(w-5, h-5)
let bgR = (c1.0 + c2.0 + c3.0 + c4.0) / 4.0
let bgG = (c1.1 + c2.1 + c3.1 + c4.1) / 4.0
let bgB = (c1.2 + c2.2 + c3.2 + c4.2) / 4.0

// Compute greenness (excess green over max(R, B))
// Pure puppy fur is warm brown/cream/black/pink, so G <= max(R, B) + 0.04 everywhere on the puppy!
var alphaBuf = [Double](repeating: 1.0, count: w * h)
var isDefiniteBg = [Bool](repeating: false, count: w * h)

for i in 0..<(w * h) {
    let p = i * 4
    let r = Double(pixels[p]) / 255.0
    let g = Double(pixels[p+1]) / 255.0
    let b = Double(pixels[p+2]) / 255.0

    let maxRB = max(r, b)
    let excessG = g - maxRB

    if excessG > 0.20 && g > 0.35 {
        isDefiniteBg[i] = true
    }
}

// Flood-fill definite background from image borders so any stray interior pixels aren't accidentally eaten
var visited = [Bool](repeating: false, count: w * h)
var bgMask = [Bool](repeating: false, count: w * h)
var queue = [Int]()
queue.reserveCapacity(w * h / 2)

for x in 0..<w {
    for y in [0, h - 1] {
        let idx = y * w + x
        if !visited[idx] && isDefiniteBg[idx] {
            visited[idx] = true; bgMask[idx] = true; queue.append(idx)
        }
    }
}
for y in 0..<h {
    for x in [0, w - 1] {
        let idx = y * w + x
        if !visited[idx] && isDefiniteBg[idx] {
            visited[idx] = true; bgMask[idx] = true; queue.append(idx)
        }
    }
}
var head = 0
while head < queue.count {
    let cur = queue[head]; head += 1
    let cx = cur % w, cy = cur / w
    for (nx, ny) in [(cx-1, cy), (cx+1, cy), (cx, cy-1), (cx, cy+1)] {
        if nx >= 0 && nx < w && ny >= 0 && ny < h {
            let nidx = ny * w + nx
            if !visited[nidx] && isDefiniteBg[nidx] {
                visited[nidx] = true; bgMask[nidx] = true; queue.append(nidx)
            }
        }
    }
}

// Compute distance from bgMask up to 4px for soft matte & spill suppression
var dist = [Int](repeating: 99, count: w * h)
var dQueue = [Int]()
dQueue.reserveCapacity(w * h / 2)
for i in 0..<(w * h) {
    if bgMask[i] { dist[i] = 0; dQueue.append(i) }
}
var dHead = 0
while dHead < dQueue.count {
    let cur = dQueue[dHead]; dHead += 1
    let d = dist[cur]
    if d >= 5 { continue }
    let cx = cur % w, cy = cur / w
    for (nx, ny) in [(cx-1, cy), (cx+1, cy), (cx, cy-1), (cx, cy+1)] {
        if nx >= 0 && nx < w && ny >= 0 && ny < h {
            let nidx = ny * w + nx
            if dist[nidx] > d + 1 { dist[nidx] = d + 1; dQueue.append(nidx) }
        }
    }
}

// Estimate alpha + despill cleanly
var outPixels = [UInt8](repeating: 0, count: w * h * 4)
for i in 0..<(w * h) {
    let p = i * 4
    let r = Double(pixels[p]) / 255.0
    let g = Double(pixels[p+1]) / 255.0
    let b = Double(pixels[p+2]) / 255.0

    let maxRB = max(r, b)
    let excessG = g - maxRB

    if bgMask[i] {
        // Pure background or soft outer fringe right next to subject?
        // Keep a tiny soft transition only if excessG < 0.72 and adjacent to non-bg
        var alpha = 0.0
        if excessG < 0.70 {
            let cx = i % w, cy = i / w
            var nearFg = false
            for dy in -1...1 {
                for dx in -1...1 {
                    let nx = cx + dx, ny = cy + dy
                    if nx >= 0 && nx < w && ny >= 0 && ny < h && !bgMask[ny * w + nx] {
                        nearFg = true
                    }
                }
            }
            if nearFg {
                alpha = max(0.0, min(1.0, (0.70 - excessG) / 0.50)) * 0.5
            }
        }
        if alpha <= 0.01 {
            outPixels[p] = 0; outPixels[p+1] = 0; outPixels[p+2] = 0; outPixels[p+3] = 0
        } else {
            // Despill using maxRB
            let cleanG = min(g, maxRB)
            outPixels[p]   = UInt8(max(0, min(255, Int(round(r * alpha * 255.0)))))
            outPixels[p+1] = UInt8(max(0, min(255, Int(round(cleanG * alpha * 255.0)))))
            outPixels[p+2] = UInt8(max(0, min(255, Int(round(b * alpha * 255.0)))))
            outPixels[p+3] = UInt8(max(0, min(255, Int(round(alpha * 255.0)))))
        }
        continue
    }

    // Foreground pixel: check if near edge (dist <= 4) for soft alpha + despill
    var alpha = 1.0
    var outR = r, outG = g, outB = b

    if dist[i] <= 4 && excessG > 0.01 {
        // Smooth alpha ramp for anti-aliased edge
        if dist[i] <= 2 && excessG > 0.03 {
            alpha = max(0.0, min(1.0, 1.0 - (excessG - 0.02) / 0.22))
        }
        // Despill: clamp green to neutral warm fur tone (never greener than avg(R,B) + tiny warm allowance)
        let neutralG = 0.65 * r + 0.35 * b
        let spill = max(0.0, g - max(neutralG, maxRB * 0.96))
        outG = max(0.0, g - spill * 1.05)
        // Slight warm compensation if green spill pushed pixel darker after unpremultiplying
        if alpha > 0.15 && alpha < 0.98 {
            outR = min(1.0, (r - (1.0 - alpha) * bgR) / alpha)
            outB = min(1.0, (b - (1.0 - alpha) * bgB) / alpha)
            outG = min(1.0, min(outG / max(0.35, alpha), 0.72 * outR + 0.28 * outB + 0.02))
            outR = max(0.0, outR); outG = max(0.0, outG); outB = max(0.0, outB)
        }
    } else if excessG > 0.03 {
        // Gentle global despill for any subtle green bounce light on fur
        let neutralG = 0.65 * r + 0.35 * b
        outG = min(g, max(neutralG, maxRB))
    }

    outPixels[p]   = UInt8(max(0, min(255, Int(round(outR * alpha * 255.0)))))
    outPixels[p+1] = UInt8(max(0, min(255, Int(round(outG * alpha * 255.0)))))
    outPixels[p+2] = UInt8(max(0, min(255, Int(round(outB * alpha * 255.0)))))
    outPixels[p+3] = UInt8(max(0, min(255, Int(round(alpha * 255.0)))))
}

// Create parent dir if needed
let outURL = URL(fileURLWithPath: outputPath)
try? FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

guard let outCtx = CGContext(
    data: &outPixels,
    width: w,
    height: h,
    bitsPerComponent: 8,
    bytesPerRow: w * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
), let outCG = outCtx.makeImage() else { exit(1) }

let rep = NSBitmapImageRep(cgImage: outCG)
if let data = rep.representation(using: .png, properties: [:]) {
    try? data.write(to: outURL)
    print("Saved transparent PNG: \(outputPath) (\(w)x\(h))")
}

// Optional side-by-side light & dark verification preview
if let previewPath = previewPath {
    let pw = 960, ph = 480
    let pCtx = CGContext(
        data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw * 4,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    pCtx.interpolationQuality = .high
    // Left = light
    pCtx.setFillColor(CGColor(red: 0.97, green: 0.96, blue: 0.94, alpha: 1.0))
    pCtx.fill(CGRect(x: 0, y: 0, width: pw/2, height: ph))
    pCtx.draw(outCG, in: CGRect(x: 0, y: 0, width: pw/2, height: ph))
    // Right = dark
    pCtx.setFillColor(CGColor(red: 0.13, green: 0.14, blue: 0.16, alpha: 1.0))
    pCtx.fill(CGRect(x: pw/2, y: 0, width: pw/2, height: ph))
    pCtx.draw(outCG, in: CGRect(x: pw/2, y: 0, width: pw/2, height: ph))

    let pRep = NSBitmapImageRep(cgImage: pCtx.makeImage()!)
    if let pData = pRep.representation(using: .png, properties: [:]) {
        try? pData.write(to: URL(fileURLWithPath: previewPath))
        print("Saved preview: \(previewPath)")
    }
}
