package com.microastra.foundation

import android.content.Context
import android.graphics.ImageFormat
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata

data class DeviceReport(val cameras:List<CameraProfile>,val accelerometer:Reported,val gyroscope:Reported,val issues:List<String>)
object DeviceCapabilities {
    private fun reported(value:Boolean)=if(value)Reported.REPORTED else Reported.NOT_REPORTED
    fun inspect(context:Context):DeviceReport {
        val issues=mutableListOf<String>()
        val cameras=mutableListOf<CameraProfile>()
        try {
            val manager=context.getSystemService(CameraManager::class.java) ?: error("Camera service unavailable")
            for(id in manager.cameraIdList) {
                try {
                    val c=manager.getCameraCharacteristics(id)
                    if(c.get(CameraCharacteristics.LENS_FACING)!=CameraCharacteristics.LENS_FACING_BACK)continue
                    val caps=c.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)
                    fun has(flag:Int)=caps?.contains(flag)==true
                    val map=c.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                    val keys=c.availableCaptureRequestKeys
                    val manual=has(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR)
                    val focus=c.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)?.toDouble()
                    val focusRange=focus?.takeIf{it.isFinite()&&it>0&&manual&&keys?.contains(android.hardware.camera2.CaptureRequest.LENS_FOCUS_DISTANCE)==true}?.let{NumericRange(0.0,it)}
                    val iso=if(manual)c.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)?.let{NumericRange(it.lower.toDouble(),it.upper.toDouble())}else null
                    val exposure=if(manual)c.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)?.let{NumericRange(it.lower.toDouble(),it.upper.toDouble())}else null
                    val raw=if(caps==null||map==null)Reported.UNKNOWN else reported(has(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_RAW)&&map.getOutputSizes(ImageFormat.RAW_SENSOR)?.isNotEmpty()==true)
                    cameras+=CameraProfile(id,"Rear camera ${cameras.size+1}",
                        if(map==null)Reported.UNKNOWN else reported(map.getOutputSizes(ImageFormat.JPEG)?.isNotEmpty()==true),
                        raw,if(caps==null)Reported.UNKNOWN else reported(has(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_BURST_CAPTURE)),
                        focusRange,"dioptres (reported, not calibrated)",iso,exposure,
                        c.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.map{it.toDouble()}?.filter{it.isFinite()&&it>0}?:emptyList())
                }catch(_:Exception){issues+="A rear-camera capability query could not be completed."}
            }
        }catch(_:Exception){issues+="Camera inventory unavailable or restricted."}
        val sensor=context.getSystemService(SensorManager::class.java)
        fun sensorReport(type:Int)=runCatching{if(sensor==null)Reported.UNKNOWN else reported(sensor.getDefaultSensor(type)!=null)}.getOrDefault(Reported.UNKNOWN)
        return DeviceReport(cameras,sensorReport(Sensor.TYPE_ACCELEROMETER),sensorReport(Sensor.TYPE_GYROSCOPE),issues)
    }
}
