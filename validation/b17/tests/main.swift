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
print("Camera lab pure policy checks passed; hardware untested.")
