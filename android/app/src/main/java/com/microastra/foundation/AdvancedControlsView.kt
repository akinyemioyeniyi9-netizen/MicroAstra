package com.microastra.foundation

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp

@Composable fun AdvancedControlsView(){
    val context=LocalContext.current
    var report by remember{mutableStateOf<DeviceReport?>(null)}
    var selected by remember{mutableStateOf<String?>(null)}
    var preferRaw by remember{mutableStateOf(false)}
    var burst by remember{mutableStateOf("1")}
    var focus by remember{mutableStateOf("")}
    var iso by remember{mutableStateOf("")}
    var exposure by remember{mutableStateOf("")}
    Text("Advanced capture planning",style=MaterialTheme.typography.titleLarge)
    Text("Read-only device inventory. No camera session, sensor sampling or scientific capture is activated. Reported support is not tested support.")
    OutlinedButton(onClick={
        val r=DeviceCapabilities.inspect(context); report=r; selected=r.cameras.firstOrNull()?.id
        focus="";iso="";exposure="";burst="1";preferRaw=false
    },modifier=Modifier.heightIn(min=48.dp)){Text("Inspect device capabilities")}
    report?.let{r->
        Text("Accelerometer: ${r.accelerometer.name}; gyroscope: ${r.gyroscope.name}")
        r.issues.forEach{Text(it)}
        if(r.cameras.isEmpty())Text("No rear camera capabilities available.")
        r.cameras.forEach{p->
            OutlinedButton(onClick={selected=p.id;focus="";iso="";exposure="";burst="1";preferRaw=false},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){
                Text((if(selected==p.id)"Selected: " else "")+p.label)
            }
        }
        r.cameras.firstOrNull{it.id==selected}?.let{p->
            Text("Original JPEG: ${p.jpeg.name}; RAW: ${p.raw.name}; burst: ${p.burst.name}")
            Text("Reported focal lengths (mm): "+p.focalLengthsMm.joinToString().ifEmpty{"unknown"})
            Row{Checkbox(checked=preferRaw,onCheckedChange={preferRaw=it});Text("Prefer RAW where confirmed",Modifier.padding(top=12.dp))}
            OutlinedTextField(burst,{burst=it},label={Text("Requested frames (1–8)")},singleLine=true)
            p.focus?.let{Text("Focus range ${it.min} to ${it.max} ${p.focusUnit}");OutlinedTextField(focus,{focus=it},label={Text("Manual focus, blank for auto")},singleLine=true)}
            p.iso?.let{Text("ISO ${it.min} to ${it.max}");OutlinedTextField(iso,{iso=it},label={Text("Manual ISO, blank for auto")},singleLine=true)}
            p.exposureNs?.let{Text("Exposure ${it.min} to ${it.max} ns");OutlinedTextField(exposure,{exposure=it},label={Text("Exposure ns, blank for auto")},singleLine=true)}
            val count=burst.toIntOrNull()
            val invalid=count==null||listOf(focus,iso,exposure).any{it.isNotBlank()&&it.toDoubleOrNull()==null}
            if(invalid)Text("Enter valid numeric values.")
            else{
                val result=AdvancedCapturePlan.review(p,CaptureRequestPlan(p.id,preferRaw,count!!,focus.toDoubleOrNull(),iso.toDoubleOrNull(),exposure.toDoubleOrNull()))
                Text(if(result.valid)"Plan structurally valid; not approved for capture." else "Plan requires correction.")
                Text("Proposed original format: "+(result.format?.name?:"unavailable"))
                (result.issues+result.notes).forEach{Text(it)}
            }
            Button(onClick={},enabled=false,modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Advanced capture restricted")}
        }
    }
}
