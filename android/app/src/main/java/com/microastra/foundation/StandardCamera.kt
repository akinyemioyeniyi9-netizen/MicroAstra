package com.microastra.foundation

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.hardware.camera2.*
import android.media.ImageReader
import android.os.Handler
import android.os.Looper
import android.view.Surface
import android.view.TextureView

// Main-thread owned camera session. No RAW, zoom, image enhancement or upload.
class StandardCamera(private val context: Context, private val status: (String, Boolean) -> Unit,
    private val saved: (ByteArray) -> Unit) {
    private val main=Handler(Looper.getMainLooper())
    private var device: CameraDevice?=null
    private var session: CameraCaptureSession?=null
    private var reader: ImageReader?=null
    private var preview: Surface?=null
    private var generation=0
    private var orientation=0
    private var busy=false
    private var timeout: Runnable?=null
    @SuppressLint("MissingPermission")
    fun open(view: TextureView) {
        close()
        if (!BuildConfig.CAPTURE_VALIDATION_ENABLED ||
            context.checkSelfPermission(Manifest.permission.CAMERA)!=PackageManager.PERMISSION_GRANTED) {
            status("Camera access restricted or denied.",false); return
        }
        val token=generation
        try {
            val manager=context.getSystemService(CameraManager::class.java)
            val id=manager.cameraIdList.firstOrNull { manager.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING)==CameraCharacteristics.LENS_FACING_BACK }
                ?: error("No supported rear camera")
            val chars=manager.getCameraCharacteristics(id)
            val config=chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP) ?: error("Camera stream unavailable")
            val size=config.getOutputSizes(android.graphics.SurfaceTexture::class.java)?.filter { it.width<=1920 && it.height<=1080 }?.maxByOrNull { it.width.toLong()*it.height } ?: error("Preview size unavailable")
            val jpeg=config.getOutputSizes(ImageFormat.JPEG)?.filter { it.width.toLong()*it.height<=12000000L }?.maxByOrNull { it.width.toLong()*it.height } ?: error("JPEG size unavailable")
            val rotation=when(view.display?.rotation){Surface.ROTATION_90->90;Surface.ROTATION_180->180;Surface.ROTATION_270->270;else->0}
            orientation=((chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0)-rotation+360)%360
            val texture=view.surfaceTexture ?: error("Preview unavailable")
            texture.setDefaultBufferSize(size.width,size.height)
            val surface=Surface(texture); preview=surface
            val images=ImageReader.newInstance(jpeg.width,jpeg.height,ImageFormat.JPEG,2); reader=images
            images.setOnImageAvailableListener({ r ->
                try {
                    r.acquireNextImage()?.use { image ->
                        if (token==generation && busy) {
                            val buffer=image.planes[0].buffer
                            val bytes=ByteArray(buffer.remaining()); buffer.get(bytes)
                            clearBusy()
                            saved(bytes)
                            status("Standard capture ready. Resolution not assessed.",true)
                        }
                    }
                } catch(e: Exception) { if(token==generation) { clearBusy(); status("Image retrieval failed.",true) } }
            },main)
            manager.openCamera(id,object:CameraDevice.StateCallback(){
                override fun onOpened(camera:CameraDevice) {
                    if(token!=generation){camera.close();return}
                    device=camera
                    try{
                        camera.createCaptureSession(listOf(surface,images.surface),object:CameraCaptureSession.StateCallback(){
                            override fun onConfigured(s:CameraCaptureSession){
                                if(token!=generation){s.close();return}
                                session=s
                                try{
                                    val request=camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply{addTarget(surface);set(CaptureRequest.CONTROL_MODE,CameraMetadata.CONTROL_MODE_AUTO)}.build()
                                    s.setRepeatingRequest(request,null,main)
                                    status("Live standard preview. Resolution not assessed.",true)
                                }catch(e:Exception){ fail("Preview failed.",token) }
                            }
                            override fun onConfigureFailed(s:CameraCaptureSession){s.close();fail("Camera configuration failed.",token)}
                        },main)
                    }catch(e:Exception){fail("Camera configuration failed.",token)}
                }
                override fun onDisconnected(camera:CameraDevice){camera.close();fail("Camera disconnected.",token)}
                override fun onError(camera:CameraDevice,error:Int){camera.close();fail("Camera unavailable.",token)}
            },main)
        }catch(e:Exception){fail("Camera unavailable: check permission and supported rear camera.",token)}
    }
    fun capture(){
        val d=device ?: return
        val s=session ?: return
        val r=reader ?: return
        if(busy)return
        val token=generation
        try{
            busy=true;status("Capturing standard photo…",false)
            val t=Runnable{if(token==generation&&busy){fail("Capture timed out. Reopen camera.",token)}}
            timeout=t;main.postDelayed(t,10000)
            val request=d.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply{
                addTarget(r.surface);set(CaptureRequest.CONTROL_MODE,CameraMetadata.CONTROL_MODE_AUTO)
                set(CaptureRequest.JPEG_ORIENTATION,orientation)
            }.build()
            s.capture(request,object:CameraCaptureSession.CaptureCallback(){
                override fun onCaptureFailed(session:CameraCaptureSession,request:CaptureRequest,failure:CaptureFailure){
                    if(token==generation){fail("Capture failed. Reopen camera.",token)}
                }
            },main)
        }catch(e:Exception){fail("Capture failed. Reopen camera.",token)}
    }
    private fun clearBusy(){timeout?.let{main.removeCallbacks(it)};timeout=null;busy=false}
    private fun fail(message:String,token:Int){if(token==generation){close();status(message,false)}}
    fun close(){
        generation++;clearBusy();session?.close();session=null;device?.close();device=null
        reader?.close();reader=null;preview?.release();preview=null
    }
}
