import Foundation

func check(_ condition: Bool, _ name: String) {
    if !condition { fatalError("FAIL: " + name) }
}
check(LabPolicy.mayStart(acknowledged: true, foreground: true, permitted: true, physicalRearLens: true), "positive gate")
for mask in 0..<15 {
    check(!LabPolicy.mayStart(acknowledged: mask & 1 != 0, foreground: mask & 2 != 0,
        permitted: mask & 4 != 0, physicalRearLens: mask & 8 != 0), "deny incomplete gate")
}
check(LabPolicy.bounded(0,0,1) && LabPolicy.bounded(1,0,1), "range endpoints")
for invalid in [Double.nan, Double.infinity, -0.01, 1.01] {
    check(!LabPolicy.bounded(invalid,0,1), "deny invalid")
}
check(!LabPolicy.bounded(0.5,1,0), "inverted bounds")
let gate = LabRunGate()
check(!gate.allows(1), "default closed")
gate.activate(1)
check(gate.allows(1) && !gate.allows(2), "exact token")
gate.revoke()
check(!gate.allows(1), "revoke")
gate.activate(2)
check(!gate.allows(1) && gate.allows(2), "stale token rejected")
// Camera layout: preview and shutter visible together without scrolling (PR 17 audit regression).
check(LabLayout.cameraMode(active: true, starting: false) && LabLayout.cameraMode(active: false, starting: true), "camera layout while starting or running")
check(!LabLayout.cameraMode(active: false, starting: false), "setup layout when stopped")
// iPhone SE (3rd gen), iPhone 15, iPhone 15 Pro Max visible heights; fixed rows: safety, status, optional manual panel.
for available in [559.0, 715.0, 788.0] {
    for (fixed, rows) in [(110.0, 2), (230.0, 3)] {
        check(LabLayout.fitsWithoutScrolling(available: available, fixed: fixed, rows: rows), "fits \(available) \(fixed)")
        check(LabLayout.previewHeight(available: available, fixed: fixed, rows: rows) >= LabLayout.minimumPreview, "minimum preview")
    }
}
check(!LabLayout.fitsWithoutScrolling(available: 300, fixed: 200, rows: 3), "too small reported")
check(!LabLayout.fitsWithoutScrolling(available: .nan, fixed: 0, rows: 0), "invalid reported")
check(LabLayout.shutter >= 44 && LabLayout.bar >= LabLayout.shutter, "shutter touch target")
print("Camera lab pure policy checks passed; hardware untested.")


// B18.1 arithmetic contract: synthetic unit fixtures only; not physical validation.
check(LabGray(width: Int.max, height: 8, pixels: []) == nil, "reject oversized dimensions before multiplication")
check(LabGray(width: 8, height: 8, pixels: [0]) == nil, "reject malformed buffer")
let endpoints = LabGray(width: 8, height: 8, pixels: Array(repeating: [UInt8(0), UInt8(255)], count: 32).flatMap { $0 })!
check(abs(endpoints.mean - 0.5) < 0.00000001 && endpoints.endpointFraction == 1, "normalized mean and endpoint fraction")
let side = 24
var samples: [UInt8] = []
var seed: UInt32 = 17
for _ in 0..<(side*side) {
    seed = seed &* 1664525 &+ 1013904223
    samples.append(UInt8((seed >> 24) & 255))
}
let fixed = LabGray(width: side, height: side, pixels: samples)!
func displaced(_ dx: Int, _ dy: Int) -> LabGray {
    var out = [UInt8](repeating: 0, count: side*side)
    for y in 0..<side { for x in 0..<side {
        let xx = x-dx, yy = y-dy
        if (0..<side).contains(xx) && (0..<side).contains(yy) { out[y*side+x] = samples[yy*side+xx] }
    }}
    return LabGray(width: side, height: side, pixels: out)!
}
let registered = fixed.compare(displaced(1,-2))
check(registered?.dx == 1 && registered?.dy == -2, "known signed integer shift")
check((registered?.baseline ?? 0) > 0 && registered?.aligned == 0, "common-support baseline and aligned RMSE")
check(fixed.compare(displaced(3,0)) == nil, "reject boundary optimum")
let flat = LabGray(width: side, height: side, pixels: Array(repeating: 100, count: side*side))!
check(flat.compare(flat) == nil, "reject ambiguous flat target")
check(fixed.compare(endpoints) == nil, "reject differing shapes")
print("B18.1 bounded grayscale arithmetic checks passed; physical JPEG diagnostic untested.")


// Pair policy tests: metadata is a screening condition, not calibrated evidence.
func pair(lens: String = "Wide", width: Int = 4000, rf: Double? = 0.5, ri: Double? = 100, rs: Double? = 0.01,
          focus: Double = 0.5, iso: Double = 100, seconds: Double = 0.01, at: Double = 100) -> LabPairSettings {
    LabPairSettings(lens: lens, width: width, height: 3000, requestedFocus: rf, requestedISO: ri, requestedSeconds: rs,
                    focus: focus, iso: iso, seconds: seconds, time: Date(timeIntervalSince1970: at))
}
let earlier = pair()
check(pair(at: 120).matches(earlier), "matched settings")
check(pair(at: 220).matches(earlier), "inclusive maximum interval")
check(!pair(at: 221).matches(earlier) && !pair(at: 100).matches(earlier) && !pair(at: 99).matches(earlier), "reject excessive, tied or reversed capture time")
check(!pair(lens: "Ultra wide", at: 120).matches(earlier), "reject lens mismatch")
check(!pair(width: 2000, at: 120).matches(earlier), "reject dimension mismatch")
check(!pair(rf: nil, at: 120).matches(earlier) && !pair(ri: nil, at: 120).matches(earlier) && !pair(rs: nil, at: 120).matches(earlier), "require all manual settings")
check(!pair(ri: 200, at: 120).matches(earlier), "reject requested setting mismatch")
check(!pair(focus: 0.6, at: 120).matches(earlier) && !pair(iso: 120, at: 120).matches(earlier) && !pair(seconds: 0.02, at: 120).matches(earlier), "reject reported mismatch")
check(!pair(iso: .infinity, at: 120).matches(earlier) && !pair(focus: .nan, at: 120).matches(earlier) && !pair(seconds: 0, at: 120).matches(earlier), "reject nonfinite and nonpositive metadata")
check(!pair(iso: 150, at: 120).matches(pair(iso: 150)), "reject mutually matching but wrong applied settings")
print("B18.1 pair-screening policy checks passed; calibration and hardware remain untested.")


// B18.1A: known-transform controls. Synthetic fixtures are not real-camera calibration.
let interior = fixed.diagnose(displaced(1,-2), level: 128)
check(interior.comparison?.dx == 1 && interior.comparison?.dy == -2, "classified known shift")
check(interior.top.count == 3 && interior.top[0].mse == 0 && (interior.gap ?? 0) > 0.00001, "candidate scores and gap")
check(interior.reference?.pixels == interior.aligned?.pixels && interior.reference?.width == side-6, "aligned same-support crops")
check(interior.fractional?.mse == 0, "exact integer not worsened by fractional probe")
let bound = fixed.diagnose(displaced(3,0), level: 128)
check(bound.reason.contains("Search-bound") && bound.comparison == nil && bound.fractional == nil, "boundary rejection and no fractional override")
let ambiguous = flat.diagnose(flat, level: 128)
check(ambiguous.reason.lowercased().contains("ambiguous") && ambiguous.comparison == nil && ambiguous.fractional == nil, "ambiguity classification")
check(flat.standardDeviation < 0.00000001 && flat.meanEdgeDifference == 0, "flat texture metrics")
check(fixed.standardDeviation > 0 && fixed.meanEdgeDifference > 0, "textured metrics")
check(fixed.diagnose(endpoints, level: 128).reason.contains("Incompatible"), "shape rejection classification")
check(fixed.diagnose(fixed, level: 64).reason.contains("Unsupported"), "unsupported scale")
check(endpoints.diagnose(endpoints, level: 512).reason.contains("Insufficient"), "small common interior")
check(LabGray(width: 513, height: 8, pixels: []) == nil, "reject beyond 512 cap")
for (level, shiftX, shiftY) in [(128,1,-2),(256,4,-3),(512,7,-5)] {
    var rng: UInt32 = 31
    var texture: [UInt8] = []
    for _ in 0..<(level*level) {
        rng = rng &* 1664525 &+ 1013904223
        texture.append(UInt8((rng >> 24) & 255))
    }
    var shifted = [UInt8](repeating: 0, count: level*level)
    for y in 0..<level { for x in 0..<level {
        let xx = x-shiftX, yy = y-shiftY
        if (0..<level).contains(xx) && (0..<level).contains(yy) { shifted[y*level+x] = texture[yy*level+xx] }
    }}
    let a = LabGray(width: level, height: level, pixels: texture)!
    let b = LabGray(width: level, height: level, pixels: shifted)!
    let r = a.diagnose(b, level: level)
    check(r.comparison?.dx == shiftX && r.comparison?.dy == shiftY && r.comparison?.aligned == 0, "known shift at \(level)")
    check(r.evaluations <= 10_000_000 && r.evaluations > 0 && r.samples > 0, "bounded score evaluations")
    check(r.elapsed.isFinite && r.elapsed >= 0, "timing metric")
    print("B18.1A synthetic scale \(level): \(r.evaluations) sample evaluations, \(r.elapsed) seconds; not device benchmark.")
}
var blended = samples
for y in 0..<side { for x in 0..<(side-1) {
    let i = y*side+x
    blended[i] = UInt8((0.6*Double(samples[i])+0.4*Double(samples[i+1])).rounded())
}}
let halfProbe = LabGray(width: side,height: side,pixels: blended)!.diagnose(fixed,level:128)
check(halfProbe.comparison?.dx == 0 && halfProbe.comparison?.dy == 0, "fractional fixture integer baseline")
check(halfProbe.fractional?.dx == 0.5 && halfProbe.fractional?.dy == 0 && (halfProbe.fractional?.mse ?? 1) < (halfProbe.top.first?.mse ?? 0), "exploratory half-pixel probe improves synthetic fractional fixture")
print("B18.1A registration classification and controlled-shift checks passed; physical JPEG performance NOT_TESTED.")
