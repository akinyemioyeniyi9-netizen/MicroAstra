package com.microastra.foundation

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import android.graphics.BitmapFactory
import android.graphics.SurfaceTexture
import android.view.TextureView
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.material3.ripple
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.layout.ContentScale
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.util.Date

class MainActivity : ComponentActivity() {
    private var foreground by mutableStateOf(false)
    override fun onStart(){super.onStart();foreground=true}
    override fun onStop(){foreground=false;super.onStop()}
    override fun onCreate(savedInstanceState:Bundle?){
        // Hand over from the system splash (Theme.MicroAstra.Launch) to the app theme before drawing.
        setTheme(R.style.Theme_MicroAstra)
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val store=ObservationStore(File(filesDir,"observations"))
        // Debug-only hook so CI can capture each screen for visual evidence; ignored in release builds.
        val requestedRoute=if(BuildConfig.DEBUG) intent?.getStringExtra("microastra.previewRoute") else null
        val previewSkipLaunch=BuildConfig.DEBUG&&intent?.getBooleanExtra("microastra.skipLaunch",false)==true
        // Debug-only: render the camera layout with a labelled placeholder; never opens a camera.
        PreviewHooks.cameraLayout=BuildConfig.DEBUG&&intent?.getBooleanExtra("microastra.cameraLayoutPreview",false)==true
        // Debug-only flow stages for screenshots: Sun check (Telescope), camera layout and a synthetic engine result.
        PreviewHooks.stage=requestedRoute?.takeIf{it in setOf("SunSafety","Camera","Result")}
        val previewRoute=when(requestedRoute){"SunSafety"->"Telescope";"Camera","Result"->"Microscope";else->requestedRoute}
        setContent {
            MicroAstraTheme{
                val reduce=LocalReduceMotion.current
                var launched by rememberSaveable{mutableStateOf(false)}
                Surface(Modifier.fillMaxSize(),color=MaterialTheme.colorScheme.background){
                    Crossfade(targetState=launched||reduce||previewSkipLaunch||previewRoute!=null,animationSpec=tween(if(reduce)0 else 500),label="launch"){ready->
                        // Once Home has been shown, never replay the launch (e.g. when reduce motion is switched off later).
                        if(ready){LaunchedEffect(Unit){launched=true};MobileHome(store,foreground,previewRoute)}
                        else LaunchSequence{launched=true}
                    }
                }
            }
        }
    }
}
private const val HOME="Home"
private fun depthOf(route:String)=if(route==HOME)0 else 1
@Composable private fun MobileHome(store:ObservationStore,foreground:Boolean,initialRoute:String?){
    var route by rememberSaveable{mutableStateOf(initialRoute?.takeIf{it in setOf("Microscope","Telescope","Laboratory","Settings")}?:HOME)}
    BackHandler(route!=HOME){route=HOME}
    val reduce=LocalReduceMotion.current
    val context=LocalContext.current
    val ms=remember(reduce){if(reduce)0 else MotionPolicy.transitionMs(systemAnimatorScale(context))}
    val colors=LocalBrandColors.current
    Box(Modifier.fillMaxSize().background(colors.background)){
        ApertureHalo()
        AnimatedContent(targetState=route,transitionSpec={
            // Scale-shift: going deeper zooms in, returning zooms out. Reduced motion: instant switch.
            val forward=depthOf(targetState)>depthOf(initialState)
            if(ms==0) (fadeIn(tween(0)) togetherWith fadeOut(tween(0)))
            else (fadeIn(tween(ms))+scaleIn(tween(ms,easing=FastOutSlowInEasing),initialScale=if(forward)0.92f else 1.06f)) togetherWith
                (fadeOut(tween(ms/2))+scaleOut(tween(ms,easing=FastOutSlowInEasing),targetScale=if(forward)1.06f else 0.92f))
        },label="route"){current->
            if(current==HOME) HomeScreen{route=it}
            else if(current=="Microscope"||current=="Telescope") InstrumentFlow(Instrument.valueOf(current),store,foreground,onExit={route=HOME},openLaboratory={route="Laboratory"})
            else ScreenScaffold(current,onBack={route=HOME}){
                when(current){
                    "Laboratory"->Gallery(store)
                    else->SettingsContent()
                }
            }
        }
    }
}
/** Home: one compact hero, the two instruments as primary actions, and quiet secondary entries. */
@OptIn(ExperimentalLayoutApi::class)
@Composable private fun HomeScreen(open:(String)->Unit){
    val colors=LocalBrandColors.current
    // A point of light runs cell -> lens -> star every 4 s; frozen off-path (hidden) when motion is reduced.
    val travel by rememberLoop(periodMs=4_000,frozen=-1f)
    val breathe by rememberLoop(periodMs=5_000,frozen=0.5f)
    Box(Modifier.fillMaxSize()){
        DepthField()
        Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(horizontal=20.dp,vertical=8.dp),verticalArrangement=Arrangement.spacedBy(18.dp)){
            Row(verticalAlignment=Alignment.CenterVertically){
                BrandLockup(markSize=26.dp,fontSize=20.sp,modifier=Modifier.semantics{heading()})
                Spacer(Modifier.weight(1f))
                Box(Modifier.size(48.dp).clip(CircleShape).clickable(role=Role.Button,onClickLabel="Open Settings"){open("Settings")}.semantics{contentDescription="Settings"},contentAlignment=Alignment.Center){
                    GlyphIcon(Glyph.GEAR,colors.text,size=20.dp)
                }
            }
            Box(Modifier.fillMaxWidth().height(170.dp).tilt3D(),contentAlignment=Alignment.Center){
                Canvas(Modifier.width(260.dp).height(150.dp).semantics{contentDescription="MicroAstra logo"}){
                    val glow=0.55f+0.35f*kotlin.math.sin(breathe*2f*Math.PI).toFloat()
                    drawFocalEye(colors,glow=glow,photon=if(travel<0f)-1f else travel*1.5f-0.25f)
                }
            }
            Column(verticalArrangement=Arrangement.spacedBy(6.dp)){
                Text("From the microscopic\nto the cosmic.",style=MaterialTheme.typography.displaySmall.copy(fontSize=30.sp),color=colors.text)
                Text("ONE LENS · TWO WORLDS",style=BrandLabel.copy(letterSpacing=1.6.sp),color=colors.secondaryText)
            }
            // Side by side normally; stacked at large font scales so nothing truncates.
            if(LocalDensity.current.fontScale>=1.3f){
                InstrumentCard(Instrument.Microscope,"Microscope","Close-up, phone camera only",Modifier.fillMaxWidth()){open("Microscope")}
                InstrumentCard(Instrument.Telescope,"Telescope","Distant subjects, night sky",Modifier.fillMaxWidth()){open("Telescope")}
            }else Row(horizontalArrangement=Arrangement.spacedBy(12.dp),modifier=Modifier.fillMaxWidth()){
                InstrumentCard(Instrument.Microscope,"Microscope","Close-up, phone camera only",Modifier.weight(1f)){open("Microscope")}
                InstrumentCard(Instrument.Telescope,"Telescope","Distant subjects, night sky",Modifier.weight(1f)){open("Telescope")}
            }
            val interaction=remember{MutableInteractionSource()}
            GlassPanel(Modifier.fillMaxWidth().pressScale(interaction),corner=18.dp){
                Row(Modifier.fillMaxWidth().clickable(interactionSource=interaction,indication=ripple(),role=Role.Button,onClickLabel="Open Laboratory"){open("Laboratory")}.padding(14.dp).semantics(mergeDescendants=true){},
                    verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
                    Box(Modifier.size(36.dp).clip(CircleShape).background(colors.cosmic.copy(alpha=.12f)),contentAlignment=Alignment.Center){GlyphIcon(Glyph.GRID,colors.cosmic,size=16.dp)}
                    Column(Modifier.weight(1f)){
                        Text("Laboratory",style=MaterialTheme.typography.titleMedium,color=colors.text)
                        Text("Your saved results, on this device",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
                    }
                    GlyphIcon(Glyph.RIGHT,colors.secondaryText,size=14.dp)
                }
            }
            FlowRow(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp,Alignment.CenterHorizontally),verticalArrangement=Arrangement.spacedBy(6.dp)){
                StatusChip("Offline");StatusChip("On-device");StatusChip("No account")
            }
        }
    }
}
@Composable private fun InstrumentCard(instrument:Instrument,title:String,subtitle:String,modifier:Modifier,onClick:()->Unit){
    val colors=LocalBrandColors.current
    val haptics=LocalHapticFeedback.current
    val interaction=remember{MutableInteractionSource()}
    val phase by rememberLoop(periodMs=if(instrument==Instrument.Microscope)14_000 else 20_000)
    val accent=if(instrument==Instrument.Microscope)colors.micro else colors.cosmic
    GlassPanel(modifier.pressScale(interaction).heightIn(min=168.dp),corner=24.dp,accent=true){
        Column(Modifier.fillMaxWidth().clickable(interactionSource=interaction,indication=ripple(color=accent),role=Role.Button,onClickLabel="Open $title"){haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove);onClick()}.padding(16.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
            Canvas(Modifier.size(56.dp)){
                if(instrument==Instrument.Microscope)drawMicroscopeGlyph(colors.text,accent,phase) else drawTelescopeGlyph(colors.text,accent,phase)
            }
            Spacer(Modifier.weight(1f,fill=false))
            Text(title,style=MaterialTheme.typography.titleLarge,color=colors.text)
            Text(subtitle,style=MaterialTheme.typography.bodyMedium,color=colors.secondaryText)
            Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)){
                GlyphIcon(Glyph.CAMERA,accent,size=14.dp)
                Text("Open camera",style=MaterialTheme.typography.labelLarge.copy(fontWeight=FontWeight.SemiBold),color=accent)
            }
        }
    }
}
/** Compact top bar (back, title, mark or status) over a scrolling body; instrument bodies scroll themselves. */
@Composable private fun ScreenScaffold(title:String,onBack:()->Unit,content:@Composable ColumnScope.()->Unit){
    val colors=LocalBrandColors.current
    Column(Modifier.fillMaxSize().safeDrawingPadding()){
        Row(Modifier.fillMaxWidth().padding(horizontal=12.dp,vertical=4.dp),verticalAlignment=Alignment.CenterVertically){
            Box(Modifier.size(48.dp).clip(CircleShape).clickable(role=Role.Button,onClickLabel="Back to Home",onClick=onBack).semantics{contentDescription="Back to Home"},contentAlignment=Alignment.Center){
                GlyphIcon(Glyph.BACK,colors.text,size=20.dp)
            }
            Text(title,style=MaterialTheme.typography.titleMedium.copy(fontWeight=FontWeight.SemiBold),color=colors.text,textAlign=TextAlign.Center,modifier=Modifier.weight(1f).semantics{heading()})
            Box(Modifier.widthIn(min=48.dp),contentAlignment=Alignment.CenterEnd){
                Canvas(Modifier.width(44.dp).height(28.dp)){drawFocalEye(colors)}
            }
        }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom=24.dp).padding(horizontal=16.dp),verticalArrangement=Arrangement.spacedBy(14.dp)){
            content()
        }
    }
}
@Composable private fun SettingsGroup(title:String,content:@Composable ColumnScope.()->Unit){
    Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
        SectionLabel(title,Modifier.padding(horizontal=4.dp))
        GlassPanel(Modifier.fillMaxWidth(),corner=18.dp){Column(content=content)}
    }
}
@Composable private fun SettingsRow(glyph:Glyph,title:String,detail:String,trailing:@Composable ()->Unit={}){
    val colors=LocalBrandColors.current
    Row(Modifier.fillMaxWidth().heightIn(min=48.dp).padding(14.dp).semantics(mergeDescendants=true){},verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
        GlyphIcon(glyph,colors.micro,size=20.dp)
        Column(Modifier.weight(1f)){
            Text(title,style=MaterialTheme.typography.titleSmall.copy(fontWeight=FontWeight.SemiBold),color=colors.text)
            Text(detail,style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
        }
        trailing()
    }
}
@Composable private fun SettingsContent(){
    val colors=LocalBrandColors.current
    SettingsGroup("Privacy"){
        SettingsRow(Glyph.LOCK,"Stays on this device","No account, upload or analytics.")
        SettingsRow(Glyph.CAMERA,"Camera",if(BuildConfig.CAPTURE_VALIDATION_ENABLED)"On in this development build for testing. Release builds keep it off." else "Off in this build. Release builds keep the camera off."){
            if(BuildConfig.CAPTURE_VALIDATION_ENABLED)StatusChip("On",ChipTone.MICRO) else StatusChip("Off",ChipTone.RESTRICTED,Glyph.LOCK)
        }
    }
    SettingsGroup("Processing"){
        SettingsRow(Glyph.CHIP,"Engine interface","Shared C++ engine on this device."){
            Text(EngineBridge.version()?.let{"v$it"}?:"unavailable",fontFamily=FontFamily.Monospace,fontSize=13.sp,color=colors.secondaryText)
        }
        SettingsRow(Glyph.LAYERS,"Stacking","Up to ${EngineBridge.MAX_FRAMES} frames aligned (translation only) and averaged on a grey working copy."){StatusChip("On",ChipTone.MICRO)}
        SettingsRow(Glyph.CHIP,"RAW, GPU and scientific processing","Not enabled."){StatusChip("Off",ChipTone.RESTRICTED)}
        SettingsRow(Glyph.SPARK,"Scientific AI","Unavailable. No model or runtime approved; recognition and AI confidence are not validated. No AI-generated observations."){StatusChip("Off",ChipTone.RESTRICTED)}
    }
    DetailCard("Capture planning",Glyph.GEAR,"Read-only lens, focus and exposure inventory"){AdvancedControlsView()}
    DetailCard("Microscopy research planning",Glyph.GRID,"Notes and evidence checklist · analysis restricted"){AdvancedMicroscopyPanel(null,false)}
    DetailCard("Astronomy research planner",Glyph.STAR,"Offline planning · no sky map",accent=colors.cosmic){AstronomyPlanningPanel()}
    SettingsGroup("Accessibility"){
        SettingsRow(Glyph.TEXT_SIZE,"Appearance and text","Follows your system appearance, text size and screen reader.")
        SettingsRow(Glyph.MOTION,"Motion","Follows the system Remove animations setting.")
    }
    Text("Visual effects are decorative brand graphics. They are not observations, reference images or scientific results.",color=colors.secondaryText,style=MaterialTheme.typography.bodySmall,modifier=Modifier.padding(horizontal=4.dp))
}
/** Laboratory (mock-up 08): saved results on this device, filtered by instrument; selecting one opens its detail. */
@Composable private fun Gallery(store:ObservationStore){
    val colors=LocalBrandColors.current
    var items by remember{mutableStateOf(emptyList<Observation>())}
    var thumbs by remember{mutableStateOf(emptyMap<String,android.graphics.Bitmap>())}
    var error by remember{mutableStateOf("")}
    var selected by remember{mutableStateOf<Observation?>(null)}
    var filter by remember{mutableStateOf(LaboratoryFilter.ALL)}
    val scope=rememberCoroutineScope()
    // Listing and image decoding run on the IO dispatcher; only the results touch Compose state.
    fun refresh(){
        selected=null
        scope.launch{
            val listed=withContext(Dispatchers.IO){runCatching{store.list()}}
            items=listed.getOrDefault(emptyList());error=if(listed.isSuccess)"" else "Local storage unavailable."
            val current=items
            thumbs=withContext(Dispatchers.IO){current.take(60).mapNotNull{item->observationThumbnail(item,240)?.let{item.id to it}}.toMap()}
        }
    }
    LaunchedEffect(Unit){refresh()}
    BackHandler(selected!=null){selected=null}
    val current=selected
    if(current!=null){LabDetail(store,current,onClose={selected=null},onDeleted={refresh()},onError={error=it});return}
    val visible=LaboratoryRecord.history(items,filter)
    Row(verticalAlignment=Alignment.CenterVertically){
        Column(Modifier.weight(1f)){
            Text("Saved results",style=MaterialTheme.typography.headlineSmall.copy(fontWeight=FontWeight.SemiBold),color=colors.text,modifier=Modifier.semantics{heading()})
            Text("Stored on this device · originals kept with each result",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
        }
        RoundIconButton(Glyph.REFRESH,"Refresh"){refresh()}
    }
    InstrumentSegments(LaboratoryFilter.entries.map{it to when(it){LaboratoryFilter.ALL->"All";LaboratoryFilter.MICROSCOPE->"Microscope";LaboratoryFilter.TELESCOPE->"Telescope"}},filter,colors.micro){filter=it;selected=null}
    if(error.isNotEmpty())Text(error,style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
    if(visible.isEmpty()){
        Column(Modifier.fillMaxWidth().padding(vertical=40.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(12.dp)){
            Canvas(Modifier.width(120.dp).height(68.dp)){drawFocalEye(colors)}
            Text("No saved results yet",style=MaterialTheme.typography.titleMedium,color=colors.text)
            Text("Results you save from the Microscope or Telescope appear here with their originals.",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText,textAlign=TextAlign.Center)
        }
    }else{
        val columns=if(LocalDensity.current.fontScale>=1.5f)2 else 3
        visible.chunked(columns).forEach{row->
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
                row.forEach{item->LabTile(item,thumbs[item.id],Modifier.weight(1f)){selected=item}}
                repeat(columns-row.size){Spacer(Modifier.weight(1f))}
            }
        }
    }
    GlassPanel(Modifier.fillMaxWidth(),corner=18.dp){
        Row(Modifier.padding(14.dp).semantics(mergeDescendants=true){},verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
            Box(Modifier.size(34.dp).clip(RoundedCornerShape(11.dp)).background(colors.micro.copy(alpha=.14f)),contentAlignment=Alignment.Center){GlyphIcon(Glyph.SHIELD,colors.micro,size=18.dp)}
            Column{
                Text("Private by default",style=MaterialTheme.typography.titleSmall.copy(fontWeight=FontWeight.SemiBold),color=colors.text)
                Text("No upload, no account, no analytics",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
            }
        }
    }
}
@Composable private fun LabTile(item:Observation,thumb:android.graphics.Bitmap?,modifier:Modifier,onClick:()->Unit){
    val colors=LocalBrandColors.current
    val accent=if(item.instrument==Instrument.Microscope)colors.micro else colors.cosmic
    val interaction=remember{MutableInteractionSource()}
    val shape=RoundedCornerShape(14.dp)
    val kind=if(item.video!=null)"video" else if(item.result!=null)"stacked result" else if(item.originals.size>1)"${item.originals.size} originals" else "original"
    Box(modifier.aspectRatio(1f).pressScale(interaction).clip(shape).background(Color.Black).border(1.dp,colors.hairline,shape)
        .clickable(interactionSource=interaction,indication=ripple(),role=Role.Button,onClick=onClick)
        .semantics(mergeDescendants=true){contentDescription="${item.instrument.name} $kind, ${InstrumentFormat.date(item.createdMillis)}"}){
        if(thumb!=null)Image(thumb.asImageBitmap(),contentDescription=null,contentScale=ContentScale.Crop,modifier=Modifier.fillMaxSize())
        else Box(Modifier.fillMaxSize(),contentAlignment=Alignment.Center){GlyphIcon(if(item.instrument==Instrument.Microscope)Glyph.CELL else Glyph.STAR,accent,size=28.dp)}
        Row(Modifier.align(Alignment.BottomStart).fillMaxWidth().background(Color.Black.copy(alpha=.6f)).padding(horizontal=8.dp,vertical=5.dp),verticalAlignment=Alignment.CenterVertically){
            Text(if(item.instrument==Instrument.Microscope)"Micro" else "Tele",fontSize=11.sp,fontWeight=FontWeight.SemiBold,color=Color.White,modifier=Modifier.weight(1f))
            if(item.result!=null)GlyphIcon(Glyph.LAYERS,Color.White,size=12.dp)
            if(item.video!=null)Text("▶ Video",fontSize=11.sp,fontWeight=FontWeight.SemiBold,color=Color.White)
        }
    }
}
/** B24: plays a saved recording in place (no audio track exists). Tap Play or Pause; nothing is changed or exported. */
@Composable private fun VideoPlayback(file:File,modifier:Modifier){
    val colors=LocalBrandColors.current
    var playing by remember(file){mutableStateOf(false)}
    var view by remember(file){mutableStateOf<android.widget.VideoView?>(null)}
    DisposableEffect(file){onDispose{view?.stopPlayback()}}
    Column(verticalArrangement=Arrangement.spacedBy(6.dp)){
        Box(modifier.clip(RoundedCornerShape(24.dp)).background(Color.Black).semantics{contentDescription="Saved microscope video, no audio"},contentAlignment=Alignment.Center){
            AndroidView(factory={ctx->android.widget.VideoView(ctx).apply{
                setVideoPath(file.path)
                setOnPreparedListener{p->p.isLooping=true;seekTo(1)}
                view=this
            }},modifier=Modifier.fillMaxSize())
        }
        OutlinedButton(onClick={val v=view?:return@OutlinedButton;if(playing)v.pause() else v.start();playing=!playing},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){
            Text(if(playing)"Pause" else "Play",color=colors.text)
        }
    }
}
@Composable private fun LabDetail(store:ObservationStore,item:Observation,onClose:()->Unit,onDeleted:()->Unit,onError:(String)->Unit){
    val colors=LocalBrandColors.current
    val scope=rememberCoroutineScope()
    val bitmap=produceState<android.graphics.Bitmap?>(null,item.id){value=withContext(Dispatchers.IO){observationThumbnail(item,1024)}}.value
    var note by remember(item.id){mutableStateOf("")}
    var showDraft by remember(item.id){mutableStateOf(false)}
    var deleting by remember{mutableStateOf(false)}
    var display by remember(item.id){mutableStateOf(TelescopeDisplay())}
    Row(verticalAlignment=Alignment.CenterVertically){
        TextButton(onClick=onClose,modifier=Modifier.heightIn(min=48.dp)){Text("‹ All results")}
        Spacer(Modifier.weight(1f))
        StatusChip(item.instrument.name,if(item.instrument==Instrument.Microscope)ChipTone.MICRO else ChipTone.COSMIC)
    }
    val provenance=produceState<String?>(null,item.id){value=withContext(Dispatchers.IO){runCatching{item.provenance?.readText()}.getOrNull()}}.value
    val video=item.video
    if(video!=null)VideoPlayback(video,Modifier.fillMaxWidth().height(340.dp))
    else ObservationViewport(item.instrument,if(item.result!=null)"Stacked result · grey working copy" else "Local original · display only",synthetic=false,live=false,zoom=display.zoom,panX=display.x,panY=display.y,
        allowPan=item.instrument==Instrument.Telescope,description="Saved ${item.instrument.name.lowercase()} original, display preview",
        onTransform={z,x,y->val zoomed=display.zoomBy(z-display.zoom);display=zoomed.pan(x-zoomed.x,y-zoomed.y)},modifier=Modifier.height(340.dp)){
        if(bitmap!=null)Image(bitmap.asImageBitmap(),contentDescription=null,modifier=Modifier.fillMaxSize(),contentScale=ContentScale.Fit)
        else Text("Image could not be displayed.",color=Color.White.copy(alpha=.8f),style=MaterialTheme.typography.bodySmall)
    }
    StatusChip(InstrumentFormat.date(item.createdMillis))
    GlassPanel(Modifier.fillMaxWidth(),corner=18.dp){
        Column(Modifier.padding(14.dp),verticalArrangement=Arrangement.spacedBy(6.dp)){
            Text(if(video!=null)"Video as recorded, no audio" else if(item.result!=null)"Stacked on this device from ${item.originals.size} originals" else if(item.originals.size>1)"${item.originals.size} originals, not stacked" else "Single original",
                style=MaterialTheme.typography.titleSmall.copy(fontWeight=FontWeight.SemiBold),color=colors.text)
            Text(if(video!=null)"The recording is kept exactly as the camera encoded it. Deleting removes the video and its record together." else "Every original is kept unmodified next to the result. Deleting removes the result, its originals and its record together.",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
            if(provenance!=null)Text(provenance,fontFamily=FontFamily.Monospace,fontSize=11.sp,color=colors.secondaryText,maxLines=12)
        }
    }
    if(video==null)DetailCard("Scientific integrity",Glyph.LOCK,"Local original · provenance unverified"){ScientificIntegrityPanel(store,item)}
    if(bitmap!=null){
        GlassPanel(Modifier.fillMaxWidth(),corner=18.dp){
            Column(Modifier.padding(14.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
                Row{
                    Text("Note",style=MaterialTheme.typography.titleSmall.copy(fontWeight=FontWeight.SemiBold),color=colors.text,modifier=Modifier.weight(1f))
                    Text("${note.length}/${LaboratoryRecord.MAX_NOTE_UNITS}",fontFamily=FontFamily.Monospace,fontSize=12.sp,color=colors.secondaryText)
                }
                OutlinedTextField(value=note,onValueChange={note=LaboratoryRecord.boundedNote(it)},label={Text("Observation note")},modifier=Modifier.fillMaxWidth(),minLines=3)
                Text("Your words, not verified observations. Not saved; cleared when you close this original.",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
                TextButton(onClick={showDraft=!showDraft},modifier=Modifier.heightIn(min=48.dp)){Text(if(showDraft)"Hide report draft" else "Preview report draft")}
                if(showDraft)Text(LaboratoryRecord.report(item,note),fontFamily=FontFamily.Monospace,fontSize=12.sp,color=colors.text)
            }
        }
    }
    OutlinedButton(onClick={deleting=true},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp),colors=ButtonDefaults.outlinedButtonColors(contentColor=MaterialTheme.colorScheme.error)){Text(if(video!=null)"Delete video and record" else if(item.provenance!=null)"Delete result, originals and record" else "Delete original and metadata")}
    if(deleting)AlertDialog(onDismissRequest={deleting=false},title={Text("Delete observation?")},text={Text("The original and associated metadata will be deleted from local storage.")},
        confirmButton={TextButton(onClick={deleting=false;scope.launch{val ok=withContext(Dispatchers.IO){runCatching{store.delete(item.id)}.getOrDefault(false)};if(ok)onDeleted() else onError("Deletion failed.")}}){Text("Delete")}},
        dismissButton={TextButton(onClick={deleting=false}){Text("Cancel")}})
}
