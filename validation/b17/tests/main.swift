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
