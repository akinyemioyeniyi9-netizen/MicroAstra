import Foundation

// Pure guard logic is tested on the macOS host; it does not assert hardware support.
enum LabPolicy {
    static func mayStart(acknowledged: Bool, foreground: Bool, permitted: Bool, physicalRearLens: Bool) -> Bool {
        acknowledged && foreground && permitted && physicalRearLens
    }
    static func bounded(_ value: Double, _ low: Double, _ high: Double) -> Bool {
        value.isFinite && low.isFinite && high.isFinite && low <= high && value >= low && value <= high
    }
    static let maxBytes = 32 * 1024 * 1024
    static let maxRecords = 20
}

// Camera layout contract: while the camera is starting or running, the live preview and the shutter share one
// screen that never scrolls. Fixed parts (safety line, header, optional manual panel, status, capture bar) are placed
// first and the preview takes what remains, down to a minimum. Mirrors ios/Sources/CaptureLayout.swift.
enum LabLayout {
    static let minimumPreview = 160.0
    static let shutter = 72.0
    static let bar = 88.0
    static let spacing = 10.0
    static func cameraMode(active: Bool, starting: Bool) -> Bool { active || starting }
    /// `fixed` is the sum of every non-preview row above the capture bar; `rows` counts those rows for spacing.
    static func previewHeight(available: Double, fixed: Double, rows: Int) -> Double {
        guard available.isFinite, fixed.isFinite, available > 0, fixed >= 0, rows >= 0 else { return minimumPreview }
        return max(minimumPreview, available - fixed - bar - Double(rows + 1) * spacing)
    }
    static func fitsWithoutScrolling(available: Double, fixed: Double, rows: Int) -> Bool {
        guard available.isFinite, fixed.isFinite, available > 0, fixed >= 0, rows >= 0 else { return false }
        return fixed + previewHeight(available: available, fixed: fixed, rows: rows) + bar + Double(rows + 1) * spacing <= available + 0.5
    }
}

// Shared cancellation token: invalidate queued work as soon as main revokes consent.
final class LabRunGate {
    private let lock = NSLock()
    private var token: Int?
    func activate(_ value: Int) { lock.lock(); defer { lock.unlock() }; token = value }
    func revoke() { lock.lock(); defer { lock.unlock() }; token = nil }
    func allows(_ value: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return token == value }
}

// Bundle 18.1: bounded decoded-JPEG diagnostics. Not a sensor or optical metric.
struct LabGray {
    static let maxSide = 512
    let width: Int
    let height: Int
    let pixels: [UInt8]
    init?(width: Int, height: Int, pixels: [UInt8]) {
        guard (8...Self.maxSide).contains(width), (8...Self.maxSide).contains(height),
              pixels.count == width * height else { return nil }
        self.width = width; self.height = height; self.pixels = pixels
    }
    var mean: Double { Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count) / 255 }
    var endpointFraction: Double { Double(pixels.filter { $0 == 0 || $0 == 255 }.count) / Double(pixels.count) }
    // B18.1A: image-domain diagnostics only, not a calibrated confidence or sensor metric.
    var standardDeviation: Double {
        let m = mean
        return sqrt(pixels.reduce(0.0) { $0 + pow(Double($1)/255-m, 2) } / Double(pixels.count))
    }
    var meanEdgeDifference: Double {
        var sum = 0
        for y in 0..<height { for x in 0..<width {
            let v = Int(pixels[y*width+x])
            if x+1 < width { sum += abs(v-Int(pixels[y*width+x+1])) }
            if y+1 < height { sum += abs(v-Int(pixels[(y+1)*width+x])) }
        }}
        return Double(sum)/255/Double(height*(width-1)+width*(height-1))
    }
    func compare(_ moving: LabGray) -> LabGrayComparison? {
        diagnose(moving, level: 128).comparison
    }
    func diagnose(_ moving: LabGray, level: Int) -> LabRegistration {
        let started = ProcessInfo.processInfo.systemUptime
        let r: Int, stride: Int
        switch level {
        case 128: r = 3; stride = 1
        case 256: r = 6; stride = 2
        case 512: r = 12; stride = 4
        default: return LabRegistration(level: level, reason: "Unsupported diagnostic scale.")
        }
        var report = LabRegistration(level: level, radius: r, stride: stride, reason: "Incompatible preview dimensions.")
        guard width == moving.width, height == moving.height,
              width <= level, height <= level else { return report }
        guard width > 2*r, height > 2*r else { report.reason = "Insufficient common interior."; return report }
        let xs = Array(Swift.stride(from: r, to: width-r, by: stride))
        let ys = Array(Swift.stride(from: r, to: height-r, by: stride))
        let n = xs.count*ys.count
        let candidateCount = (2*r+1)*(2*r+1)
        guard n > 0, n*(candidateCount+9) <= 10_000_000 else { report.reason = "Search work cap exceeded."; return report }
        report.samples = n; report.evaluations = n*(candidateCount+1)
        report.referenceSD = standardDeviation; report.movingSD = moving.standardDeviation
        report.referenceEdge = meanEdgeDifference; report.movingEdge = moving.meanEdgeDifference
        // Every candidate and the baseline use identical reference sample locations.
        func mse(_ dx: Int, _ dy: Int) -> Double {
            var sum: Int64 = 0
            for y in ys { for x in xs {
                let d = Int64(Int(pixels[y*width+x])-Int(moving.pixels[(y+dy)*width+x+dx]))
                sum += d*d
            }}
            return Double(sum)/Double(n)/65025
        }
        var costs: [LabShiftScore] = []
        for dy in -r...r { for dx in -r...r {
            costs.append(LabShiftScore(dx: dx, dy: dy, mse: mse(dx,dy)))
        }}
        costs.sort {
            if $0.mse != $1.mse { return $0.mse < $1.mse }
            if $0.dy != $1.dy { return $0.dy < $1.dy }
            return $0.dx < $1.dx
        }
        let best = costs[0], runner = costs[1]
        report.top = Array(costs.prefix(3))
        report.gap = runner.mse-best.mse
        report.baseline = sqrt(mse(0,0))
        let ambiguous = runner.mse-best.mse <= 0.00001
        let boundary = abs(best.dx) == r || abs(best.dy) == r
        report.reason = ambiguous && boundary ? "Ambiguous candidates and search-bound optimum." :
            ambiguous ? "Ambiguous candidates: MSE gap at or below 0.00001." :
            boundary ? "Search-bound optimum: displacement may exceed range." :
            "Interior integer candidate accepted by prototype guards; not ground truth."
        if !ambiguous && !boundary {
            report.comparison = LabGrayComparison(dx: best.dx, dy: best.dy,
                baseline: report.baseline!, aligned: sqrt(best.mse))
            // Cropped, same support display only; no fusion or persisted output.
            var left: [UInt8] = [], right: [UInt8] = []
            for y in r..<(height-r) { for x in r..<(width-r) {
                left.append(pixels[y*width+x]); right.append(moving.pixels[(y+best.dy)*width+x+best.dx])
            }}
            report.reference = LabGray(width: width-2*r, height: height-2*r, pixels: left)
            report.aligned = LabGray(width: width-2*r, height: height-2*r, pixels: right)
            // Exploratory half-pixel bilinear resampling on identical sampled support.
            // Never substitutes for integer result or overrides any rejection.
            var fractional = LabFractionalScore(dx: Double(best.dx), dy: Double(best.dy), mse: best.mse)
            for fy in [-0.5,0.0,0.5] { for fx in [-0.5,0.0,0.5] where fx != 0 || fy != 0 {
                let dx = Double(best.dx)+fx, dy = Double(best.dy)+fy
                let ix = Int(floor(dx)), iy = Int(floor(dy))
                let ax = dx-Double(ix), ay = dy-Double(iy)
                var sum = 0.0
                for y in ys { for x in xs {
                    let q = (y+iy)*width+x+ix
                    let v = (1-ay)*((1-ax)*Double(moving.pixels[q])+ax*Double(moving.pixels[q+1])) +
                            ay*((1-ax)*Double(moving.pixels[q+width])+ax*Double(moving.pixels[q+width+1]))
                    let d = (Double(pixels[y*width+x])-v)/255
                    sum += d*d
                }}
                let cost = sum/Double(n)
                if cost < fractional.mse { fractional = LabFractionalScore(dx: dx, dy: dy, mse: cost) }
            }}
            report.fractional = fractional
            report.evaluations += 8*n
        }
        report.elapsed = ProcessInfo.processInfo.systemUptime-started
        return report
    }
}
struct LabGrayComparison {
    let dx: Int
    let dy: Int
    let baseline: Double
    let aligned: Double
}
struct LabShiftScore {
    let dx: Int
    let dy: Int
    let mse: Double
}
struct LabFractionalScore {
    let dx: Double
    let dy: Double
    let mse: Double
}
struct LabRegistration {
    let level: Int
    var radius = 0
    var stride = 0
    var reason: String
    var samples = 0
    var evaluations = 0
    var elapsed = 0.0
    var referenceSD = 0.0
    var movingSD = 0.0
    var referenceEdge = 0.0
    var movingEdge = 0.0
    var top: [LabShiftScore] = []
    var gap: Double?
    var baseline: Double?
    var comparison: LabGrayComparison?
    var fractional: LabFractionalScore?
    var reference: LabGray?
    var aligned: LabGray?
}

// B18.1B: bounded translation-only pyramid. No calibrated displacement or optical claim.
struct LabAdaptiveStage {
    let level, radius, centerX, centerY, dx, dy: Int
    let score, gap: Double
    let boundary: Bool
}
struct LabAdaptiveResult {
    var reason = "Adaptive experiment unavailable."
    var stages: [LabAdaptiveStage] = []
    var evaluations = 0
    var elapsed = 0.0
    var shiftX: Int?
    var shiftY: Int?
    var baseline: Double?
    var aligned: Double?
    var validationTiles = 0
    var phase: LabPhaseCandidate?
    var fractional: LabFractionalScore?
    var reference: LabGray?
    var moving: LabGray?
}
struct LabPhaseCandidate {
    let dx, dy: Int
    let peak: Double
    let runnerUp: Double
}
private struct LabComplex {
    var re: Double = 0
    var im: Double = 0
}
enum LabPhase {
    // Fixed-size, zero-padded, Hann-windowed phase correlation. Exploratory cross-check only.
    private static let side = 128
    private static func fft(_ a: inout [LabComplex], inverse: Bool) {
        let n = a.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { a.swapAt(i,j) }
        }
        var len = 2
        while len <= n {
            let angle = (inverse ? 2.0 : -2.0)*Double.pi/Double(len)
            let wr = cos(angle), wi = sin(angle)
            for start in stride(from: 0, to: n, by: len) {
                var ar = 1.0, ai = 0.0
                for k in 0..<(len/2) {
                    let u = a[start+k], t = a[start+k+len/2]
                    let vr = t.re*ar-t.im*ai, vi = t.re*ai+t.im*ar
                    a[start+k] = LabComplex(re:u.re+vr,im:u.im+vi)
                    a[start+k+len/2] = LabComplex(re:u.re-vr,im:u.im-vi)
                    let next = ar*wr-ai*wi
                    ai = ar*wi+ai*wr; ar = next
                }
            }
            len *= 2
        }
        if inverse { for i in a.indices { a[i].re /= Double(n); a[i].im /= Double(n) } }
    }
    private static func transform(_ a: inout [LabComplex], inverse: Bool) {
        for y in 0..<side {
            var row = Array(a[(y*side)..<((y+1)*side)])
            fft(&row,inverse:inverse)
            for x in 0..<side { a[y*side+x] = row[x] }
        }
        for x in 0..<side {
            var column = (0..<side).map { a[$0*side+x] }
            fft(&column,inverse:inverse)
            for y in 0..<side { a[y*side+x] = column[y] }
        }
    }
    static func estimate(_ a: LabGray, _ b: LabGray) -> LabPhaseCandidate? {
        guard a.width == b.width, a.height == b.height, a.width <= 64, a.height <= 64,
              a.standardDeviation >= 0.01, b.standardDeviation >= 0.01 else { return nil }
        func spectrum(_ g: LabGray) -> [LabComplex] {
            var data = [LabComplex](repeating: LabComplex(),count:side*side)
            let mean = g.mean*255
            for y in 0..<g.height { for x in 0..<g.width {
                let wx = 0.5-0.5*cos(2*Double.pi*Double(x)/Double(g.width-1))
                let wy = 0.5-0.5*cos(2*Double.pi*Double(y)/Double(g.height-1))
                data[y*side+x].re = (Double(g.pixels[y*g.width+x])-mean)*wx*wy
            }}
            transform(&data,inverse:false)
            return data
        }
        let ref = spectrum(a), mov = spectrum(b)
        var cross = [LabComplex](repeating: LabComplex(),count:side*side)
        for i in cross.indices {
            let re = ref[i].re*mov[i].re+ref[i].im*mov[i].im
            let im = ref[i].re*mov[i].im-ref[i].im*mov[i].re
            let mag = hypot(re,im)
            if mag > 1e-9 { cross[i] = LabComplex(re:re/mag,im:im/mag) }
        }
        transform(&cross,inverse:true)
        // Global padded-domain peak; reject ambiguous wrap at Nyquist or nonpositive peak.
        let order = cross.indices.sorted { cross[$0].re == cross[$1].re ? $0 < $1 : cross[$0].re > cross[$1].re }
        let i = order[0], x = i%side, y = i/side
        guard x != side/2, y != side/2, cross[i].re > 0 else { return nil }
        return LabPhaseCandidate(dx:x > side/2 ? x-side : x,dy:y > side/2 ? y-side : y,
                                 peak:cross[i].re,runnerUp:cross[order[1]].re)
    }
}
extension LabGray {
    func half() -> LabGray? {
        let w = width/2, h = height/2
        guard w >= 8,h >= 8 else { return nil }
        var out = [UInt8](); out.reserveCapacity(w*h)
        for y in 0..<h { for x in 0..<w {
            let i = 2*y*width+2*x
            let top: Int = Int(pixels[i]) + Int(pixels[i + 1])
            let bottom: Int = Int(pixels[i + width]) + Int(pixels[i + width + 1])
            let average: Int = (top + bottom + 2) / 4
            out.append(UInt8(average))
        }}
        return LabGray(width:w,height:h,pixels:out)
    }
    func adaptive(_ b: LabGray, cancelled: () -> Bool = { false }) -> LabAdaptiveResult {
        let start = ProcessInfo.processInfo.systemUptime
        var result = LabAdaptiveResult()
        func finish(_ message: String) -> LabAdaptiveResult {
            result.reason = message
            result.elapsed = ProcessInfo.processInfo.systemUptime-start
            return result
        }
        guard width == b.width,height == b.height,width <= 256,height <= 256,
              width%4 == 0,height%4 == 0,width >= 112,height >= 112,
              let a1 = half(),let a2 = a1.half(),let b1 = b.half(),let b2 = b1.half()
        else { return finish("Adaptive experiment requires equal 112–256 px dimensions divisible by four.") }
        if cancelled() { return finish("Adaptive experiment cancelled.") }
        result.phase = LabPhase.estimate(a2,b2)
        if cancelled() { return finish("Adaptive experiment cancelled.") }
        let cap = 8_000_000
        // ZNCC cost 1-rho; brightness offset and positive gain invariant on identical sample locations.
        // Fit uses a fixed grid; tile validation uses a disjoint horizontally offset grid.
        func score(_ a: LabGray,_ m: LabGray,_ dx: Int,_ dy: Int,_ points: [Int]) -> (cost: Double, mse: Double)? {
            guard !cancelled(),!points.isEmpty,result.evaluations <= cap-points.count else { return nil }
            result.evaluations += points.count
            var sx = 0.0,sy = 0.0,sxx = 0.0,syy = 0.0,sxy = 0.0,err = 0.0
            let offset = dy*a.width+dx
            for p in points {
                let x = Double(a.pixels[p])/255,y = Double(m.pixels[p+offset])/255
                sx += x; sy += y; sxx += x*x; syy += y*y; sxy += x*y; err += (x-y)*(x-y)
            }
            let n = Double(points.count), vx = max(0,sxx-sx*sx/n),vy = max(0,syy-sy*sy/n)
            guard vx/n >= 0.0001,vy/n >= 0.0001 else { return nil }
            let corr = max(-1,min(1,(sxy-sx*sy/n)/sqrt(vx*vy)))
            return (1-corr,err/n)
        }
        func points(_ a: LabGray,_ margin: Int,_ step: Int,_ holdout: Bool,_ tile: Int? = nil) -> [Int] {
            var p: [Int] = []
            for y in stride(from: margin,to:a.height-margin,by:step) {
                for x in stride(from:margin,to:a.width-margin,by:step) {
                    // Each sample cell supplies separate fit and validation pixels.
                    let xx = x+(holdout ? 1 : 0)
                    guard xx < a.width-margin else { continue }
                    if let t = tile, (y >= a.height/2 ? 2 : 0)+(xx >= a.width/2 ? 1 : 0) != t { continue }
                    p.append(y*a.width+xx)
                }
            }
            return p
        }
        func search(_ a: LabGray,_ m: LabGray,_ level: Int,_ cx: Int,_ cy: Int,_ radius: Int,_ maxShift: Int,_ fit: [Int]) -> LabAdaptiveStage? {
            var costs: [LabShiftScore] = []
            for dy in (cy-radius)...(cy+radius) { for dx in (cx-radius)...(cx+radius) {
                guard abs(dx) <= maxShift,abs(dy) <= maxShift else { continue }
                if cancelled() || result.evaluations > cap-fit.count { return nil }
                if let s = score(a,m,dx,dy,fit) { costs.append(LabShiftScore(dx:dx,dy:dy,mse:s.cost)) }
            }}
            costs.sort {
                if $0.mse != $1.mse { return $0.mse < $1.mse }
                if $0.dy != $1.dy { return $0.dy < $1.dy }
                return $0.dx < $1.dx
            }
            guard costs.count >= 2 else { return nil }
            let best = costs[0]
            let boundary = abs(best.dx-cx) == radius || abs(best.dy-cy) == radius || abs(best.dx) == maxShift || abs(best.dy) == maxShift
            return LabAdaptiveStage(level:level,radius:radius,centerX:cx,centerY:cy,dx:best.dx,dy:best.dy,score:best.mse,gap:costs[1].mse-best.mse,boundary:boundary)
        }
        // A common support for every expansion at the coarse level; up to ±12 coarse / ±48 fine.
        let coarseFit = points(a2,12,2,false)
        guard coarseFit.count >= 16 else { return finish("Insufficient coarse fitting support.") }
        var coarse: LabAdaptiveStage?
        for radius in [3,6,12] {
            guard let stage = search(a2,b2,64,0,0,radius,12,coarseFit) else { return finish("Coarse search stopped: insufficient texture, cancellation or work cap.") }
            result.stages.append(stage)
            coarse = stage
            if !stage.boundary && stage.gap > 0.0001 && stage.score <= 0.4 { break }
        }
        guard var best = coarse,!best.boundary,best.gap > 0.0001,best.score <= 0.4 else { return finish("Coarse translation rejected: ambiguous, boundary or weak normalized correlation.") }
        for (a,m,level,maxShift,step) in [(a1,b1,128,24,2),(self,b,256,48,4)] {
            let fit = points(a,maxShift,step,false)
            guard fit.count >= 16,let next = search(a,m,level,best.dx*2,best.dy*2,3,maxShift,fit) else {
                return finish("Refinement stopped: insufficient texture, cancellation or work cap.")
            }
            result.stages.append(next)
            guard !next.boundary,next.gap > 0.0001,next.score <= 0.4 else { return finish("Refinement rejected: ambiguous, boundary or weak normalized correlation.") }
            best = next
        }
        let dx = best.dx,dy = best.dy
        // Independent held-out spatial sites, not independent physical ground truth.
        // Local tile agreement screens for non-translation, including possible rotation or scale changes.
        for t in 0..<4 {
            let held = points(self,50,4,true,t)
            guard held.count >= 12,let center = score(self,b,dx,dy,held),center.cost <= 0.4 else {
                return finish("Translation unverified: insufficient or weak held-out tile \(t+1).")
            }
            var local: [(Int,Int,Double)] = []
            for yy in (dy-2)...(dy+2) { for xx in (dx-2)...(dx+2) {
                guard let v = score(self,b,xx,yy,held) else { return finish("Held-out check stopped: texture, cancellation or work cap.") }
                local.append((xx,yy,v.cost))
            }}
            local.sort { $0.2 == $1.2 ? ($0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1) : $0.2 < $1.2 }
            guard local[1].2-local[0].2 > 0.0001,abs(local[0].0-dx)<=1,abs(local[0].1-dy)<=1 else {
                return finish("Translation unverified: held-out tile \(t+1) inconsistent or ambiguous; possible non-translation.")
            }
            result.validationTiles += 1
        }
        let held = points(self,50,4,true)
        guard let zero = score(self,b,0,0,held),let aligned = score(self,b,dx,dy,held),
              aligned.cost <= zero.cost+1e-12 else { return finish("Translation unverified on held-out global support.") }
        // Optional phase cross-check is exploratory, not a pass criterion. Do not convert it into ground truth.
        // Half-pixel raw RMSE probe only; interpolation can smooth away disagreement.
        var fractional = LabFractionalScore(dx:Double(dx),dy:Double(dy),mse:aligned.mse)
        for fy in [-0.5,0.0,0.5] { for fx in [-0.5,0.0,0.5] where fx != 0 || fy != 0 {
            if cancelled() || result.evaluations > cap-held.count { return finish("Fractional probe cancelled or work cap reached.") }
            result.evaluations += held.count
            let xx = Double(dx)+fx, yy = Double(dy)+fy
            let ix = Int(floor(xx)),iy = Int(floor(yy)),ax = xx-Double(ix),ay = yy-Double(iy)
            var error = 0.0
            for p in held {
                let q = p+iy*width+ix
                let top: Double = (1-ax)*Double(b.pixels[q]) + ax*Double(b.pixels[q+1])
                let bottom: Double = (1-ax)*Double(b.pixels[q+width]) + ax*Double(b.pixels[q+width+1])
                let v: Double = (1-ay)*top + ay*bottom
                let d = (Double(pixels[p])-v)/255; error += d*d
            }
            let cost = error/Double(held.count)
            if cost < fractional.mse { fractional = LabFractionalScore(dx:xx,dy:yy,mse:cost) }
        }}
        if cancelled() { return finish("Adaptive experiment cancelled.") }
        result.shiftX = dx; result.shiftY = dy
        result.baseline = sqrt(zero.mse); result.aligned = sqrt(aligned.mse)
        result.fractional = fractional
        var ref: [UInt8] = [],mov: [UInt8] = []
        for y in 50..<(height-50) { for x in 50..<(width-50) {
            let p = y*width+x
            ref.append(pixels[p]);mov.append(b.pixels[p+dy*width+dx])
        }}
        result.reference = LabGray(width:width-100,height:height-100,pixels:ref)
        result.moving = LabGray(width:width-100,height:height-100,pixels:mov)
        return finish("Translation candidate passed prototype held-out checks; not physical ground truth.")
    }
}

// Engineering pair screening only: no calibrated tolerance or independent ground truth.
struct LabPairSettings {
    let lens: String
    let width, height: Int
    let requestedFocus, requestedISO, requestedSeconds: Double?
    let focus, iso, seconds: Double
    let time: Date
    func matches(_ other: LabPairSettings) -> Bool {
        guard lens == other.lens, width == other.width, height == other.height,
              let rf = requestedFocus, let ri = requestedISO, let rs = requestedSeconds,
              LabPolicy.bounded(rf,0,1), ri.isFinite, ri > 0, rs.isFinite, rs > 0,
              other.requestedFocus == rf, other.requestedISO == ri, other.requestedSeconds == rs,
              LabPolicy.bounded(focus,0,1), LabPolicy.bounded(other.focus,0,1),
              iso.isFinite, iso > 0, other.iso.isFinite, other.iso > 0,
              seconds.isFinite, seconds > 0, other.seconds.isFinite, other.seconds > 0 else { return false }
        let elapsed = time.timeIntervalSince(other.time)
        return elapsed > 0 && elapsed <= 120 && abs(focus-other.focus) <= 0.02 &&
               abs(iso-other.iso) <= max(1, min(iso,other.iso)*0.02) &&
               abs(seconds-other.seconds) <= max(0.000001, min(seconds,other.seconds)*0.02) &&
               abs(focus-rf) <= 0.02 && abs(other.focus-rf) <= 0.02 &&
               abs(iso-ri) <= max(1,ri*0.02) && abs(other.iso-ri) <= max(1,ri*0.02) &&
               abs(seconds-rs) <= max(0.000001,rs*0.02) && abs(other.seconds-rs) <= max(0.000001,rs*0.02)
    }
}

#if os(iOS)
import SwiftUI
import UIKit
import AVFoundation
import ImageIO
import CryptoKit

// Dedicated token: revocation stops subsequent decode/algorithm stages and blocks publication.
private final class LabDiagnosticGate {
    private let lock = NSLock()
    private var token: UUID?
    func activate(_ id: UUID) { lock.lock(); defer { lock.unlock() }; token = id }
    func revoke() { lock.lock(); defer { lock.unlock() }; token = nil }
    func allows(_ id: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return token == id }
}
private struct LabNativePixels {
    let width: Int
    let height: Int
    let pixels: [UInt8]
}
private struct LabNativeReport {
    let values: [String: Any]
    let reference: LabNativePixels
    var models: [[String: Any]] { values["models"] as? [[String: Any]] ?? [] }
    var selected: Int { values["selected"] as? Int ?? -1 }
    var reason: String { values["reason"] as? String ?? "Native report unavailable." }
    var alignedImages: (UIImage, UIImage)? {
        guard selected >= 0, selected < models.count,
              let mask = values["validMask"] as? Data,
              let aligned = values["aligned"] as? Data,
              mask.count == reference.pixels.count, aligned.count == reference.pixels.count else { return nil }
        let ref = zip(reference.pixels, mask).map { $0.1 == 0 ? UInt8(0) : $0.0 }
        guard let a = Self.image(Data(ref), width: reference.width, height: reference.height),
              let b = Self.image(aligned, width: reference.width, height: reference.height) else { return nil }
        return (a,b)
    }
    static func image(_ bytes: Data, width: Int, height: Int) -> UIImage? {
        guard (64...1024).contains(width),(64...1024).contains(height),bytes.count == width*height,
              let provider = CGDataProvider(data: bytes as CFData),
              let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                               bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}
private struct CaptureEvidence: Codable {
    let schemaVersion: Int
    let captureID: UUID
    let capturedAt: Date
    let lensType: String
    let reportedLensPosition: Double
    let reportedISO: Double
    let reportedExposureSeconds: Double
    let focusMode: String
    let exposureMode: String
    let requestedFocus: Double?
    let requestedISO: Double?
    let requestedExposureSeconds: Double?
    let exifISO: Double?
    let exifExposureSeconds: Double?
    let pixelWidth: Int
    let pixelHeight: Int
    let bytes: Int
    let sha256: String
    let claim: String
}
private struct DeviceSnapshot {
    let lens: String
    let focus, iso, seconds: Double
    let focusMode, exposureMode: String
    let requestedFocus, requestedISO, requestedSeconds: Double?
}
private struct PendingPhoto {
    let id: Int64
    let generation: Int
    let operation: UUID
    let snapshot: DeviceSnapshot
    var data: Data? = nil
    var failed = false
}
private enum LabError: Error { case unsupported, invalid, capacity, missing }
private struct LabStore {
    let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ControlledCameraLab", isDirectory: true)
    func records() throws -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]).filter {
            let v = try $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return v.isDirectory == true && v.isSymbolicLink != true && UUID(uuidString: $0.lastPathComponent) != nil
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func save(_ data: Data, snapshot s: DeviceSnapshot) throws -> (CaptureEvidence, UIImage?) {
        guard data.count >= 4, data.count <= LabPolicy.maxBytes, data.prefix(2) == Data([255,216]),
              data.suffix(2) == Data([255,217]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
              width > 0, height > 0, s.focus.isFinite, s.iso.isFinite, s.seconds.isFinite else { throw LabError.invalid }
        guard try records().count < LabPolicy.maxRecords else { throw LabError.capacity }
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let exifISO = (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
        let exifSeconds = (exif?[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue
        let id = UUID()
        let evidence = CaptureEvidence(schemaVersion: 1, captureID: id, capturedAt: Date(),
            lensType: s.lens, reportedLensPosition: s.focus, reportedISO: s.iso,
            reportedExposureSeconds: s.seconds, focusMode: s.focusMode, exposureMode: s.exposureMode,
            requestedFocus: s.requestedFocus, requestedISO: s.requestedISO, requestedExposureSeconds: s.requestedSeconds,
            exifISO: exifISO, exifExposureSeconds: exifSeconds, pixelWidth: width, pixelHeight: height,
            bytes: data.count, sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            claim: "Standard camera JPEG; device/EXIF metadata reported, not independently calibrated.")
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var excluded = root
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        let staging = root.appendingPathComponent(".pending-" + id.uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        try data.write(to: staging.appendingPathComponent("original.jpg"), options: [.atomic, .completeFileProtection])
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(evidence).write(to: staging.appendingPathComponent("evidence.json"), options: [.atomic, .completeFileProtection])
        try fm.moveItem(at: staging, to: root.appendingPathComponent(id.uuidString, isDirectory: true))
        let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 800] as CFDictionary)
        return (evidence, cg.map { UIImage(cgImage: $0) })
    }
    private func candidates() throws -> [(CaptureEvidence, URL)] {
        let dirs = try records()
        guard dirs.count <= LabPolicy.maxRecords else { throw LabError.capacity }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let candidates = try dirs.map { dir -> (CaptureEvidence, URL) in
            let metadata = dir.appendingPathComponent("evidence.json")
            let v = try metadata.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard v.isRegularFile == true, v.isSymbolicLink != true,
                  let size = v.fileSize, size > 0, size <= 65536 else { throw LabError.invalid }
            let e = try decoder.decode(CaptureEvidence.self, from: Data(contentsOf: metadata))
            guard e.schemaVersion == 1, e.captureID.uuidString == dir.lastPathComponent else { throw LabError.invalid }
            return (e, dir)
        }
        return candidates.sorted {
            if $0.0.capturedAt == $1.0.capturedAt { return $0.0.captureID.uuidString < $1.0.captureID.uuidString }
            return $0.0.capturedAt < $1.0.capturedAt
        }
    }
    private func verifiedJPEG(_ e: CaptureEvidence, _ dir: URL) throws -> Data {
        let url = dir.appendingPathComponent("original.jpg")
        let v = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize,
              size == e.bytes, size > 0, size <= LabPolicy.maxBytes else { throw LabError.invalid }
        let bytes = try Data(contentsOf: url)
        guard bytes.count == size, bytes.prefix(2) == Data([255,216]), bytes.suffix(2) == Data([255,217]),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == e.sha256 else { throw LabError.invalid }
        return bytes
    }
    func latest() throws -> (CaptureEvidence, UIImage?)? {
        guard let (e, dir) = try candidates().last else { return nil }
        let bytes = try verifiedJPEG(e, dir)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { throw LabError.invalid }
        let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 800] as CFDictionary)
        return (e, cg.map { UIImage(cgImage: $0) })
    }
    private func grayBytes(_ e: CaptureEvidence, _ dir: URL, level: Int) throws -> LabNativePixels {
        guard [128,256,512,1024].contains(level) else { throw LabError.invalid }
        let bytes = try verifiedJPEG(e, dir)
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let w = (props[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
              w == e.pixelWidth, h == e.pixelHeight, (8...12000).contains(w), (8...12000).contains(h),
              w*h <= 64_000_000,
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: level
              ] as CFDictionary),
              (8...level).contains(cg.width), (8...level).contains(cg.height)
        else { throw LabError.invalid }
        var pixels = [UInt8](repeating: 0, count: cg.width*cg.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height,
                                      bitsPerComponent: 8, bytesPerRow: cg.width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(cg.width), height: CGFloat(cg.height)))
            return true
        }
        guard drawn else { throw LabError.invalid }
        return LabNativePixels(width: cg.width, height: cg.height, pixels: pixels)
    }
    private func gray(_ e: CaptureEvidence, _ dir: URL, level: Int = 128) throws -> LabGray {
        let raw = try grayBytes(e, dir, level: level)
        guard let result = LabGray(width: raw.width, height: raw.height, pixels: raw.pixels) else { throw LabError.invalid }
        return result
    }
    func experiment(pairOffset: Int, cancelled: () -> Bool) throws -> LabExperiment {
        func checkpoint() throws { if cancelled() { throw LabError.invalid } }
        try checkpoint()
        let all = try candidates()
        guard !all.isEmpty, pairOffset >= 0, pairOffset <= max(0,all.count-2) else { throw LabError.missing }
        let movingIndex = all.count-1-pairOffset
        let (e, dir) = all[movingIndex]
        let g = try gray(e, dir)
        var reports: [LabRegistration] = []
        var adaptive: LabAdaptiveResult?
        var native: LabNativeReport?
        var otherHash: String? = nil
        var reason = "Two distinct, matched records are required for a paired diagnostic."
        if movingIndex >= 1 {
            let (p, pd) = all[movingIndex-1]
            // Reported settings are screening checks, not calibration. Both must be manually set.
            func settings(_ item: CaptureEvidence) -> LabPairSettings {
                LabPairSettings(lens: item.lensType, width: item.pixelWidth, height: item.pixelHeight,
                                requestedFocus: item.requestedFocus, requestedISO: item.requestedISO,
                                requestedSeconds: item.requestedExposureSeconds, focus: item.reportedLensPosition,
                                iso: item.reportedISO, seconds: item.reportedExposureSeconds, time: item.capturedAt)
            }
            let sameSettings = settings(e).matches(settings(p)) &&
                p.focusMode == e.focusMode && p.exposureMode == e.exposureMode
            if p.sha256 != e.sha256 && sameSettings {
                try checkpoint()
                let previous = try gray(p, pd)
                otherHash = p.sha256
                reports.append(previous.diagnose(g, level: 128))
                for level in [256,512] {
                    // A separate experiment at each resolution; no automatic winner selection.
                    try checkpoint()
                    let ref = try gray(p, pd, level: level)
                    try checkpoint()
                    let mov = try gray(e, dir, level: level)
                    reports.append(ref.diagnose(mov, level: level))
                    if level == 256 {
                        adaptive = ref.adaptive(mov, cancelled: cancelled)
                    }
                }
                try checkpoint()
                let nr = try grayBytes(p, pd, level: 1024)
                try checkpoint()
                let nm = try grayBytes(e, dir, level: 1024)
                try checkpoint()
                if nr.width == nm.width && nr.height == nm.height {
                    // Native call is bounded and synchronous; an invalidated run cannot publish.
                    let values = MARegistrationBridge.analyze(reference: Data(nr.pixels), moving: Data(nm.pixels),
                                                              width: nr.width, height: nr.height)
                    try checkpoint()
                    native = LabNativeReport(values: values, reference: nr)
                }
                reason = "Matched pair screened. Independent physical ground truth is not available."
            } else if p.sha256 == e.sha256 { reason = "Pair rejected: identical original hashes." }
            else if p.lensType != e.lensType { reason = "Pair rejected: different physical lenses." }
            else if p.pixelWidth != e.pixelWidth || p.pixelHeight != e.pixelHeight { reason = "Pair rejected: different original dimensions." }
            else if p.requestedFocus == nil || e.requestedFocus == nil || p.requestedISO == nil || e.requestedISO == nil || p.requestedExposureSeconds == nil || e.requestedExposureSeconds == nil { reason = "Pair rejected: missing manual settings." }
            else if e.capturedAt.timeIntervalSince(p.capturedAt) <= 0 || e.capturedAt.timeIntervalSince(p.capturedAt) > 120 { reason = "Pair rejected: capture interval outside (0, 120] seconds." }
            else { reason = "Pair rejected: requested/reported settings, modes or provisional tolerance mismatch." }
        }
        try checkpoint()
        return LabExperiment(gray: g, hash: e.sha256, otherHash: otherHash, reports: reports, adaptive: adaptive, native: native, reason: reason)
    }
    func clear() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }
}

private struct LabExperiment {
    let gray: LabGray
    let hash: String
    let otherHash: String?
    let reports: [LabRegistration]
    let adaptive: LabAdaptiveResult?
    let native: LabNativeReport?
    let reason: String
    var image: UIImage? { Self.display(gray) }
    static func display(_ gray: LabGray) -> UIImage? {
        guard let provider = CGDataProvider(data: Data(gray.pixels) as CFData),
              let cg = CGImage(width: gray.width, height: gray.height, bitsPerComponent: 8, bitsPerPixel: 8,
                               bytesPerRow: gray.width, space: CGColorSpaceCreateDeviceGray(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}

private final class CameraLab: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "MicroAstra.controlledCamera")
    private let output = AVCapturePhotoOutput()
    private let store = LabStore()
    private let runGate = LabRunGate()
    // Session state below is confined to queue; published state and generation to main.
    private var device: AVCaptureDevice?
    private var pending: PendingPhoto?
    private var requestedFocus: Double?
    private var requestedISO: Double?
    private var requestedSeconds: Double?
    private var generation = 0
    private var operation: UUID?
    private var observers: [NSObjectProtocol] = []
    @Published private(set) var lenses: [AVCaptureDevice] = []
    @Published private(set) var active = false
    @Published private(set) var starting = false
    @Published private(set) var busy = false
    @Published private(set) var status = "Camera stopped. Explicit consent required."
    @Published private(set) var focusSupported = false
    @Published private(set) var exposureSupported = false
    @Published private(set) var range = ""
    @Published private(set) var count = 0
    @Published private(set) var evidence: CaptureEvidence?
    @Published private(set) var thumbnail: UIImage?
    @Published private(set) var experiment: LabExperiment?
    @Published private(set) var experimentBusy = false
    @Published private(set) var experimentStatus = ""
    private var experimentToken: UUID?
    private let diagnosticGate = LabDiagnosticGate()
    func invalidateExperiment() {
        // Discard publication immediately; keep the worker busy until it actually returns.
        diagnosticGate.revoke(); experimentToken = nil; experiment = nil; experimentStatus = ""
    }
    func runExperiment(pairOffset: Int) {
        guard !active, !starting, !busy, !experimentBusy, count > 0,
              UIApplication.shared.applicationState == .active,
              ProcessInfo.processInfo.thermalState != .serious, ProcessInfo.processInfo.thermalState != .critical else { return }
        invalidateExperiment()
        let token = UUID()
        experimentToken = token; experimentBusy = true; diagnosticGate.activate(token)
        let localStore = store, gate = diagnosticGate
        queue.async { [weak self] in
            let result = autoreleasepool { Result {
                try localStore.experiment(pairOffset: pairOffset) {
                    let thermal = ProcessInfo.processInfo.thermalState
                    return !gate.allows(token) || thermal == .serious || thermal == .critical
                }
            } }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.experimentBusy = false
                guard self.experimentToken == token else { return }
                self.diagnosticGate.revoke(); self.experimentToken = nil
                guard !self.active, !self.starting, UIApplication.shared.applicationState == .active,
                      ProcessInfo.processInfo.thermalState != .serious, ProcessInfo.processInfo.thermalState != .critical else { return }
                switch result {
                case .success(let report): self.experiment = report; self.experimentStatus = "Local diagnostic completed."
                case .failure: self.experimentStatus = "Diagnostic rejected: local integrity, metadata or decode check failed."
                }
            }
        }
    }
    override init() {
        super.init()
        for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] _ in
                self?.stop("Session interrupted or failed. Explicitly restart.")
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            if ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical { self?.invalidateExperiment(); self?.stop("Stopped due to device temperature.") }
        })
        refresh()
    }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
    static func label(_ d: AVCaptureDevice) -> String {
        switch d.deviceType {
        case .builtInWideAngleCamera: return "Wide"
        case .builtInUltraWideCamera: return "Ultra wide"
        case .builtInTelephotoCamera: return "Telephoto"
        default: return "Rear physical camera"
        }
    }
    func refresh() {
        guard !active && !starting && !experimentBusy else { return }
        invalidateExperiment()
        lenses = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInTelephotoCamera], mediaType: .video, position: .back).devices.filter { !$0.isVirtualDevice && $0.position == .back }
        do {
            count = try store.records().count
            if let (e, image) = try store.latest() {
                evidence = e; thumbnail = image
                status = "Latest stored JPEG hash matches its local evidence record."
            } else { evidence = nil; thumbnail = nil }
        } catch { evidence = nil; thumbnail = nil; status = "Local record inventory or integrity check failed." }
    }
    func start(id: String, acknowledged: Bool) {
        guard !experimentBusy else { return }
        invalidateExperiment()
        guard acknowledged, UIApplication.shared.applicationState == .active, !active, !starting,
              let selected = lenses.first(where: { $0.uniqueID == id }), !selected.isVirtualDevice,
              ProcessInfo.processInfo.thermalState != .serious, ProcessInfo.processInfo.thermalState != .critical else { status = "Start blocked by consent, device or session state."; return }
        generation += 1; let token = generation
        starting = true; status = "Checking camera permission."
        let proceed: (Bool) -> Void = { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self, self.generation == token else { return }
                guard LabPolicy.mayStart(acknowledged: acknowledged, foreground: UIApplication.shared.applicationState == .active, permitted: granted, physicalRearLens: !selected.isVirtualDevice) else {
                    self.stop("Permission denied or app inactive. Check Settings and explicitly restart."); return
                }
                self.runGate.activate(token)
                self.configure(selected, token: token)
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: proceed(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video, completionHandler: proceed)
        default: proceed(false)
        }
    }
    private func configure(_ selected: AVCaptureDevice, token: Int) {
        queue.async {
            guard self.runGate.allows(token) else { return }
            self.pending = nil
            self.session.beginConfiguration()
            for input in self.session.inputs { self.session.removeInput(input) }
            for out in self.session.outputs { self.session.removeOutput(out) }
            do {
                guard self.session.canSetSessionPreset(.photo) else { throw LabError.unsupported }
                self.session.sessionPreset = .photo
                let input = try AVCaptureDeviceInput(device: selected)
                guard self.session.canAddInput(input) else { throw LabError.unsupported }
                self.session.addInput(input)
                guard self.session.canAddOutput(self.output) else { throw LabError.unsupported }
                self.session.addOutput(self.output)
                self.output.maxPhotoQualityPrioritization = .speed
                try selected.lockForConfiguration()
                if selected.isFocusModeSupported(.continuousAutoFocus) { selected.focusMode = .continuousAutoFocus }
                if selected.isExposureModeSupported(.continuousAutoExposure) { selected.exposureMode = .continuousAutoExposure }
                if selected.hasTorch && selected.isTorchModeSupported(.off) { selected.torchMode = .off }
                selected.unlockForConfiguration()
                self.session.commitConfiguration()
            } catch {
                self.session.commitConfiguration()
                DispatchQueue.main.async { if self.generation == token { self.stop("Camera configuration failed.") } }
                return
            }
            self.device = selected; self.requestedFocus = nil; self.requestedISO = nil; self.requestedSeconds = nil
            guard self.runGate.allows(token) else { return }
            self.session.startRunning()
            if !self.runGate.allows(token) { self.session.stopRunning(); return }
            let running = self.session.isRunning
            let jpeg = self.output.availablePhotoCodecTypes.contains(.jpeg)
            let focus = selected.isFocusModeSupported(.locked) && selected.isLockingFocusWithCustomLensPositionSupported
            let exposure = selected.isExposureModeSupported(.custom)
            let format = selected.activeFormat
            let range = String(format: "ISO %.0f–%.0f; exposure %.6f–%.6f s", format.minISO, format.maxISO, CMTimeGetSeconds(format.minExposureDuration), CMTimeGetSeconds(format.maxExposureDuration))
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                guard running && jpeg && UIApplication.shared.applicationState == .active else { self.stop("JPEG session unavailable."); return }
                self.starting = false; self.active = true; self.focusSupported = focus; self.exposureSupported = exposure
                self.range = range; self.status = "Live standard camera: " + Self.label(selected) + ". No optical or scientific claims."
                DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
                    if let self = self, self.generation == token { self.stop("Two-minute trial ended. Restart explicitly.") }
                }
            }
        }
    }
    func stop(_ message: String = "Camera stopped.") {
        runGate.revoke()
        generation += 1; operation = nil; active = false; starting = false; busy = false
        focusSupported = false; exposureSupported = false; range = ""; status = message
        queue.async {
            self.pending = nil
            if self.session.isRunning { self.session.stopRunning() }
            self.session.beginConfiguration()
            for input in self.session.inputs { self.session.removeInput(input) }
            for out in self.session.outputs { self.session.removeOutput(out) }
            self.session.commitConfiguration(); self.device = nil
        }
    }
    private func beginOperation() -> (Int, UUID)? {
        guard active && !busy && UIApplication.shared.applicationState == .active else { return nil }
        let op = UUID(); operation = op; busy = true
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            if let self = self, self.generation == token && self.operation == op { self.stop("Operation timed out. Restart explicitly.") }
        }
        return (token, op)
    }
    private func finish(_ token: Int, _ op: UUID, _ message: String) {
        DispatchQueue.main.async {
            guard self.generation == token && self.operation == op else { return }
            self.operation = nil; self.busy = false; self.status = message
        }
    }
    func focus(_ value: Double) {
        guard LabPolicy.bounded(value, 0, 1), focusSupported, let (token, op) = beginOperation() else { status = "Focus requires a supported lens and a value from 0 to 1."; return }
        queue.async {
            guard self.runGate.allows(token), let d = self.device, d.isFocusModeSupported(.locked), d.isLockingFocusWithCustomLensPositionSupported else { self.finish(token, op, "Manual focus unavailable."); return }
            do {
                try d.lockForConfiguration()
                self.requestedFocus = value
                d.setFocusModeLocked(lensPosition: Float(value)) { _ in
                    self.queue.async { self.finish(token, op, String(format: "Reported focus %.3f; verify visual response.", d.lensPosition)) }
                }
                d.unlockForConfiguration()
            } catch { self.finish(token, op, "Focus configuration failed.") }
        }
    }
    func exposure(iso: Double, seconds: Double) {
        guard exposureSupported, iso.isFinite, seconds.isFinite, let (token, op) = beginOperation() else { status = "Manual exposure requires supported numeric values."; return }
        queue.async {
            guard self.runGate.allows(token), let d = self.device, d.isExposureModeSupported(.custom),
                  LabPolicy.bounded(iso, Double(d.activeFormat.minISO), Double(d.activeFormat.maxISO)),
                  LabPolicy.bounded(seconds, CMTimeGetSeconds(d.activeFormat.minExposureDuration), CMTimeGetSeconds(d.activeFormat.maxExposureDuration)) else {
                self.finish(token, op, "Values outside the current lens range."); return
            }
            let duration = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
            guard duration.isValid, CMTimeCompare(duration, d.activeFormat.minExposureDuration) >= 0,
                  CMTimeCompare(duration, d.activeFormat.maxExposureDuration) <= 0 else { self.finish(token, op, "Duration not representable within lens range."); return }
            do {
                try d.lockForConfiguration()
                self.requestedISO = iso; self.requestedSeconds = seconds
                d.setExposureModeCustom(duration: duration, iso: Float(iso)) { _ in
                    self.queue.async { self.finish(token, op, String(format: "Reported ISO %.0f, %.6f s; verify capture metadata.", d.iso, CMTimeGetSeconds(d.exposureDuration))) }
                }
                d.unlockForConfiguration()
            } catch { self.finish(token, op, "Exposure configuration failed.") }
        }
    }
    func capture() {
        guard count < LabPolicy.maxRecords, let (token, op) = beginOperation() else { status = "Capture unavailable or local record limit reached."; return }
        queue.async {
            guard self.runGate.allows(token), let d = self.device, self.session.isRunning, self.output.availablePhotoCodecTypes.contains(.jpeg), self.output.supportedFlashModes.contains(.off) else { self.finish(token, op, "JPEG capture unavailable."); return }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.photoQualityPrioritization = .speed
            settings.flashMode = .off
            self.pending = PendingPhoto(id: settings.uniqueID, generation: token, operation: op,
                snapshot: DeviceSnapshot(lens: Self.label(d), focus: Double(d.lensPosition), iso: Double(d.iso),
                    seconds: CMTimeGetSeconds(d.exposureDuration), focusMode: String(describing: d.focusMode), exposureMode: String(describing: d.exposureMode),
                    requestedFocus: self.requestedFocus, requestedISO: self.requestedISO, requestedSeconds: self.requestedSeconds))
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let bytes = error == nil ? photo.fileDataRepresentation() : nil
        queue.async {
            guard self.pending?.id == id else { return }
            self.pending?.data = bytes
            self.pending?.failed = bytes == nil
        }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let id = resolvedSettings.uniqueID
        queue.async {
            guard let p = self.pending, p.id == id else { return }
            self.pending = nil
            guard error == nil, !p.failed, let data = p.data else { self.finish(p.generation, p.operation, "Capture failed."); return }
            DispatchQueue.main.async {
                guard self.generation == p.generation, self.operation == p.operation, self.active, UIApplication.shared.applicationState == .active else { return }
                defer { self.operation = nil; self.busy = false }
                do {
                    let (e, image) = try self.store.save(data, snapshot: p.snapshot)
                    self.evidence = e; self.thumbnail = image
                    self.count = try self.store.records().count
                    self.status = "Local original and metadata saved; no scientific validation."
                } catch { self.status = "Local storage failed or limit reached. Inspect record count." }
            }
        }
    }
    func clearRecords() {
        guard !active && !starting && !busy && !experimentBusy else { return }
        invalidateExperiment()
        do { try store.clear(); evidence = nil; thumbnail = nil; count = 0; status = "Local test records deleted." }
        catch { status = "Deletion failed." }
    }
}

private struct LivePreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> Preview {
        let view = Preview(); view.layerView.session = session; view.layerView.videoGravity = .resizeAspect; return view
    }
    func updateUIView(_ view: Preview, context: Context) {}
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var layerView: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

// MARK: - Presentation (Focal Eye palette; mirrors ios/Sources/BrandTokens.swift values, follows system appearance)

private struct LabColors {
    let background, surface, text, secondary, accent, hairline, caution, cautionText: Color
    static func resolve(_ scheme: ColorScheme) -> LabColors {
        scheme == .dark
            ? LabColors(background: hex(0x07090F), surface: hex(0x181C29), text: hex(0xEEF1F7), secondary: hex(0xA9B1C3),
                        accent: hex(0x45E0C8), hairline: hex(0x2A3042), caution: hex(0xFCD34D), cautionText: hex(0xFDF3C7))
            : LabColors(background: hex(0xF6F7FB), surface: hex(0xFFFFFF), text: hex(0x0B0E16), secondary: hex(0x525A6B),
                        accent: hex(0x00786B), hairline: hex(0xDDE1EA), caution: hex(0x8A4C00), cautionText: hex(0x3D2200))
    }
    private static func hex(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1)
    }
}

private struct LabCard<Content: View>: View {
    let c: LabColors
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(c.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(c.hairline, lineWidth: 1))
    }
}

private struct LabSafety: View {
    let c: LabColors
    var compact = false
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(c.caution).font(.subheadline.weight(.bold))
            Text(compact ? "Indoor targets only. Never aim at the Sun, lasers or intense lights."
                         : "Indoor stationary targets only: printed text, plain fabric or a matte object under diffuse room light. Never aim at the Sun, lasers or intense lights. No astronomy, medical use, scientific processing, export or upload.")
                .font(.footnote.weight(.medium)).foregroundColor(c.cautionText).fixedSize(horizontal: false, vertical: true)
        }
        .padding(compact ? 10 : 12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.caution.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.caution.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

private struct LabShutter: View {
    let c: LabColors
    let enabled: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(enabled ? c.accent : c.hairline, lineWidth: 4)
                Circle().fill(enabled ? c.accent : c.secondary.opacity(0.35)).padding(9)
            }
            .frame(width: LabLayout.shutter, height: LabLayout.shutter).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel("Capture standard JPEG")
        .accessibilityHint(enabled ? "Saves an unmodified original and its metadata on this iPhone" : "Available while the camera is running")
    }
}

private struct LabPlaceholder: View {
    var body: some View {
        ZStack {
            Color(.sRGB, red: 16 / 255, green: 19 / 255, blue: 28 / 255, opacity: 1)
            VStack(spacing: 6) {
                Image(systemName: "video.slash").font(.title2)
                Text("Camera layout preview").font(.subheadline.weight(.semibold))
                Text("No camera is running").font(.caption)
            }.foregroundColor(.white.opacity(0.85))
        }.accessibilityHidden(true)
    }
}

private struct CameraLabView: View {
    @StateObject private var lab = CameraLab()
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @State private var agreed = false
    @State private var lens = ""
    @State private var focus = ""
    @State private var iso = ""
    @State private var exposure = ""
    @State private var manual = false
    @State private var deleting = false
    @State private var sameScene = false
    @State private var pairOffset = 0
    @State private var showLegacyReports = false
    @State private var showEditor = false
    @FocusState private var editing: Bool

    /// Simulator-only CI hook for layout screenshots; compiled out of device builds and never starts a session.
    private let preview: (layout: Bool, manual: Bool) = {
        #if targetEnvironment(simulator)
        let a = ProcessInfo.processInfo.arguments
        return (a.contains("-cameralab.layoutPreview"), a.contains("-cameralab.manualPreview"))
        #else
        return (false, false)
        #endif
    }()
    private var cameraMode: Bool { preview.layout || LabLayout.cameraMode(active: lab.active, starting: lab.starting) }

    var body: some View {
        let c = LabColors.resolve(scheme)
        NavigationStack {
            ZStack {
                c.background.ignoresSafeArea()
                if cameraMode { cameraScreen(c) } else { setupScreen(c) }
            }
            .navigationTitle("MA Camera Lab")
            .navigationBarTitleDisplayMode(.inline)

        }
        .tint(c.accent)
        .sheet(isPresented: $showEditor) { manualEditor(c) }
        .onChange(of: cameraMode) { running in if !running { showEditor = false; editing = false; manual = false } }
        .onChange(of: scene) { phase in
            if phase != .active { sameScene = false; showEditor = false; editing = false; lab.invalidateExperiment() }
            if phase == .background || (phase == .inactive && (lab.active || lab.starting)) { agreed = false; lab.stop("App left foreground. Restart explicitly.") }
        }
        .onChange(of: lab.count) { _ in pairOffset = 0; sameScene = false; lab.invalidateExperiment() }
        .onDisappear { agreed = false; sameScene = false; showEditor = false; lab.invalidateExperiment(); lab.stop() }
        .confirmationDialog("Delete all local test records?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete originals and metadata", role: .destructive) { lab.clearRecords() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Setup (camera stopped): consent, lens, start, records

    @ViewBuilder private func setupScreen(_ c: LabColors) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CONTROLLED PERSONAL VALIDATION").font(.caption.weight(.semibold)).tracking(1.2).foregroundColor(c.accent)
                    Text("Standard camera test harness. Separate from MicroAstra; no scientific claims.").font(.footnote).foregroundColor(c.secondary)
                }
                LabSafety(c: c)
                LabCard(c: c) {
                    Toggle(isOn: $agreed) {
                        Text("I understand and agree to the indoor test limits").font(.subheadline).foregroundColor(c.text)
                    }
                    .onChange(of: agreed) { if !$0 { lab.stop() } }
                    .frame(minHeight: 44)
                    Divider().overlay(c.hairline)
                    HStack {
                        Text("Physical rear lens").font(.subheadline.weight(.semibold)).foregroundColor(c.text)
                        Spacer()
                        Button { lab.refresh(); lens = "" } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44) }
                            .accessibilityLabel("Refresh rear lenses").disabled(lab.active || lab.starting)
                    }
                    if lab.lenses.isEmpty {
                        Text("No physical rear lens reported on this device.").font(.footnote).foregroundColor(c.secondary)
                    } else {
                        Picker("Physical rear lens", selection: $lens) {
                            if lens.isEmpty { Text("Select").tag("") }
                            ForEach(lab.lenses, id: \.uniqueID) { d in Text(CameraLab.label(d)).tag(d.uniqueID) }
                        }
                        .pickerStyle(.segmented).disabled(lab.active || lab.starting)
                    }
                    Button { sameScene = false; focus = ""; iso = ""; exposure = ""; lab.start(id: lens, acknowledged: agreed) } label: {
                        Label("Start selected camera", systemImage: "video.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!agreed || lens.isEmpty || lab.active || lab.starting || lab.experimentBusy || scene != .active)
                }
                Text(lab.status).font(.footnote).foregroundColor(c.text).accessibilityLabel("Camera status: " + lab.status)
                records(c)
                experimentCard(c)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func exifLine(_ e: CaptureEvidence) -> String {
        let isoText: String = e.exifISO.map { String(format: "%.0f", $0) } ?? "unavailable"
        let exposureText: String = e.exifExposureSeconds.map { String(format: "%.6f s", $0) } ?? "unavailable"
        return "EXIF ISO \(isoText) · EXIF exposure \(exposureText)"
    }

    @ViewBuilder private func records(_ c: LabColors) -> some View {
        LabCard(c: c) {
            HStack {
                Text("Local test records").font(.subheadline.weight(.semibold)).foregroundColor(c.text)
                Spacer()
                Text("\(lab.count)/\(LabPolicy.maxRecords)").font(.subheadline.monospacedDigit()).foregroundColor(c.secondary)
            }
            if let image = lab.thumbnail {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel("Latest standard JPEG preview")
            }
            if let e = lab.evidence {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(e.pixelWidth) × \(e.pixelHeight) · \(e.lensType)")
                    Text(String(format: "Reported ISO %.0f · %.6f s · focus %.3f", e.reportedISO, e.reportedExposureSeconds, e.reportedLensPosition))
                    Text(exifLine(e))
                    Text("SHA-256 " + e.sha256).font(.caption.monospaced()).textSelection(.enabled)
                }
                .font(.footnote).foregroundColor(c.secondary)
            } else {
                Text("No records yet. Captures stay on this iPhone; nothing is exported.").font(.footnote).foregroundColor(c.secondary)
            }
            Button(role: .destructive) { deleting = true } label: {
                Label("Delete all local test records", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered).disabled(lab.active || lab.starting || lab.busy || lab.experimentBusy || lab.count == 0)
        }
    }

    // B18.1 offline diagnostic. No camera access, no export or persisted derived images.
    @ViewBuilder private func experimentCard(_ c: LabColors) -> some View {
        LabCard(c: c) {
            Text("Integrated imaging engine · Bundle 18.2").font(.headline).foregroundColor(c.text)
            Text("Personal indoor research only. Local hash-checked JPEGs, up to 1024-pixel geometric registration. Derived grayscale evidence only; no optical or scientific validation, export or saved derived image.").font(.footnote).foregroundColor(c.secondary)
            if lab.count >= 2 {
                Picker("Adjacent stored pair", selection: $pairOffset) {
                    ForEach(0..<(lab.count-1), id: \.self) { offset in
                        Text(offset == 0 ? "Latest pair · \(lab.count-1) and \(lab.count)" : "Records \(lab.count-offset-1) and \(lab.count-offset)").tag(offset)
                    }
                }.disabled(lab.active || lab.starting || lab.busy || lab.experimentBusy)
                    .onChange(of: pairOffset) { _ in sameScene = false; lab.invalidateExperiment() }
            }
            Toggle("I used the same stationary indoor target for the selected records.", isOn: $sameScene)
                .onChange(of: sameScene) { if !$0 { lab.invalidateExperiment() } }
            Button("Run integrated JPEG diagnostic") { lab.runExperiment(pairOffset: pairOffset) }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .disabled(!sameScene || scene != .active || lab.active || lab.starting || lab.busy || lab.experimentBusy || lab.count == 0)
            if lab.experimentBusy { ProgressView("Checking local originals") }
            if !lab.experimentStatus.isEmpty { Text(lab.experimentStatus).font(.footnote) }
            if let report = lab.experiment {
                if let image = report.image {
                    Image(uiImage: image).resizable().interpolation(.none).scaledToFit().frame(maxHeight: 220)
                        .accessibilityLabel("Derived bounded grayscale JPEG preview, not an original")
                }
                Text("Derived preview: \(report.gray.width) × \(report.gray.height)")
                Text(String(format: "Mean normalized gray %.4f · endpoint fraction %.4f", report.gray.mean, report.gray.endpointFraction))
                Text("Selected moving SHA-256 " + report.hash).font(.caption.monospaced())
                if let hash = report.otherHash { Text("Selected reference SHA-256 " + hash).font(.caption.monospaced()) }
                Text(report.reason).font(.footnote)
                Text(String(format: "Latest preview SD %.5f · mean edge difference %.5f", report.gray.standardDeviation, report.gray.meanEdgeDifference))
                    .font(.footnote)
                if let native = report.native { nativeCard(native) }
                DisclosureGroup("Legacy registration benchmarks", isExpanded: $showLegacyReports) {
                    if let adaptive = report.adaptive { adaptiveCard(adaptive) }
                    ForEach(report.reports, id: \.level) { scale in registrationCard(scale) }
                }
                Text("Scores measure decoded JPEG disagreement, not alignment accuracy or optical resolution. Higher-resolution tests use a fixed sample stride; scores across scales are not directly comparable.").font(.footnote)
            }
        }
    }

    private func nativeNumber(_ values: [String: Any], _ key: String) -> Double {
        (values[key] as? NSNumber)?.doubleValue ?? -1
    }
    @ViewBuilder private func nativeCard(_ report: LabNativeReport) -> some View {
        Divider()
        Text("OpenCV \(report.values["version"] as? String ?? "unknown") · shared native engine").font(.headline)
        Text(report.reason).font(.footnote)
        Text("\(report.reference.width) × \(report.reference.height) processing pixels")
        Text("Detector \(report.values["detector"] as? String ?? "none") · SIFT \(report.values["siftMatches"] as? Int ?? 0) · ORB \(report.values["orbMatches"] as? Int ?? 0) reciprocal matches").font(.caption)
        Text("Fitting \(report.values["trainingMatches"] as? Int ?? 0) · held out \(report.values["validationMatches"] as? Int ?? 0)").font(.caption)
        if report.values["phaseAvailable"] as? Bool == true {
            Text(String(format:"Exploratory phase shift (%.2f, %.2f), response %.4f",
                        nativeNumber(report.values,"phaseX"),nativeNumber(report.values,"phaseY"),nativeNumber(report.values,"phaseResponse"))).font(.caption)
        }
        ForEach(report.models.indices, id: \.self) { index in
            nativeModel(report.models[index], selected: report.selected == index)
        }
        if let (a,b) = report.alignedImages {
            HStack {
                VStack { Text("Reference on valid support"); Image(uiImage:a).resizable().scaledToFit() }
                VStack { Text("Warped moving on valid support"); Image(uiImage:b).resizable().scaledToFit() }
            }.font(.caption).frame(maxHeight:200).accessibilityLabel("Derived reference and geometrically aligned image, invalid overlap black")
        }
        if let reason = report.values["eccReason"] as? String,!reason.isEmpty {
            Text("Exploratory ECC · \(reason)").font(.caption)
            Text(String(format:"ECC %.5f · median transfer error %.4f px",nativeNumber(report.values,"ecc"),nativeNumber(report.values,"eccMedianError"))).font(.caption)
        }
        Text("Known-transform control on decoded reference").font(.headline)
        Text(report.values["controlAccepted"] as? Bool == true ? "Control passed provisional 3 px limit" : "Control unverified or rejected")
        Text(report.values["controlReason"] as? String ?? "No control result").font(.caption)
        if nativeNumber(report.values,"controlMaxError") >= 0 {
            Text(String(format:"Maximum corner error %.4f px",nativeNumber(report.values,"controlMaxError"))).font(.caption)
        }
        Text(String(format:"Pair engine %.3f s · pair + control %.3f s",nativeNumber(report.values,"seconds"),nativeNumber(report.values,"totalSeconds"))).font(.caption)
        if nativeNumber(report.values,"residentBefore") > 0 && nativeNumber(report.values,"residentAfter") > 0 {
            Text(String(format:"Process resident memory before %.1f MiB · after %.1f MiB · lifetime peak %.1f MiB",
                        nativeNumber(report.values,"residentBefore")/1048576,nativeNumber(report.values,"residentAfter")/1048576,
                        nativeNumber(report.values,"processLifetimePeak")/1048576)).font(.caption)
            Text("Process-wide measurements, not isolated algorithm peak memory.").font(.caption)
        }
        Text("Known digital transforms are not physical calibration. Geometry is selected using internal checks; lower image error can reflect interpolation. No optical enhancement, fusion or scientific claim.").font(.footnote)
    }
    @ViewBuilder private func nativeModel(_ model: [String: Any], selected: Bool) -> some View {
        Divider()
        Text((model["name"] as? String ?? "Model") + (selected ? " · selected prototype" : "")).font(.headline)
        Text(model["reason"] as? String ?? "Unavailable").font(.caption)
        Text(String(format:"Overlap %.1f%% · held-out median error %.3f px · fit/held inliers %d/%d",
                    nativeNumber(model,"overlap")*100,nativeNumber(model,"medianError"),
                    model["trainingInliers"] as? Int ?? 0, model["validationInliers"] as? Int ?? 0)).font(.caption)
        if nativeNumber(model,"baselineRMSE") >= 0 {
            Text(String(format:"Raw RMSE %.6f → %.6f · correlation %.4f → %.4f",nativeNumber(model,"baselineRMSE"),nativeNumber(model,"alignedRMSE"),
                        nativeNumber(model,"baselineCorrelation"),nativeNumber(model,"alignedCorrelation"))).font(.caption)
        }
        if let matrix = model["transform"] as? [NSNumber] {
            Text("Ref → moving matrix: " + matrix.map { String(format:"%.5f",$0.doubleValue) }.joined(separator:", ")).font(.caption.monospaced())
        }
        if let tiles = model["tiles"] as? [[String: Any]] {
            ForEach(tiles.indices, id: \.self) { i in
                let tile = tiles[i]
                Text(String(format:"Tile %d · %@ · matches/inliers %d/%d · median %.3f px · correlation %.4f",i+1,
                            tile["pass"] as? Bool == true ? "pass" : "reject",tile["matches"] as? Int ?? 0,tile["inliers"] as? Int ?? 0,
                            nativeNumber(tile,"medianError"),nativeNumber(tile,"correlation"))).font(.caption)
            }
        }
    }

    @ViewBuilder private func adaptiveCard(_ report: LabAdaptiveResult) -> some View {
        Divider()
        Text("Adaptive translation experiment · 18.1B").font(.headline)
        Text(report.reason).font(.footnote)
        ForEach(report.stages.indices, id: \.self) { i in
            let stage = report.stages[i]
            Text(String(format:"%d px cap · center (%d, %d) · radius %d · candidate (%d, %d) · normalized cost %.6f · gap %.6f",
                        stage.level,stage.centerX,stage.centerY,stage.radius,stage.dx,stage.dy,stage.score,stage.gap)).font(.caption.monospaced())
            if stage.boundary { Text("Search boundary reached.").font(.caption) }
        }
        if let phase = report.phase {
            Text(String(format:"Exploratory phase correlation (coarse pixels): (%d, %d), peak %.5f, next %.5f",phase.dx,phase.dy,phase.peak,phase.runnerUp)).font(.caption)
        } else { Text("Phase correlation unavailable.").font(.caption) }
        Text("Held-out spatial tiles passed: \(report.validationTiles)/4").font(.footnote)
        if let x = report.shiftX,let y = report.shiftY,let base = report.baseline,let aligned = report.aligned {
            Text("Candidate translation: (\(x), \(y)) at 256 px cap")
            Text(String(format:"Held-out raw RMSE %.6f → %.6f",base,aligned))
            if let a = report.reference,let b = report.moving,let first = LabExperiment.display(a),let second = LabExperiment.display(b) {
                HStack {
                    VStack { Text("Reference crop"); Image(uiImage:first).resizable().scaledToFit() }
                    VStack { Text("Translated crop"); Image(uiImage:second).resizable().scaledToFit() }
                }.font(.caption).frame(maxHeight:170)
            }
            if let f = report.fractional {
                Text(String(format:"Exploratory fractional candidate (%.1f, %.1f), raw RMSE %.6f",f.dx,f.dy,sqrt(f.mse))).font(.caption)
            }
        }
        Text(String(format:"%d sampled comparisons · %.3f s adaptive compute",report.evaluations,report.elapsed)).font(.caption)
        Text("Normalized matching, phase correlation and spatial checks are experimental. Spatial tiles are not independent ground truth. Rotation and scale are not estimated. Raw error and normalized costs are different metrics. No optical gain claimed.").font(.footnote)
    }

    @ViewBuilder private func registrationCard(_ scale: LabRegistration) -> some View {
        Divider()
        Text("Maximum \(scale.level) px · radius ±\(scale.radius) · stride \(scale.stride)").font(.headline)
        Text(scale.reason).font(.footnote)
        if let base = scale.baseline, let gap = scale.gap {
            Text(String(format: "Baseline RMSE %.6f · runner-up MSE gap %.8f", base, gap))
            Text(String(format: "Gray SD reference %.5f / moving %.5f · mean edge difference %.5f / %.5f", scale.referenceSD, scale.movingSD, scale.referenceEdge, scale.movingEdge))
                .font(.caption)
            ForEach(scale.top.indices, id: \.self) { index in
                let entry = scale.top[index]
                Text(String(format: "Candidate %d: (%d, %d), MSE %.8f", index+1, entry.dx, entry.dy, entry.mse))
                    .font(.caption.monospaced())
            }
            Text("Candidate scores are exploratory, including rejected candidates.").font(.caption)
        }
        if let pair = scale.comparison {
            Text("Integer shift: \(pair.dx), \(pair.dy) preview pixels")
            Text(String(format: "Unaligned RMSE %.6f · aligned RMSE %.6f", pair.baseline, pair.aligned))
            if let a = scale.reference, let b = scale.aligned,
               let first = LabExperiment.display(a), let second = LabExperiment.display(b) {
                HStack {
                    VStack { Text("Reference crop"); Image(uiImage: first).resizable().scaledToFit() }
                    VStack { Text("Aligned crop"); Image(uiImage: second).resizable().scaledToFit() }
                }.font(.caption).frame(maxHeight: 170)
                .accessibilityLabel("Derived reference and integer-aligned JPEG crops, not original images")
            }
            if let fractional = scale.fractional {
                Text(String(format: "Exploratory half-pixel candidate (%.1f, %.1f), RMSE %.6f", fractional.dx, fractional.dy, sqrt(fractional.mse)))
                    .font(.caption)
                Text("Bilinear resampling may lower error by smoothing. Not an accepted subpixel measurement.").font(.caption)
            }
        }
        Text(String(format: "%d samples per candidate · %d sample evaluations · %.3f s compute", scale.samples, scale.evaluations, scale.elapsed)).font(.caption)
    }

    // MARK: Camera (starting or running): one non-scrolling screen, preview and shutter always visible together

    @ViewBuilder private func cameraScreen(_ c: LabColors) -> some View {
        VStack(spacing: LabLayout.spacing) {
            LabSafety(c: c, compact: true).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            if showManual { manualPanel(c).dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
            ZStack(alignment: .topLeading) {
                if preview.layout { LabPlaceholder() } else { LivePreview(session: lab.session).accessibilityLabel("Live standard camera feed") }
                Text(preview.layout ? "Layout preview · no camera" : (lab.range.isEmpty ? "Starting" : lab.range))
                    .font(.caption2.monospacedDigit()).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.85))).padding(10)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            .frame(maxWidth: .infinity, minHeight: LabLayout.minimumPreview, maxHeight: .infinity)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .layoutPriority(-1)
            Text(preview.layout ? "Simulator layout check. Capture is disabled because no camera is running." : lab.status)
                .font(.footnote).foregroundColor(c.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityLabel("Camera status: " + lab.status)
            captureBar(c)
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var showManual: Bool { (manual && (lab.focusSupported || lab.exposureSupported)) || preview.manual }

    @ViewBuilder private func captureBar(_ c: LabColors) -> some View {
        HStack(spacing: 12) {
            Button { lab.stop(); agreed = false; manual = false } label: {
                Label("Stop", systemImage: "stop.fill").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered).disabled(!lab.active && !lab.starting)
            LabShutter(c: c, enabled: lab.active && !lab.busy && lab.count < LabPolicy.maxRecords) { editing = false; lab.capture() }
            Button { manual.toggle() } label: {
                VStack(spacing: 2) {
                    Image(systemName: "slider.horizontal.3")
                    Text("\(lab.count)/\(LabPolicy.maxRecords)").font(.caption2.monospacedDigit())
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered).disabled(!(lab.focusSupported || lab.exposureSupported) || lab.busy)
            .accessibilityLabel(manual ? "Hide manual focus and exposure" : "Show manual focus and exposure")
            .accessibilityValue("\(lab.count) of \(LabPolicy.maxRecords) local records")
        }
        .frame(height: LabLayout.bar)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// The camera workspace has no keyboard. Precise input uses a separate safe-area-aware sheet.
    @ViewBuilder private func manualPanel(_ c: LabColors) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if lab.focusSupported || preview.manual {
                Text("Entered focus (0–1): " + (focus.isEmpty ? "Not set" : focus))
                    .font(.footnote).foregroundColor(c.text)
            }
            if lab.exposureSupported || preview.manual {
                Text("Entered ISO: " + (iso.isEmpty ? "Not set" : iso) + " · Exposure (s): " + (exposure.isEmpty ? "Not set" : exposure))
                    .font(.footnote).foregroundColor(c.text)
            }
            Button("Edit manual values") { showEditor = true }
                .buttonStyle(.bordered).frame(minHeight: 44).disabled(lab.busy)
            Text("Switch lens: stop, select another lens, restart.").font(.caption).foregroundColor(c.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.hairline, lineWidth: 1))
    }

    @ViewBuilder private func manualEditor(_ c: LabColors) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    LabSafety(c: c, compact: true)
                    Text("Capture is unavailable in this editor. Return to the live preview to capture.").font(.footnote)
                    if lab.focusSupported || preview.manual {
                        Text("Focus position (0–1, not distance)").font(.subheadline)
                        TextField("Focus", text: $focus).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($editing)
                            .accessibilityLabel("Focus position zero to one")
                        Button("Apply focus") { editing = false; if let n = Double(focus) { lab.focus(n) } }
                            .buttonStyle(.bordered).frame(minHeight: 44).disabled(!lab.active || lab.busy || Double(focus) == nil)
                    }
                    if lab.exposureSupported || preview.manual {
                        Text("ISO").font(.subheadline)
                        TextField("ISO", text: $iso).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($editing)
                        Text("Exposure (seconds)").font(.subheadline)
                        TextField("Seconds", text: $exposure).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).focused($editing)
                            .accessibilityLabel("Exposure in seconds")
                        Button("Apply exposure and ISO") { editing = false; if let i = Double(iso), let e = Double(exposure) { lab.exposure(iso: i, seconds: e) } }
                            .buttonStyle(.bordered).frame(minHeight: 44).disabled(!lab.active || lab.busy || Double(iso) == nil || Double(exposure) == nil)
                    }
                    Text(lab.status).font(.footnote)
                    Button("Stop camera") { editing = false; showEditor = false; agreed = false; manual = false; lab.stop() }
                        .buttonStyle(.bordered).frame(minHeight: 44)
                }
                .padding(16)
            }
            .navigationTitle("Manual camera settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { editing = false; showEditor = false } }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { editing = false } }
            }
        }
        .tint(c.accent)
    }
}

#if targetEnvironment(simulator)
// CI-only synthetic controls; does not instantiate CameraLabView or use any capture records.
private struct NativeSimulatorControls: View {
    @State private var status = "Running synthetic imaging controls"
    var body: some View {
        VStack(spacing: 20) {
            Text("MicroAstra native imaging controls").font(.headline)
            Text(status)
            Text("Simulator synthetic fixtures only. Camera inactive. No optical claim.").font(.caption)
        }.padding().task {
            let passed = await Task.detached { MARegistrationBridge.runSimulatorControls() }.value
            status = passed ? "PASS" : "FAIL"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("microastra-native-controls")
            try? Data(status.utf8).write(to: url, options: .atomic)
        }
    }
}
#endif
@main struct MicroAstraCameraLabApp: App {
    var body: some Scene {
        WindowGroup {
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-cameralab.nativeControls") {
                NativeSimulatorControls()
            } else { CameraLabView() }
            #else
            CameraLabView()
            #endif
        }
    }
}
#endif
