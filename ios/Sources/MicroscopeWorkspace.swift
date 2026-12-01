#if os(iOS)
import SwiftUI
import UIKit
import ImageIO
struct MicroscopeWorkspace:View {
    let store:ObservationStore
    @State private var items:[Observation]=[]
    @State private var selected:Observation?
    @State private var thumbnail:UIImage?
    @State private var failure=""
    @State private var settings=MicroscopeDisplay.initial
    private func refresh(){
        selected=nil;thumbnail=nil;settings = .initial
        do{items=try store.list().filter{$0.instrument == .microscope};failure=""}catch{items=[];failure="Local observations unavailable."}
    }
    private func choose(_ item:Observation){
        selected=item;settings = .initial;thumbnail=nil
        if let src=CGImageSourceCreateWithURL(item.url as CFURL,nil),
           let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1024] as CFDictionary){
            thumbnail=UIImage(cgImage:cg)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Microscope observation viewer").font(.title2)
            Text("Practice with a synthetic pattern or view an existing local microscope photo. Display zoom and contrast do not improve optical resolution. No measurements or identification.")
            Button("Refresh local originals"){refresh()}.frame(minHeight:44)
            Button("Use synthetic practice pattern"){selected=nil;thumbnail=nil;settings = .initial}.frame(minHeight:44)
            if !failure.isEmpty{Text(failure)}
            ForEach(Array(items.enumerated()),id:\.element.id){entry in
                Button("Local microscope original \(entry.offset+1)"){choose(entry.element)}.frame(minHeight:44)
            }
            Text(selected == nil ? "SYNTHETIC PATTERN — NOT A SPECIMEN":"LOCAL ORIGINAL — DISPLAY ONLY")
            ZStack{
                if selected == nil{
                    Canvas{context,size in
                        context.fill(Path(CGRect(origin:.zero,size:size)),with:.color(Color(white:0.85)))
                        for i in 1...15{var p=Path();let x=size.width*CGFloat(i)/16;p.move(to:CGPoint(x:x,y:0));p.addLine(to:CGPoint(x:x,y:size.height));context.stroke(p,with:.color(Color(white:0.15)),lineWidth:2)}
                        for i in 1...7{var p=Path();let y=size.height*CGFloat(i)/8;p.move(to:CGPoint(x:0,y:y));p.addLine(to:CGPoint(x:size.width,y:y));context.stroke(p,with:.color(Color(white:0.4)),lineWidth:1)}
                    }.contrast(settings.contrast).scaleEffect(settings.zoom).accessibilityLabel("Synthetic black and gray line pattern, not a microscopic specimen")
                }else if let image=thumbnail{
                    Image(uiImage:image).resizable().scaledToFit().contrast(settings.contrast).scaleEffect(settings.zoom).accessibilityLabel("Local microscope original, display preview")
                }else{Text("Original cannot be displayed.")}
            }.frame(height:240).clipped()
            Text("Display zoom: \(settings.zoom.formatted())× relative to fit")
            HStack{
                Button("Zoom −"){settings=settings.zoomBy(-0.25) ?? settings}.disabled(settings.zoom<=1).frame(minHeight:44)
                Button("Zoom +"){settings=settings.zoomBy(0.25) ?? settings}.disabled(settings.zoom>=4).frame(minHeight:44)
            }
            Text("Display contrast: \(Int(settings.contrast*100))%")
            HStack{
                Button("Contrast −"){settings=settings.contrastBy(-0.125) ?? settings}.disabled(settings.contrast<=0.75).frame(minHeight:44)
                Button("Contrast +"){settings=settings.contrastBy(0.125) ?? settings}.disabled(settings.contrast>=1.25).frame(minHeight:44)
            }
            Button("Reset display"){settings = .initial}.frame(minHeight:44)
            ScientificIntegrityPanel(store:store,source:selected).id(selected?.id)
            Text("Display changes are temporary. Original files are not modified or exported.")
            AdvancedMicroscopyPanel(sourceId:selected?.id,sourceAvailable:thumbnail != nil)
            Text("Live coarse/fine focus, illumination, capture and video recording are restricted pending native hardware and safety validation.")
            Text("Observation preparation: choose a stationary fibre on a clean flat surface or observe a small insect without trapping, harming or disturbing it. Use diffuse ambient light. Do not use lasers, the Sun or intense lights. No optical performance is asserted.")
        }.onAppear{refresh()}
    }
}
#endif
