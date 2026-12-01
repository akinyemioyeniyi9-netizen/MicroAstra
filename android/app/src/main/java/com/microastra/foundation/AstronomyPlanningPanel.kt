package com.microastra.foundation

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

@Composable fun AstronomyPlanningPanel(){
    var plan by remember{mutableStateOf(AstronomyPlan())}
    var operation by remember{mutableStateOf(AstronomyOperation.NIGHT_CAPTURE)}
    Text("Advanced astronomy research planner",style=MaterialTheme.typography.titleLarge)
    Text("Offline planning only. No sky map, coordinates, object identification, image processing or live capture. Never observe the Sun; software warnings do not provide physical protection.")
    Text("Choose a research target (not an identified object):")
    AstronomyTarget.entries.forEach{target->
        OutlinedButton(onClick={plan=AstronomyPlan(target=target)},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text((if(plan.target==target)"Selected: " else "")+target.label)}
    }
    Text(plan.limitations())
    if(plan.target!=AstronomyTarget.SOLAR&&plan.target!=AstronomyTarget.UNKNOWN){
        Row{
            Checkbox(checked=plan.acknowledged,onCheckedChange={plan=plan.copy(acknowledged=it)})
            Text("I am planning only safe non-solar observations.",modifier=Modifier.padding(top=12.dp))
        }
    }
    if(plan.eligibleForPlanning()){
        Text("Proposed research exposure count: ${plan.frames} (not a supported camera capability)")
        Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
            OutlinedButton(onClick={plan=plan.copy(frames=plan.frames-1)},enabled=plan.frames>1,modifier=Modifier.heightIn(min=48.dp)){Text("Fewer")}
            OutlinedButton(onClick={plan=plan.copy(frames=plan.frames+1)},enabled=plan.frames<AdvancedCapturePlan.MAX_RESEARCH_FRAMES,modifier=Modifier.heightIn(min=48.dp)){Text("More")}
        }
        Text("Research operation:")
        AstronomyOperation.entries.forEach{op->
            OutlinedButton(onClick={operation=op},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text((if(operation==op)"Selected: " else "")+op.label)}
        }
        Text("Evidence required (not verified):")
        AstronomyReadiness.requirements(operation).forEach{Text("• "+it)}
        Text("Computational tracking means image-domain research, not motorised pointing. No angular measurements without validated camera geometry and orientation.")
        Button(onClick={},enabled=AstronomyReadiness.available(operation),modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Run astronomy operation (restricted)")}
    }else Text("Non-solar planning acknowledgement and a permitted target are required.")
    OutlinedButton(onClick={plan=AstronomyPlan();operation=AstronomyOperation.NIGHT_CAPTURE},modifier=Modifier.heightIn(min=48.dp)){Text("Reset astronomy plan")}
    Text("Temporary plan only. No location, sensor readings, coordinates, original images or observations collected or saved by this planner.")
}
