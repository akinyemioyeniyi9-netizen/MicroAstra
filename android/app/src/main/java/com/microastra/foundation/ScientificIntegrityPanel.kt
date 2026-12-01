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
    Text("Scientific integrity",style=MaterialTheme.typography.titleMedium)
    Text(ScientificIntegrity.origin(source!=null).label)
    Text("Captured, reconstructed, inferred and external reference imagery are distinct categories. This viewer does not establish capture authenticity or produce reconstructed, inferred or reference observations.")
    if(source!=null){
        OutlinedButton(onClick={request+=1},modifier=Modifier.heightIn(min=48.dp)){Text("Inspect current original bytes")}
        if(status.isNotEmpty())Text(status)
        snapshot?.let{
            Text("Stored byte count: ${it.length}")
            Text("SHA-256: ${it.sha256}")
            Text("Stored timestamp (epoch ms): ${it.createdMillis}; not a verified sensor time.")
        }
    }
    Text("Resolution, calibration, uncertainty, measurements, supported-detail verification and confidence maps are unavailable. Unresolved regions must not be treated as resolved.")
    Text("Display-only transforms do not alter originals. Inspection creates no persistent fingerprint or audit record. Original deletion remains available.")
}
