package com.microastra.foundation

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import android.graphics.BitmapFactory
import android.graphics.SurfaceTexture
import android.view.TextureView
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.isSystemInDarkTheme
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
        super.onCreate(savedInstanceState)
        val store=ObservationStore(File(filesDir,"observations"))
        setContent {
            val dark=isSystemInDarkTheme()
            val palette=if(dark) darkColorScheme(primary=Color(0xFF82A8FF),onPrimary=Color(0xFF0B0C0F),background=Color(0xFF0B0C0F),surface=Color(0xFF191C22),onBackground=Color(0xFFF4F4F2),onSurface=Color(0xFFF4F4F2))
            else lightColorScheme(primary=Color(0xFF0A5CFF),onPrimary=Color.White,background=Color(0xFFF4F4F2),surface=Color.White,onBackground=Color(0xFF0B0C0F),onSurface=Color(0xFF0B0C0F))
            MaterialTheme(colorScheme=palette){Surface(Modifier.fillMaxSize()){MobileHome(store,foreground)}}
        }
    }
}
@Composable private fun MobileHome(store:ObservationStore,foreground:Boolean){
    var route by rememberSaveable{mutableStateOf("Home")}
    BackHandler(route!="Home"){route="Home"}
    Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp),verticalArrangement=Arrangement.spacedBy(16.dp)){
        if(route!="Home") OutlinedButton(onClick={route="Home"},modifier=Modifier.heightIn(min=48.dp)){Text("Back to Home")}
        Text(if(route=="Home") "MicroAstra" else route,style=MaterialTheme.typography.headlineMedium)
        when(route){
            "Home"->{
                Text("Computational Optical Imaging Platform")
                Text("From the microscopic to the cosmic.")
                for(i in Instrument.entries) Button(onClick={route=i.name},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text(i.name)}
                OutlinedButton(onClick={route="Laboratory"},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Laboratory")}
                OutlinedButton(onClick={route="Settings"},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)){Text("Settings")}
            }
            "Laboratory"->Gallery(store)
            "Settings"->{
                Text("Privacy: observations are stored in this app only. No account, upload or analytics.")
                Text("Camera capture validation: "+if(BuildConfig.CAPTURE_VALIDATION_ENABLED) "enabled for authorised testing" else "restricted")
                Text("Engine interface: "+(EngineBridge.version()?.toString()?:"unavailable"))
                Text("Scientific processing, RAW, GPU and AI are not enabled.")
                Text("Scientific AI: unavailable. No model or runtime approved. Recognition, structure detection, quality feedback, camera optimisation and AI confidence are not validated. No AI-generated observations. Collect independent evidence before attempting identification.")
                AdvancedControlsView()
                Text("Use system text size, screen reader and appearance settings.")
            }
            else->InstrumentScreen(Instrument.valueOf(route),store,foreground)
        }
    }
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
    Text("Safety: never point your eyes or camera at the Sun. Solar observation is excluded. Software warnings do not provide eye or sensor protection.",style=MaterialTheme.typography.bodyLarge)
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
