package com.microastra.foundation

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

@Composable fun AdvancedMicroscopyPanel(sourceId:String?,sourceAvailable:Boolean){
    var note by remember(sourceId,sourceAvailable){mutableStateOf("")}
    var selected by remember{mutableStateOf(MicroscopyOperation.FOCUS_STACK)}
    var evidence by remember(sourceId,sourceAvailable){mutableStateOf(MicroscopyEvidence())}
    val colors=LocalBrandColors.current
    Text("Research readiness only. Focus stacking, reconstruction, correction, calibrated measurements, cell counting and 3D analysis are not available.",color=colors.secondaryText)
    Text(if(sourceId==null)"Practice note — synthetic pattern, not a specimen." else if(sourceAvailable)"Observation note — user-entered, unverified." else "Original unavailable — notes disabled.")
    OutlinedTextField(value=note,onValueChange={note=MicroscopyNote.bounded(it)},enabled=sourceId==null||sourceAvailable,label={Text("Temporary observation note")},modifier=Modifier.fillMaxWidth(),maxLines=4)
    Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically){
        Text("Temporary; cleared on source change. Not a measurement or identification.",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText,modifier=Modifier.weight(1f))
        Text("${note.length}/500",fontFamily=androidx.compose.ui.text.font.FontFamily.Monospace,style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
        TextButton(onClick={note=""},modifier=Modifier.heightIn(min=48.dp)){Text("Clear")}
    }
    SectionLabel("Evidence checklist · self-reported")
    val fields=listOf("Original capture provenance","Capture geometry","Focus evidence","Known-scale reference","Uncertainty evidence","Resolved structure evidence","Multiple views or focus-plane evidence")
    val values=listOf(evidence.original,evidence.geometry,evidence.focus,evidence.scaleReference,evidence.uncertainty,evidence.resolvedStructures,evidence.multipleViews)
    fields.forEachIndexed{i,label->
        Row{
            Checkbox(checked=values[i]==EvidenceState.PRESENT_UNVERIFIED,enabled=sourceId!=null&&sourceAvailable,onCheckedChange={checked->
                val v=if(checked)EvidenceState.PRESENT_UNVERIFIED else EvidenceState.NOT_AVAILABLE
                evidence=when(i){0->evidence.copy(original=v);1->evidence.copy(geometry=v);2->evidence.copy(focus=v);3->evidence.copy(scaleReference=v);4->evidence.copy(uncertainty=v);5->evidence.copy(resolvedStructures=v);else->evidence.copy(multipleViews=v)}
            })
            Text(label,modifier=Modifier.padding(top=12.dp))
        }
    }
    SectionLabel("Research operation")
    OptionMenu(MicroscopyOperation.entries.map{it to it.name.lowercase().replace('_',' ').replaceFirstChar{c->c.uppercase()}},selected){selected=it}
    val missing=MicroscopyReadiness.missing(selected,evidence)
    Text(if(missing.isEmpty())"All planning items marked present, but none verified." else "Missing planning evidence: "+missing.joinToString("; "))
    Text("Restricted — only validated calibration at matching geometry and focus and sufficiently resolved structures could support physical measurements or counts. Display zoom does not qualify.")
    OutlinedButton(onClick={},enabled=MicroscopyReadiness.available(selected),modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Run analysis (restricted)")}
}
