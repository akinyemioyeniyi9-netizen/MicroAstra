#if os(iOS)
import SwiftUI
import UIKit
import ImageIO
struct TelescopeWorkspace:View{
    let store:ObservationStore
    @State private var items:[Observation]=[]
    @State private var selected:Observation?
    @State private var thumbnail:UIImage?
    @State private var failure=""
    @State private var display=TelescopeDisplay.initial
    @State private var planning=false
    private func refresh(){
        selected=nil;thumbnail=nil;display = .initial
        do{items=try store.list().filter{$0.instrument == .telescope};failure=""}catch{items=[];failure="Local observations unavailable."}
    }
    private func choose(_ item:Observation){
        selected=item;thumbnail=nil;display = .initial
        if let src=CGImageSourceCreateWithURL(item.url as CFURL,nil),
           let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1024] as CFDictionary),cg.width<=1024,cg.height<=1024{
            thumbnail=UIImage(cgImage:cg)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Terrestrial telescope viewer").font(.title2)
            Text("Never point your eyes or camera at the Sun. Solar observation is excluded. Software warnings do not provide eye or sensor protection.")
            Text("Practice with a synthetic building pattern or view a saved telescope original. No live telescope, validated optical magnification or scientific resolution.")
            Button("Refresh local originals"){refresh()}.frame(minHeight:44)
            Button("Use synthetic practice target"){selected=nil;thumbnail=nil;display = .initial}.frame(minHeight:44)
            if !failure.isEmpty{Text(failure)}
            ForEach(Array(items.enumerated()),id:\.element.id){entry in Button("Local telescope original \(entry.offset+1)"){choose(entry.element)}.frame(minHeight:44)}
            Text(selected==nil ? "SYNTHETIC TARGET — NOT A REAL OBSERVATION":"LOCAL ORIGINAL — DISPLAY ONLY")
            GeometryReader{geo in
                ZStack{
                    if selected==nil{
                        Canvas{context,size in
                            context.fill(Path(CGRect(origin:.zero,size:size)),with:.color(Color(white:0.86)))
                            context.fill(Path(CGRect(x:size.width*0.15,y:size.height*0.25,width:size.width*0.7,height:size.height*0.65)),with:.color(Color(white:0.35)))
                            for row in 0...3{for col in 0...5{
                                let r=CGRect(x:size.width*(0.20+CGFloat(col)*0.105),y:size.height*(0.32+CGFloat(row)*0.13),width:size.width*0.055,height:size.height*0.075)
                                context.fill(Path(r),with:.color(Color(white:0.96)))
                            }}
                        }.accessibilityLabel("Synthetic geometric building pattern, not a real distant observation")
                    }else if let image=thumbnail{
                        Image(uiImage:image).resizable().scaledToFit().accessibilityLabel("Saved telescope original preview")
                    }else{Text("Original cannot be displayed.")}
                }.frame(width:geo.size.width,height:geo.size.height).scaleEffect(display.zoom).offset(x:geo.size.width*CGFloat(display.x),y:geo.size.height*CGFloat(display.y))
            }.frame(height:240).clipped()
            Text("Digital display zoom: \(display.zoom.formatted())× relative to fit. Optical lens magnification is not established.")
            HStack{
                Button("Zoom −"){display=display.zoomBy(-0.25) ?? display}.disabled(display.zoom<=1).frame(minHeight:44)
                Button("Zoom +"){display=display.zoomBy(0.25) ?? display}.disabled(display.zoom>=4).frame(minHeight:44)
            }
            Text("Pan enlarged display (not camera movement)")
            HStack{
                Button("Left"){display=display.pan(0.125,0) ?? display}.disabled(display.x>=TelescopeDisplay.limit(display.zoom)).frame(minHeight:44)
                Button("Right"){display=display.pan(-0.125,0) ?? display}.disabled(display.x<=(-TelescopeDisplay.limit(display.zoom))).frame(minHeight:44)
            }
            HStack{
                Button("Up"){display=display.pan(0,0.125) ?? display}.disabled(display.y>=TelescopeDisplay.limit(display.zoom)).frame(minHeight:44)
                Button("Down"){display=display.pan(0,-0.125) ?? display}.disabled(display.y<=(-TelescopeDisplay.limit(display.zoom))).frame(minHeight:44)
            }
            Button("Reset display"){display = .initial}.frame(minHeight:44)
            ScientificIntegrityPanel(store:store,source:selected).id(selected?.id)
            Text("Display changes are temporary; no original files are modified. Digital zoom cannot establish additional optical detail.")
            Text("For future terrestrial tests: use a stationary distant object in diffuse daylight, keep away from the Sun, respect privacy and use a stable support if already available. No stabilisation performance is established.")
            Toggle("I am planning only safe, non-solar terrestrial observations.",isOn:$planning)
            if TelescopeSafety.eligibleForPlanning(.terrestrial,planning){
                Text("Offline lens, manual focus and exposure planning. Reported capabilities are not validated; focus values are not measured distances.")
                AdvancedControlsView()
            }
            AstronomyPlanningPanel()
            Text("Live lens switching, manual distant focus, exposure execution, stabilisation and capture are restricted.")
            Button("Live telescope restricted"){}.disabled(!TelescopeSafety.liveAvailable).frame(minHeight:44)
        }.onAppear{refresh()}
    }
}
#endif
