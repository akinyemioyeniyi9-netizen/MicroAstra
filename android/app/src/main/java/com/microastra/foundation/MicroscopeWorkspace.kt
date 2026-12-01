package com.microastra.foundation

import android.graphics.BitmapFactory
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.Alignment

@Composable fun MicroscopeWorkspace(store:ObservationStore) {
    var items by remember{mutableStateOf(emptyList<Observation>())}
    var selected by remember{mutableStateOf<Observation?>(null)}
    var failure by remember{mutableStateOf("")}
    var settings by remember{mutableStateOf(MicroscopeDisplay())}
    fun refresh(){
        runCatching{store.list().filter{it.instrument==Instrument.Microscope}}.onSuccess{items=it;selected=null;failure="";settings=MicroscopeDisplay()}.onFailure{items=emptyList();selected=null;failure="Local observations unavailable."}
    }
    LaunchedEffect(Unit){refresh()}
    Text("Microscope observation viewer",style=MaterialTheme.typography.titleLarge)
    Text("Practice with a synthetic pattern or view an existing local microscope photo. Display zoom and contrast do not improve optical resolution. No measurements or identification.")
    OutlinedButton(onClick={refresh()},modifier=Modifier.heightIn(min=48.dp)){Text("Refresh local originals")}
    OutlinedButton(onClick={selected=null;settings=MicroscopeDisplay()},modifier=Modifier.heightIn(min=48.dp)){Text("Use synthetic practice pattern")}
    if(failure.isNotEmpty())Text(failure)
    items.forEachIndexed{index,item->
        OutlinedButton(onClick={selected=item;settings=MicroscopeDisplay()},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Local microscope original ${index+1}")}
    }
    val current=selected
    Text(if(current==null)"SYNTHETIC PATTERN — NOT A SPECIMEN" else "LOCAL ORIGINAL — DISPLAY ONLY")
    val bitmap=remember(current?.id){
        current?.let{runCatching{
            val bounds=BitmapFactory.Options().apply{inJustDecodeBounds=true}
            BitmapFactory.decodeFile(it.file.path,bounds)
            require(bounds.outWidth>0&&bounds.outHeight>0)
            var sample=1
            while(maxOf(bounds.outWidth,bounds.outHeight)/sample>1024)sample*=2
            BitmapFactory.decodeFile(it.file.path,BitmapFactory.Options().apply{inSampleSize=sample})
        }.getOrNull()}
    }
    val contrast=settings.contrast
    val offset=128f*(1f-contrast)
    val matrix=ColorMatrix(floatArrayOf(contrast,0f,0f,0f,offset,0f,contrast,0f,0f,offset,0f,0f,contrast,0f,offset,0f,0f,0f,1f,0f))
    Box(Modifier.fillMaxWidth().height(240.dp).clipToBounds(),contentAlignment=Alignment.Center){
        if(current==null){
            Canvas(Modifier.fillMaxSize().graphicsLayer{scaleX=settings.zoom;scaleY=settings.zoom}.semantics{contentDescription="Synthetic black and gray line pattern, not a microscopic specimen"}){
                fun tone(v:Float)=Color(((v-0.5f)*contrast+0.5f).coerceIn(0f,1f),((v-0.5f)*contrast+0.5f).coerceIn(0f,1f),((v-0.5f)*contrast+0.5f).coerceIn(0f,1f))
                drawRect(tone(0.85f))
                for(i in 1..15){val x=size.width*i/16f;drawLine(tone(0.15f),Offset(x,0f),Offset(x,size.height),strokeWidth=2f)}
                for(i in 1..7){val y=size.height*i/8f;drawLine(tone(0.4f),Offset(0f,y),Offset(size.width,y),strokeWidth=1f)}
            }
        }else if(bitmap!=null) Image(bitmap.asImageBitmap(),contentDescription="Local microscope original, display preview",modifier=Modifier.fillMaxSize().graphicsLayer{scaleX=settings.zoom;scaleY=settings.zoom},contentScale=ContentScale.Fit,colorFilter=ColorFilter.colorMatrix(matrix))
        else Text("Original cannot be displayed.")
    }
    Text("Display zoom: ${settings.zoom}× relative to fit")
    Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
        OutlinedButton(onClick={settings=settings.zoomBy(-0.25f)},enabled=settings.zoom>1f,modifier=Modifier.heightIn(min=48.dp)){Text("Zoom −")}
        OutlinedButton(onClick={settings=settings.zoomBy(0.25f)},enabled=settings.zoom<4f,modifier=Modifier.heightIn(min=48.dp)){Text("Zoom +")}
    }
    Text("Display contrast: ${(settings.contrast*100).toInt()}%")
    Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
        OutlinedButton(onClick={settings=settings.contrastBy(-0.125f)},enabled=settings.contrast>0.75f,modifier=Modifier.heightIn(min=48.dp)){Text("Contrast −")}
        OutlinedButton(onClick={settings=settings.contrastBy(0.125f)},enabled=settings.contrast<1.25f,modifier=Modifier.heightIn(min=48.dp)){Text("Contrast +")}
    }
    OutlinedButton(onClick={settings=MicroscopeDisplay()},modifier=Modifier.heightIn(min=48.dp)){Text("Reset display")}
    ScientificIntegrityPanel(store,current)
    Text("Display changes are temporary. Original files are not modified or exported.")
    AdvancedMicroscopyPanel(current?.id,bitmap!=null)
    Text("Live coarse/fine focus, illumination, capture and video recording are restricted pending native hardware and safety validation.")
    Text("Observation preparation: choose a stationary fibre on a clean flat surface or observe a small insect without trapping, harming or disturbing it. Use diffuse ambient light. Do not use lasers, the Sun or intense lights. No optical performance is asserted.")
}
