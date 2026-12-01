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
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.layout.ContentScale
import java.io.File
import java.text.DateFormat
import java.util.Date

object EngineBridge {
    private val loaded = runCatching { System.loadLibrary("microastra_jni") }.isSuccess
    private external fun abiVersion(): Int
    private external fun capabilityFlags(): Long
    fun flags(): Long = if (loaded) runCatching { capabilityFlags() }.getOrDefault(0L) else 0L
    fun version(): Int? = if (loaded) runCatching { abiVersion() }.getOrNull() else null
}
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
        val prefs=getSharedPreferences("microastra_ui",MODE_PRIVATE)
        // Debug-only hook so CI can capture each screen for visual evidence; ignored in release builds.
        val previewRoute=if(BuildConfig.DEBUG) intent?.getStringExtra("microastra.previewRoute") else null
        val previewSkipLaunch=BuildConfig.DEBUG&&intent?.getBooleanExtra("microastra.skipLaunch",false)==true
        setContent {
            var inAppReduce by remember{mutableStateOf(prefs.getBoolean("reduce_motion",false))}
            MicroAstraTheme(inAppReduceMotion=inAppReduce){
                val reduce=LocalReduceMotion.current
                var launched by rememberSaveable{mutableStateOf(false)}
                Surface(Modifier.fillMaxSize(),color=MaterialTheme.colorScheme.background){
                    Crossfade(targetState=launched||reduce||previewSkipLaunch||previewRoute!=null,animationSpec=tween(if(reduce)0 else 500),label="launch"){ready->
                        // Once Home has been shown, never replay the launch (e.g. when reduce motion is switched off later).
                        if(ready){LaunchedEffect(Unit){launched=true};MobileHome(store,foreground,previewRoute,inAppReduce){inAppReduce=it;prefs.edit().putBoolean("reduce_motion",it).apply()}}
                        else LaunchSequence{launched=true}
                    }
                }
            }
        }
    }
}
private const val HOME="Home"
private fun depthOf(route:String)=if(route==HOME)0 else 1
@Composable private fun MobileHome(store:ObservationStore,foreground:Boolean,initialRoute:String?,inAppReduce:Boolean,onReduceChange:(Boolean)->Unit){
    var route by rememberSaveable{mutableStateOf(initialRoute?.takeIf{it in setOf("Microscope","Telescope","Laboratory","Settings")}?:HOME)}
    BackHandler(route!=HOME){route=HOME}
    val reduce=LocalReduceMotion.current
    val context=LocalContext.current
    val ms=remember(reduce){MotionPolicy.transitionMs(systemAnimatorScale(context),reduce)}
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
            else ScreenScaffold(current,onBack={route=HOME}){
                when(current){
                    "Laboratory"->Gallery(store)
                    "Settings"->SettingsContent(inAppReduce,onReduceChange)
                    else->InstrumentScreen(Instrument.valueOf(current),store,foreground)
                }
            }
        }
    }
}
@Composable private fun HomeScreen(open:(String)->Unit){
    val colors=LocalBrandColors.current
    val spin by rememberLoop(periodMs=24_000)
    val breathe by rememberLoop(periodMs=5_000,frozen=0.5f)
    Box(Modifier.fillMaxSize()){
        DepthField()
        Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(horizontal=24.dp,vertical=16.dp),verticalArrangement=Arrangement.spacedBy(16.dp)){
            BrandLockup(markSize=30.dp,fontSize=22.sp)
            Text("COMPUTATIONAL OPTICAL IMAGING",style=BrandLabel,color=colors.secondaryText)
            Box(Modifier.fillMaxWidth().height(260.dp).tilt3D(),contentAlignment=Alignment.Center){
                Canvas(Modifier.size(220.dp).semantics{contentDescription="MicroAstra logo. Drag to tilt."}){
                    val glow=0.55f+0.35f*kotlin.math.sin(breathe*2f*Math.PI).toFloat()
                    drawApertureStar(colors,glow=glow,spin=kotlin.math.sin(spin*2f*Math.PI).toFloat()*10f)
                }
            }
            Text("From the microscopic\nto the cosmic.",style=MaterialTheme.typography.displaySmall,color=colors.text)
            Text("Two instruments, one private, offline laboratory on your phone.",style=MaterialTheme.typography.bodyLarge,color=colors.secondaryText)
            Row(horizontalArrangement=Arrangement.spacedBy(12.dp),modifier=Modifier.fillMaxWidth()){
                InstrumentCard(Instrument.Microscope,"Microscope","Close-up viewer",Modifier.weight(1f)){open("Microscope")}
                InstrumentCard(Instrument.Telescope,"Telescope","Night-sky viewer",Modifier.weight(1f)){open("Telescope")}
            }
            Row(horizontalArrangement=Arrangement.spacedBy(12.dp),modifier=Modifier.fillMaxWidth()){
                SecondaryTile("Laboratory","Your local observations",Modifier.weight(1f)){open("Laboratory")}
                SecondaryTile("Settings","Privacy, motion, engine",Modifier.weight(1f)){open("Settings")}
            }
            Text("Offline · On-device storage · No account",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText,modifier=Modifier.fillMaxWidth(),textAlign=TextAlign.Center)
        }
    }
}
@Composable private fun InstrumentCard(instrument:Instrument,title:String,subtitle:String,modifier:Modifier,onClick:()->Unit){
    val colors=LocalBrandColors.current
    val haptics=LocalHapticFeedback.current
    val interaction=remember{MutableInteractionSource()}
    val phase by rememberLoop(periodMs=if(instrument==Instrument.Microscope)14_000 else 20_000)
    val accent=if(instrument==Instrument.Microscope)colors.micro else colors.cosmic
    GlassPanel(modifier.pressScale(interaction).heightIn(min=188.dp),corner=24.dp,accent=true){
        Column(Modifier.fillMaxWidth().clickable(interactionSource=interaction,indication=ripple(color=accent),role=Role.Button,onClickLabel="Open $title"){haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove);onClick()}.padding(18.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
            Canvas(Modifier.size(64.dp)){
                if(instrument==Instrument.Microscope)drawMicroscopeGlyph(colors.text,accent,phase) else drawTelescopeGlyph(colors.text,accent,phase)
            }
            Spacer(Modifier.weight(1f,fill=false))
            Text(title,style=MaterialTheme.typography.titleLarge,color=colors.text)
            Text(subtitle,style=MaterialTheme.typography.bodyMedium,color=colors.secondaryText)
        }
    }
}
@Composable private fun SecondaryTile(title:String,subtitle:String,modifier:Modifier,onClick:()->Unit){
    val colors=LocalBrandColors.current
    val interaction=remember{MutableInteractionSource()}
    GlassPanel(modifier.pressScale(interaction),corner=18.dp){
        Column(Modifier.fillMaxWidth().clickable(interactionSource=interaction,indication=ripple(),role=Role.Button,onClickLabel="Open $title",onClick=onClick).heightIn(min=48.dp).padding(16.dp)){
            Text(title,style=MaterialTheme.typography.titleMedium,color=colors.text)
            Text(subtitle,style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
        }
    }
}
@Composable private fun ScreenScaffold(title:String,onBack:()->Unit,content:@Composable ColumnScope.()->Unit){
    val colors=LocalBrandColors.current
    Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(horizontal=20.dp,vertical=12.dp),verticalArrangement=Arrangement.spacedBy(16.dp)){
        Row(verticalAlignment=Alignment.CenterVertically){
            OutlinedButton(onClick=onBack,modifier=Modifier.heightIn(min=48.dp)){Text("‹  Back to Home")}
            Spacer(Modifier.weight(1f))
            Canvas(Modifier.size(28.dp)){drawApertureStar(colors)}
        }
        Text(title.uppercase(),style=BrandLabel,color=colors.secondaryText)
        Text(title,style=MaterialTheme.typography.headlineMedium,color=colors.text,modifier=Modifier.semantics{heading()})
        content()
    }
}
@Composable private fun SettingsContent(inAppReduce:Boolean,onReduceChange:(Boolean)->Unit){
    val colors=LocalBrandColors.current
    GlassPanel(Modifier.fillMaxWidth()){
        Row(Modifier.fillMaxWidth().toggleable(value=inAppReduce,role=Role.Switch,onValueChange=onReduceChange).heightIn(min=48.dp).padding(16.dp),verticalAlignment=Alignment.CenterVertically){
            Column(Modifier.weight(1f)){
                Text("Reduce motion in MicroAstra",style=MaterialTheme.typography.titleMedium,color=colors.text)
                Text("Removes the launch animation, depth field and transitions. The system “Remove animations” setting is always respected.",style=MaterialTheme.typography.bodySmall,color=colors.secondaryText)
            }
            Switch(checked=inAppReduce,onCheckedChange=null)
        }
    }
    Text("Privacy: observations are stored in this app only. No account, upload or analytics.")
    Text("Camera capture validation: "+if(BuildConfig.CAPTURE_VALIDATION_ENABLED) "enabled for authorised testing" else "restricted")
    Text("Engine interface: "+(EngineBridge.version()?.toString()?:"unavailable"))
    Text("Scientific processing, RAW, GPU and AI are not enabled.")
    Text("Scientific AI: unavailable. No model or runtime approved. Recognition, structure detection, quality feedback, camera optimisation and AI confidence are not validated. No AI-generated observations. Collect independent evidence before attempting identification.")
    AdvancedControlsView()
    Text("Use system text size, screen reader and appearance settings.")
    Text("Visual effects are decorative brand graphics. They are not observations, reference images or scientific results.",color=colors.secondaryText,style=MaterialTheme.typography.bodySmall)
}
@Composable private fun InstrumentScreen(instrument:Instrument,store:ObservationStore,foreground:Boolean){
    val context=LocalContext.current
    var acknowledged by remember{mutableStateOf(false)}
    var permission by remember{mutableStateOf(false)}
    var requested by remember{mutableStateOf(false)}
    var status by remember{mutableStateOf("Camera not started.")}
    var result by remember{mutableStateOf("")}
    var ready by remember{mutableStateOf(false)}
    var opened by remember{mutableStateOf(false)}
    val launcher=rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()){granted->
        permission=granted;requested=true;opened=granted
        if(!granted)status="Camera permission denied. You can retry or change permission in system settings."
    }
    val camera=remember(instrument){StandardCamera(context,{message,available->status=message;ready=available},{bytes->
        result=runCatching{store.save(instrument,bytes);"Original saved to Laboratory."}.getOrElse{"Storage failed; original was not saved."}
    })}
    DisposableEffect(camera){onDispose{camera.close()}}
    LaunchedEffect(foreground){if(!foreground){camera.close();ready=false;opened=false;acknowledged=false}}
    SafetyCallout("Safety: never point your eyes or camera at the Sun. Solar observation is excluded. Software warnings do not provide eye or sensor protection.")
    Text("Camera permission is needed only to preview and capture a standard photo. Originals are stored locally until you delete them.")
    Text("Display zoom and optical resolution are not assessed. No scientific measurements.")
    if(instrument==Instrument.Microscope)MicroscopeWorkspace(store)
    else TelescopeWorkspace(store)
    Row{Checkbox(checked=acknowledged,onCheckedChange={acknowledged=it;if(!it){opened=false;camera.close();ready=false}});Text("I will use this camera only for safe, non-solar observation.",modifier=Modifier.padding(top=12.dp))}
    if(!BuildConfig.CAPTURE_VALIDATION_ENABLED) Text("Live camera access is restricted pending device and governance validation.")
    Button(enabled=BuildConfig.CAPTURE_VALIDATION_ENABLED&&acknowledged&&foreground&&!opened,onClick={
        if(context.checkSelfPermission(Manifest.permission.CAMERA)==PackageManager.PERMISSION_GRANTED){permission=true;opened=true}
        else launcher.launch(Manifest.permission.CAMERA)
    },modifier=Modifier.heightIn(min=48.dp)){Text(if(requested&&!permission)"Retry camera permission" else "Start camera")}
    if(CaptureGate.canOpen(BuildConfig.CAPTURE_VALIDATION_ENABLED,acknowledged,permission,foreground)&&opened){
        AndroidView(factory={ctx->TextureView(ctx).apply{
            surfaceTextureListener=object:TextureView.SurfaceTextureListener{
                override fun onSurfaceTextureAvailable(t:SurfaceTexture,w:Int,h:Int){camera.open(this@apply)}
                override fun onSurfaceTextureSizeChanged(t:SurfaceTexture,w:Int,h:Int){}
                override fun onSurfaceTextureDestroyed(t:SurfaceTexture):Boolean{camera.close();ready=false;return true}
                override fun onSurfaceTextureUpdated(t:SurfaceTexture){}
            }
        }},modifier=Modifier.fillMaxWidth().height(280.dp))
        OutlinedButton(onClick={camera.close();opened=false;ready=false},modifier=Modifier.heightIn(min=48.dp)){Text("Stop camera")}
    }
    Text(status)
    Button(onClick={camera.capture()},enabled=ready&&opened&&foreground&&acknowledged&&permission&&BuildConfig.CAPTURE_VALIDATION_ENABLED,modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Capture original")}
    if(result.isNotEmpty())Text(result)
}
@Composable private fun Gallery(store:ObservationStore){
    var items by remember{mutableStateOf(emptyList<Observation>())}
    var error by remember{mutableStateOf("")}
    var selected by remember{mutableStateOf<Observation?>(null)}
    var deleting by remember{mutableStateOf<Observation?>(null)}
    var filter by remember{mutableStateOf(LaboratoryFilter.ALL)}
    var note by remember{mutableStateOf("")}
    var showDraft by remember{mutableStateOf(false)}
    fun clearSelection(){selected=null;note="";showDraft=false}
    fun refresh(){
        clearSelection()
        runCatching{store.list()}.onSuccess{items=it;error=""}.onFailure{items=emptyList();error="Local storage unavailable."}
    }
    LaunchedEffect(Unit){refresh()}
    Text("Personal Scientific Laboratory",style=MaterialTheme.typography.titleLarge)
    Text("Local observation history • capture provenance unverified")
    Text("Filter by instrument")
    LaboratoryFilter.entries.forEach{f->
        OutlinedButton(onClick={filter=f;clearSelection()},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){
            Text((if(filter==f)"Selected: " else "")+when(f){LaboratoryFilter.ALL->"All";LaboratoryFilter.MICROSCOPE->"Microscope";LaboratoryFilter.TELESCOPE->"Telescope"})
        }
    }
    OutlinedButton(onClick={refresh()},modifier=Modifier.heightIn(min=48.dp)){Text("Refresh history")}
    if(error.isNotEmpty())Text(error)
    val visible=LaboratoryRecord.history(items,filter)
    if(visible.isEmpty())Text("No observations in this filter.")
    for(item in visible){
        OutlinedButton(onClick={clearSelection();selected=item},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("${item.instrument.name} · ${DateFormat.getDateTimeInstance().format(Date(item.createdMillis))}")}
    }
    selected?.let{item->
        val bitmap=remember(item.id){runCatching{
            val bounds=BitmapFactory.Options().apply{inJustDecodeBounds=true}
            BitmapFactory.decodeFile(item.file.path,bounds)
            require(bounds.outWidth>0&&bounds.outHeight>0)
            var sample=1
            while(maxOf(bounds.outWidth,bounds.outHeight).toLong()>1024L*sample)sample*=2
            BitmapFactory.decodeFile(item.file.path,BitmapFactory.Options().apply{inSampleSize=sample})?.takeIf{it.width<=1024&&it.height<=1024}
        }.getOrNull()}
        Text("Local stored original • capture provenance unverified")
        if(bitmap!=null)Image(bitmap.asImageBitmap(),contentDescription="Saved original observation display preview",modifier=Modifier.fillMaxWidth().heightIn(max=280.dp),contentScale=ContentScale.Fit)
        else Text("Image could not be displayed.")
        ScientificIntegrityPanel(store,item)
        if(bitmap!=null){
            Text("Temporary notebook — user-entered notes, not verified observations")
            OutlinedTextField(value=note,onValueChange={note=LaboratoryRecord.boundedNote(it)},label={Text("Observation note")},modifier=Modifier.fillMaxWidth(),minLines=3)
            Text("${note.length}/500 UTF-16 units. Not saved; cleared on selection, refresh or leaving Laboratory.")
            OutlinedButton(onClick={showDraft=!showDraft},modifier=Modifier.heightIn(min=48.dp)){Text(if(showDraft)"Hide draft" else "Preview report draft")}
            if(showDraft)Text(LaboratoryRecord.report(item,note))
        }
        OutlinedButton(onClick={deleting=item},modifier=Modifier.heightIn(min=48.dp)){Text("Delete original and metadata")}
    }
    Text("Persistent notebook, spatial annotation, original-versus-processed comparison, measurement records, scientific reports, export and licensed reference downloads are restricted. No upload or telemetry introduced.")
    deleting?.let{item->AlertDialog(onDismissRequest={deleting=null},title={Text("Delete observation?")},text={Text("The original and associated metadata will be deleted from local storage.")},confirmButton={TextButton(onClick={deleting=null;val ok=runCatching{store.delete(item.id)}.getOrDefault(false);if(ok){refresh()}else error="Deletion failed."}){Text("Delete")}},dismissButton={TextButton(onClick={deleting=null}){Text("Cancel")}})}
}
@Composable private fun SafetyCallout(text:String){
    val dark=LocalBrandColors.current.dark
    val (bg,fg)=if(dark) Color(0x33FCD34D) to Color(0xFFFCD34D) else Color(0x1A8A4C00) to Color(0xFF8A4C00)
    Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(bg).border(1.dp,fg.copy(alpha=0.5f),RoundedCornerShape(16.dp)).padding(16.dp)){
        Text(text,style=MaterialTheme.typography.bodyLarge,color=if(dark)Color(0xFFFDF3C7) else Color(0xFF3D2200))
    }
}
