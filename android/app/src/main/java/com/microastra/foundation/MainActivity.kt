package com.microastra.foundation

import android.os.Bundle
import android.content.Context
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraCharacteristics
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

object EngineBridge {
    private val loaded = runCatching { System.loadLibrary("microastra_jni") }.isSuccess
    private external fun abiVersion(): Int
    private external fun capabilityFlags(): Long
    fun flags(): Long = if (loaded) runCatching { capabilityFlags() }.getOrDefault(0L) else 0L
    fun version(): Int? = if (loaded) runCatching { abiVersion() }.getOrNull() else null
}
data class CameraInventory(val count: Int, val rawCount: Int)
fun cameraInventory(context: Context): CameraInventory? = runCatching {
    val manager = context.getSystemService(CameraManager::class.java)
    val ids = manager.cameraIdList
    CameraInventory(ids.size, ids.count { id ->
        manager.getCameraCharacteristics(id).get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES)
            ?.contains(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES_RAW) == true
    })
}.getOrNull()

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val version = EngineBridge.version()
        val cameras = cameraInventory(this)
        setContent {
            val dark = isSystemInDarkTheme()
            val palette = if (dark) darkColorScheme(
                primary = Color(0xFF82A8FF), onPrimary = Color(0xFF0B0C0F),
                background = Color(0xFF0B0C0F), surface = Color(0xFF191C22),
                onBackground = Color(0xFFF4F4F2), onSurface = Color(0xFFF4F4F2)
            ) else lightColorScheme(
                primary = Color(0xFF0A5CFF), onPrimary = Color.White,
                background = Color(0xFFF4F4F2), surface = Color.White,
                onBackground = Color(0xFF0B0C0F), onSurface = Color(0xFF0B0C0F)
            )
            MaterialTheme(colorScheme = palette) {
                Surface(modifier = Modifier.fillMaxSize(), color = palette.background) {
                    Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        Text("MicroAstra", style = MaterialTheme.typography.headlineMedium)
                        Text("Research foundation • capture not yet available")
                        Text(version?.let { "Engine interface v$it" } ?: "Engine interface unavailable")
                        Text(if (EngineBridge.flags() and 7L == 7L) "CPU reference available; GPU and AI not enabled" else "Engine capabilities unavailable")
                        Text(cameras?.let { "Camera identifiers: ${it.count}; RAW capability reported: ${it.rawCount}" } ?: "Camera capabilities not assessed")
                        Button(onClick = {}, enabled = false, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text("Microscope — unavailable") }
                        Button(onClick = {}, enabled = false, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text("Telescope — unavailable") }
                        Text("No camera capture or scientific measurement is enabled.")
                    }
                }
            }
        }
    }
}
