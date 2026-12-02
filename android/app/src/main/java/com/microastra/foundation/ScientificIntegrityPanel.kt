package com.microastra.foundation

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable fun ScientificIntegrityPanel(store:ObservationStore,source:Observation?){
    var snapshot by remember(source?.id){mutableStateOf<IntegritySnapshot?>(null)}
    var status by remember(source?.id){mutableStateOf("")}
    var request by remember(source?.id){mutableStateOf(0)}
    LaunchedEffect(source?.id,request){
        if(source!=null&&request>0){
            snapshot=null;status="Inspecting stored bytes…"
            val value=withContext(Dispatchers.IO){
                runCatching{store.inspectIntegrity(source.id,source.instrument)}.getOrNull()
            }
            snapshot=value
            status=if(value==null)"Current-byte inspection unavailable." else "Current-byte fingerprint only; no trusted capture-time baseline."
        }
    }
    val colors=LocalBrandColors.current
    StatusChip(ScientificIntegrity.origin(source!=null).label,if(source==null)ChipTone.CAUTION else ChipTone.NEUTRAL)
    Text("Captured, reconstructed, inferred and reference imagery are distinct categories. This viewer does not establish capture authenticity or produce reconstructed, inferred or reference observations.")
    if(source!=null){
        OutlinedButton(onClick={request+=1},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Inspect current original bytes")}
        if(status.isNotEmpty())Text(status,color=colors.secondaryText)
        snapshot?.let{
            Text("${InstrumentFormat.bytes(it.length)} · stored ${InstrumentFormat.date(it.createdMillis)}")
            SectionLabel("SHA-256")
            androidx.compose.foundation.text.selection.SelectionContainer{
                Text(it.sha256,fontFamily=androidx.compose.ui.text.font.FontFamily.Monospace,style=MaterialTheme.typography.bodySmall)
            }
            Text("Stored time is not a verified sensor time.",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
        }
    }
    Text("Resolution, calibration, uncertainty, measurements, supported-detail verification and confidence maps are unavailable. Unresolved regions must not be treated as resolved. Display transforms never alter originals, and inspection keeps no record.",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
}
