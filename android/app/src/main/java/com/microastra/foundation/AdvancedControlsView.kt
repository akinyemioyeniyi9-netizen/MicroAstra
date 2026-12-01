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
    val colors=LocalBrandColors.current
    Text("Read-only device inventory. No camera session, sensor sampling or scientific capture is activated. Reported support is not tested support.",color=colors.secondaryText)
    OutlinedButton(onClick={
        val r=DeviceCapabilities.inspect(context); report=r; selected=r.cameras.firstOrNull()?.id
        focus="";iso="";exposure="";burst="1";preferRaw=false
    },modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Inspect device capabilities")}
    report?.let{r->
        Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
            StatusChip("Accelerometer ${r.accelerometer.name.lowercase().replace('_',' ')}")
            StatusChip("Gyroscope ${r.gyroscope.name.lowercase().replace('_',' ')}")
        }
        r.issues.forEach{Text(it)}
        if(r.cameras.isEmpty())Text("No rear camera capabilities available.")
        if(r.cameras.isNotEmpty())InstrumentSegments(r.cameras.map{it.id to it.label},selected?:r.cameras[0].id,colors.micro){selected=it;focus="";iso="";exposure="";burst="1";preferRaw=false}
        r.cameras.firstOrNull{it.id==selected}?.let{p->
            Text("JPEG ${p.jpeg.name.lowercase()} · RAW ${p.raw.name.lowercase()} · burst ${p.burst.name.lowercase()}",color=colors.secondaryText)
            Text("Reported focal lengths: "+p.focalLengthsMm.joinToString{InstrumentFormat.significant(it.toDouble())+" mm"}.ifEmpty{"unknown"},color=colors.secondaryText)
            Row(Modifier.fillMaxWidth().heightIn(min=48.dp),verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){Text("Prefer RAW where confirmed",Modifier.weight(1f));Switch(checked=preferRaw,onCheckedChange={preferRaw=it})}
            OutlinedTextField(burst,{burst=it},label={Text("Requested frames (1–8)")},singleLine=true)
            p.focus?.let{Text("Focus ${InstrumentFormat.significant(it.min)} to ${InstrumentFormat.significant(it.max)} · ${p.focusUnit}",color=colors.secondaryText);OutlinedTextField(focus,{focus=it},label={Text("Manual focus, blank for auto")},singleLine=true)}
            p.iso?.let{Text("${InstrumentFormat.iso(it.min)} to ${Math.round(it.max)}",color=colors.secondaryText);OutlinedTextField(iso,{iso=it},label={Text("Manual ISO, blank for auto")},singleLine=true)}
            p.exposureNs?.let{Text("Exposure ${InstrumentFormat.exposure(it.min)} to ${InstrumentFormat.exposure(it.max)}",color=colors.secondaryText);OutlinedTextField(exposure,{exposure=it},label={Text("Exposure ns, blank for auto")},singleLine=true)}
            val count=burst.toIntOrNull()
            val invalid=count==null||listOf(focus,iso,exposure).any{it.isNotBlank()&&it.toDoubleOrNull()==null}
            if(invalid)Text("Enter valid numeric values.")
            else{
                val result=AdvancedCapturePlan.review(p,CaptureRequestPlan(p.id,preferRaw,count!!,focus.toDoubleOrNull(),iso.toDoubleOrNull(),exposure.toDoubleOrNull()))
                Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                    StatusChip(if(result.valid)"Structurally valid" else "Needs correction",if(result.valid)ChipTone.MICRO else ChipTone.CAUTION)
                    StatusChip("Format "+(result.format?.name?:"unavailable"))
                }
                if(result.valid)Text("Not approved for capture.",color=colors.secondaryText)
                (result.issues+result.notes).forEach{Text("• "+it)}
            }
            OutlinedButton(onClick={},enabled=false,modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Advanced capture restricted")}
        }
    }
}
