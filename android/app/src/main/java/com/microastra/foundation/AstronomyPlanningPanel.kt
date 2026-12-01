package com.microastra.foundation

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

@Composable fun AstronomyPlanningPanel(){
    var plan by remember{mutableStateOf(AstronomyPlan())}
    var operation by remember{mutableStateOf(AstronomyOperation.NIGHT_CAPTURE)}
    val colors=LocalBrandColors.current
    Text("Offline planning only. No sky map, coordinates, object identification, image processing or live capture.",color=colors.secondaryText)
    SectionLabel("Research target · not an identified object")
    OptionMenu(AstronomyTarget.entries.map{it to it.label},plan.target){plan=AstronomyPlan(target=it)}
    Text(plan.limitations(),color=colors.secondaryText)
    if(plan.target!=AstronomyTarget.SOLAR&&plan.target!=AstronomyTarget.UNKNOWN){
        Row{
            Checkbox(checked=plan.acknowledged,onCheckedChange={plan=plan.copy(acknowledged=it)})
            Text("I am planning only safe non-solar observations.",modifier=Modifier.padding(top=12.dp))
        }
    }
    if(plan.eligibleForPlanning()){
        Row(verticalAlignment=androidx.compose.ui.Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
            Column(Modifier.weight(1f)){
                Text("Research exposures: ${plan.frames}")
                Text("Planning value, not a supported camera capability",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
            }
            RoundIconButton(Glyph.DOWN,"Fewer exposures",plan.frames>1){plan=plan.copy(frames=plan.frames-1)}
            RoundIconButton(Glyph.UP,"More exposures",plan.frames<AdvancedCapturePlan.MAX_RESEARCH_FRAMES){plan=plan.copy(frames=plan.frames+1)}
        }
        SectionLabel("Research operation")
        OptionMenu(AstronomyOperation.entries.map{it to it.label},operation){operation=it}
        SectionLabel("Evidence required · not verified")
        AstronomyReadiness.requirements(operation).forEach{Text("• "+it)}
        Text("Computational tracking means image-domain research, not motorised pointing. No angular measurements without validated camera geometry and orientation.")
        OutlinedButton(onClick={},enabled=AstronomyReadiness.available(operation),modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Run astronomy operation (restricted)")}
    }else Text("Non-solar planning acknowledgement and a permitted target are required.")
    OutlinedButton(onClick={plan=AstronomyPlan();operation=AstronomyOperation.NIGHT_CAPTURE},modifier=Modifier.heightIn(min=48.dp)){Text("Reset astronomy plan")}
    Text("Temporary plan only. No location, sensor readings, coordinates, original images or observations collected or saved.",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
}
