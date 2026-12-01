package com.microastra.foundation

import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

@Composable fun TelescopeWorkspace(store:ObservationStore){
    var items by remember{mutableStateOf(emptyList<Observation>())}
    var selected by remember{mutableStateOf<Observation?>(null)}
    var failure by remember{mutableStateOf("")}
    var display by remember{mutableStateOf(TelescopeDisplay())}
    var planning by remember{mutableStateOf(false)}
    fun refresh(){
        selected=null;display=TelescopeDisplay()
        runCatching{store.list().filter{it.instrument==Instrument.Telescope}}
            .onSuccess{items=it;failure=""}.onFailure{items=emptyList();failure="Local observations unavailable."}
    }
    LaunchedEffect(Unit){refresh()}
    Text("Terrestrial telescope viewer",style=MaterialTheme.typography.titleLarge)
    Text("Never point your eyes or camera at the Sun. Solar observation is excluded. Software warnings do not provide eye or sensor protection.")
    Text("Practice with a synthetic building pattern or view a saved telescope original. No live telescope, validated optical magnification or scientific resolution.")
    OutlinedButton(onClick={refresh()},modifier=Modifier.heightIn(min=48.dp)){Text("Refresh local originals")}
    OutlinedButton(onClick={selected=null;display=TelescopeDisplay()},modifier=Modifier.heightIn(min=48.dp)){Text("Use synthetic practice target")}
    if(failure.isNotEmpty())Text(failure)
    items.forEachIndexed{index,item->
        OutlinedButton(onClick={selected=item;display=TelescopeDisplay()},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Local telescope original ${index+1}")}
    }
    val current=selected
    val bitmap=remember(current?.id){current?.let{item->runCatching{
        val bounds=BitmapFactory.Options().apply{inJustDecodeBounds=true}
        BitmapFactory.decodeFile(item.file.path,bounds)
        require(bounds.outWidth>0&&bounds.outHeight>0)
        var sample=1
        while(maxOf(bounds.outWidth,bounds.outHeight)/sample>1024)sample*=2
        BitmapFactory.decodeFile(item.file.path,BitmapFactory.Options().apply{inSampleSize=sample})?.takeIf{it.width<=1024&&it.height<=1024}
    }.getOrNull()}}
    Text(if(current==null)"SYNTHETIC TARGET — NOT A REAL OBSERVATION" else "LOCAL ORIGINAL — DISPLAY ONLY")
    val transform=Modifier.fillMaxSize().graphicsLayer{scaleX=display.zoom;scaleY=display.zoom;translationX=size.width*display.x;translationY=size.height*display.y}
    Box(Modifier.fillMaxWidth().height(240.dp).clipToBounds(),contentAlignment=Alignment.Center){
        if(current==null)Canvas(transform.semantics{contentDescription="Synthetic geometric building pattern, not a real distant observation"}){
            drawRect(Color(0xFFD9DCE2))
            drawRect(Color(0xFF555B66),Offset(size.width*0.15f,size.height*0.25f),Size(size.width*0.7f,size.height*0.65f))
            for(row in 0..3)for(col in 0..5)drawRect(Color(0xFFF4F4F2),Offset(size.width*(0.20f+col*0.105f),size.height*(0.32f+row*0.13f)),Size(size.width*0.055f,size.height*0.075f))
        }else if(bitmap!=null)Image(bitmap.asImageBitmap(),contentDescription="Saved telescope original preview",modifier=transform,contentScale=ContentScale.Fit)
        else Text("Original cannot be displayed.")
    }
    Text("Digital display zoom: ${display.zoom}× relative to fit. Optical lens magnification is not established.")
    Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
        OutlinedButton(onClick={display=display.zoomBy(-0.25f)},enabled=display.zoom>1f,modifier=Modifier.heightIn(min=48.dp)){Text("Zoom −")}
        OutlinedButton(onClick={display=display.zoomBy(0.25f)},enabled=display.zoom<4f,modifier=Modifier.heightIn(min=48.dp)){Text("Zoom +")}
    }
    Text("Pan enlarged display (not camera movement)")
    Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
        OutlinedButton(onClick={display=display.pan(0.125f,0f)},enabled=display.x<TelescopeDisplay.limit(display.zoom),modifier=Modifier.heightIn(min=48.dp)){Text("Left")}
        OutlinedButton(onClick={display=display.pan(-0.125f,0f)},enabled=display.x>-TelescopeDisplay.limit(display.zoom),modifier=Modifier.heightIn(min=48.dp)){Text("Right")}
    }
    Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
        OutlinedButton(onClick={display=display.pan(0f,0.125f)},enabled=display.y<TelescopeDisplay.limit(display.zoom),modifier=Modifier.heightIn(min=48.dp)){Text("Up")}
        OutlinedButton(onClick={display=display.pan(0f,-0.125f)},enabled=display.y>-TelescopeDisplay.limit(display.zoom),modifier=Modifier.heightIn(min=48.dp)){Text("Down")}
    }
    OutlinedButton(onClick={display=TelescopeDisplay()},modifier=Modifier.heightIn(min=48.dp)){Text("Reset display")}
    ScientificIntegrityPanel(store,current)
    Text("Display changes are temporary; no original files are modified. Digital zoom cannot establish additional optical detail.")
    Text("For future terrestrial tests: use a stationary distant object in diffuse daylight, keep away from the Sun, respect privacy and use a stable support if already available. No stabilisation performance is established.")
    Row(verticalAlignment=Alignment.CenterVertically){
        Checkbox(checked=planning,onCheckedChange={planning=it})
        Text("I am planning only safe, non-solar terrestrial observations.")
    }
    if(TelescopeSafety.eligibleForPlanning(TelescopeTarget.TERRESTRIAL,planning)){
        Text("Offline lens, manual focus and exposure planning. Reported capabilities are not validated; focus values are not measured distances.")
        AdvancedControlsView()
    }
    AstronomyPlanningPanel()
    Text("Live lens switching, manual distant focus, exposure execution, stabilisation and capture are restricted.")
    Button(onClick={},enabled=TelescopeSafety.liveAvailable(),modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Live telescope restricted")}
}
