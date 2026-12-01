import Foundation
struct TelescopeDisplay:Equatable {
    let zoom:Double;let x:Double;let y:Double
    init?(zoom:Double=1,x:Double=0,y:Double=0){
        guard zoom.isFinite,(1...4).contains(zoom),x.isFinite,y.isFinite,abs(x)<=Self.limit(zoom),abs(y)<=Self.limit(zoom) else{return nil}
        self.zoom=zoom;self.x=x;self.y=y
    }
    static let initial=TelescopeDisplay()!
    static func limit(_ zoom:Double)->Double{(zoom-1)/2}
    func zoomBy(_ delta:Double)->TelescopeDisplay?{
        guard delta.isFinite else{return nil}
        let z=min(4,max(1,zoom+delta)),b=Self.limit(z)
        return TelescopeDisplay(zoom:z,x:min(b,max(-b,x)),y:min(b,max(-b,y)))
    }
    func pan(_ dx:Double,_ dy:Double)->TelescopeDisplay?{
        guard dx.isFinite,dy.isFinite else{return nil}
        let b=Self.limit(zoom)
        return TelescopeDisplay(zoom:zoom,x:min(b,max(-b,x+dx)),y:min(b,max(-b,y+dy)))
    }
}
enum TelescopeTarget:CaseIterable{case terrestrial,solar,unknown}
enum TelescopeSafety{
    static func eligibleForPlanning(_ target:TelescopeTarget,_ acknowledged:Bool)->Bool{target == .terrestrial && acknowledged}
    static let liveAvailable=false
}
