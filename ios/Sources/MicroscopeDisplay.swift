import Foundation
struct MicroscopeDisplay:Equatable {
    let zoom:Double;let contrast:Double
    init?(zoom:Double=1,contrast:Double=1){
        guard zoom.isFinite,contrast.isFinite,(1...4).contains(zoom),(0.75...1.25).contains(contrast) else{return nil}
        self.zoom=zoom;self.contrast=contrast
    }
    static let initial=MicroscopeDisplay()!
    func zoomBy(_ delta:Double)->MicroscopeDisplay?{
        guard delta.isFinite else{return nil}
        return MicroscopeDisplay(zoom:min(4,max(1,zoom+delta)),contrast:contrast)
    }
    func contrastBy(_ delta:Double)->MicroscopeDisplay?{
        guard delta.isFinite else{return nil}
        return MicroscopeDisplay(zoom:zoom,contrast:min(1.25,max(0.75,contrast+delta)))
    }
}
