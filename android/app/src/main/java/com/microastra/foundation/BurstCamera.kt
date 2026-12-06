package com.microastra.foundation

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.util.Size
import android.view.Surface
import kotlin.math.max

/**
 * Camera2 session for the Microscope and Telescope: rear lens chosen by [LensChoice], live preview, and a burst of
 * standard JPEG originals for the shared engine. Every Camera2 call runs on a dedicated camera thread; results are
 * posted to the main thread. No RAW, no manual exposure, no image enhancement, no upload. Opening is refused unless
 * the build enables the camera (BuildConfig.CAPTURE_VALIDATION_ENABLED) and permission is granted.
 */
class BurstCamera(context: Context, private val events: Events) {
    interface Events {
        fun status(message: String, ready: Boolean)

        fun lens(lens: LensInfo?, zoomSteps: List<Float>, previewSize: Size?)

        fun progress(captured: Int, requested: Int)

        fun burst(frames: List<ByteArray>)

        /**
         * Optical geometry of the burst just delivered (sent before [burst]): camera id, digital zoom, the focus
         * distance each frame reported (diopters, null when not reported) and the lens's closest focus in diopters
         * (0 for fixed focus). Used to bind scale calibrations (B20) and plan focus sweeps (B21).
         */
        fun geometry(cameraId: String, zoom: Float, focusDiopters: List<Float?>, minimumFocusDiopters: Float, fieldOfViewDeg: Double?) {}

        fun failed(message: String)
    }

    private val app = context.applicationContext
    private val thread = HandlerThread("MicroAstraCamera").also { it.start() }
    private val camera = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())

    // Camera-thread state only.
    private var device: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var reader: ImageReader? = null
    private var preview: Surface? = null
    private var generation = 0
    private var orientation = 0
    private var activeArray: Rect? = null
    private var zoom = 1f
    private var lensId = ""
    private var minimumFocusDiopters = 0f
    private var focusValues = mutableListOf<Float?>()
    private var manualFocus = false
    @Volatile private var previewFocus: Float? = null
    private var fieldOfView: Double? = null
    private var collected = mutableListOf<ByteArray>()
    private var requested = 0
    private var timeout: Runnable? = null

    private fun ui(block: () -> Unit) = main.post(block)

    private fun rearLenses(manager: CameraManager): List<LensInfo> = manager.cameraIdList.mapNotNull { id ->
        val c = runCatching { manager.getCameraCharacteristics(id) }.getOrNull() ?: return@mapNotNull null
        if (c.get(CameraCharacteristics.LENS_FACING) != CameraCharacteristics.LENS_FACING_BACK) return@mapNotNull null
        val focal = c.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.minOrNull() ?: return@mapNotNull null
        LensInfo(id, focal, LensChoice.closestFocusFromDiopters(c.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE)))
    }

    private fun largest(sizes: Array<Size>?, maxPixels: Long): Size? =
        sizes?.filter { it.width.toLong() * it.height <= maxPixels }?.maxByOrNull { it.width.toLong() * it.height }

    /** Opens the rear lens that suits [instrument] and starts the preview on [texture]. */
    @SuppressLint("MissingPermission")
    fun open(texture: SurfaceTexture, displayRotationDegrees: Int, instrument: Instrument) {
        camera.post {
            closeInternal()
            val token = ++generation
            if (!BuildConfig.CAPTURE_VALIDATION_ENABLED ||
                app.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED
            ) {
                ui { events.status("Camera is off in this build or permission is not granted.", false) }
                return@post
            }
            try {
                val manager = app.getSystemService(CameraManager::class.java)
                val lens = LensChoice.choose(instrument, rearLenses(manager)) ?: error("No rear camera")
                val chars = manager.getCameraCharacteristics(lens.id)
                lensId = lens.id
                minimumFocusDiopters = chars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
                manualFocus = minimumFocusDiopters > 0f &&
                    chars.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)?.contains(CameraMetadata.CONTROL_AF_MODE_OFF) == true
                previewFocus = null
                val sensor = chars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
                fieldOfView = Intrinsics.fieldOfViewDeg(
                    (chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.minOrNull() ?: 0f).toDouble(),
                    sensor?.let { max(it.width, it.height).toDouble() } ?: 0.0,
                )
                val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP) ?: error("Camera streams unavailable")
                val jpeg = largest(map.getOutputSizes(ImageFormat.JPEG), 12_000_000L) ?: error("JPEG unavailable")
                val aspect = jpeg.width.toDouble() / jpeg.height
                val previewSize = map.getOutputSizes(SurfaceTexture::class.java)
                    ?.filter { it.width <= 1920 && it.height <= 1080 }
                    ?.minWithOrNull(compareBy<Size>({ Math.abs(it.width.toDouble() / it.height - aspect) }, { -it.width.toLong() * it.height }))
                    ?: error("Preview unavailable")
                orientation = ((chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0) - displayRotationDegrees + 360) % 360
                activeArray = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
                val maxZoom = chars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 1f
                zoom = 1f
                texture.setDefaultBufferSize(previewSize.width, previewSize.height)
                val surface = Surface(texture).also { preview = it }
                val images = ImageReader.newInstance(jpeg.width, jpeg.height, ImageFormat.JPEG, 3).also { reader = it }
                images.setOnImageAvailableListener({ r -> onImage(r, token) }, camera)
                val steps = if (maxZoom >= 2f && activeArray != null) listOf(1f, 2f) else listOf(1f)
                ui { events.lens(lens, steps, previewSize) }
                manager.openCamera(lens.id, object : CameraDevice.StateCallback() {
                    override fun onOpened(d: CameraDevice) {
                        if (token != generation) { d.close(); return }
                        device = d
                        configure(d, surface, images, token)
                    }

                    override fun onDisconnected(d: CameraDevice) { d.close(); fail("Camera disconnected. Open it again.", token) }

                    override fun onError(d: CameraDevice, error: Int) { d.close(); fail("Camera unavailable (error $error).", token) }
                }, camera)
            } catch (e: Exception) {
                fail("Camera unavailable: ${e.message ?: "unknown error"}.", token)
            }
        }
    }

    @Suppress("DEPRECATION") // createCaptureSession(List) is the API 26 path; SessionConfiguration needs API 28.
    private fun configure(d: CameraDevice, surface: Surface, images: ImageReader, token: Int) {
        try {
            d.createCaptureSession(listOf(surface, images.surface), object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(s: CameraCaptureSession) {
                    if (token != generation) { s.close(); return }
                    session = s
                    if (repeatPreview()) ui { events.status("Live preview. Nothing is saved until you capture.", true) }
                    else fail("Preview failed.", token)
                }

                override fun onConfigureFailed(s: CameraCaptureSession) { s.close(); fail("Camera configuration failed.", token) }
            }, camera)
        } catch (e: Exception) {
            fail("Camera configuration failed.", token)
        }
    }

    private fun crop(): Rect? {
        val a = activeArray ?: return null
        if (zoom <= 1f) return null
        val w = (a.width() / zoom).toInt()
        val h = (a.height() / zoom).toInt()
        val x = a.left + (a.width() - w) / 2
        val y = a.top + (a.height() - h) / 2
        return Rect(x, y, x + w, y + h)
    }

    private fun repeatPreview(): Boolean {
        val d = device ?: return false
        val s = session ?: return false
        val p = preview ?: return false
        return runCatching {
            val request = d.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(p)
                set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
                set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                crop()?.let { set(CaptureRequest.SCALER_CROP_REGION, it) }
            }.build()
            s.setRepeatingRequest(request, object : CameraCaptureSession.CaptureCallback() {
                override fun onCaptureCompleted(session: CameraCaptureSession, request: CaptureRequest, result: TotalCaptureResult) {
                    previewFocus = result.get(CaptureResult.LENS_FOCUS_DISTANCE)
                }
            }, camera)
        }.isSuccess
    }

    /** Digital crop on the chosen lens (1x or 2x). Applies to preview and capture alike. */
    fun setZoom(value: Float) {
        camera.post {
            zoom = value.coerceIn(1f, 2f)
            repeatPreview()
        }
    }

    /**
     * Captures [count] standard JPEG originals in one burst; frames arrive through [Events.burst]. With
     * [focusDiopters] (one per frame) autofocus is switched off and each frame is taken at that manual focus
     * distance (a focus sweep, B21); otherwise continuous autofocus is used.
     */
    fun capture(count: Int, focusDiopters: List<Float>? = null) {
        camera.post {
            val token = generation
            val d = device
            val s = session
            val r = reader
            if (d == null || s == null || r == null || requested > 0) {
                ui { events.failed("Camera is not ready.") }
                return@post
            }
            collected = mutableListOf()
            focusValues = mutableListOf()
            requested = count
            ui { events.status("Hold steady…", false); events.progress(0, count) }
            val limit = Runnable { if (token == generation && requested > 0) { requested = 0; collected = mutableListOf(); ui { events.failed("Capture timed out. Try again.") }; repeatPreview() } }
            timeout = limit
            camera.postDelayed(limit, 10_000L + 2_000L * count)
            try {
                fun request(manualFocus: Float?) = d.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE).apply {
                    addTarget(r.surface)
                    set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
                    if (manualFocus == null) {
                        set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
                    } else {
                        set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_OFF)
                        set(CaptureRequest.LENS_FOCUS_DISTANCE, manualFocus)
                    }
                    set(CaptureRequest.JPEG_ORIENTATION, orientation)
                    set(CaptureRequest.JPEG_QUALITY, 95.toByte())
                    crop()?.let { set(CaptureRequest.SCALER_CROP_REGION, it) }
                }.build()
                val sweep = focusDiopters?.takeIf { it.size == count && minimumFocusDiopters > 0f }
                val requests = if (sweep == null) List(count) { request(null) } else sweep.map { request(it.coerceIn(0f, minimumFocusDiopters)) }
                s.captureBurst(requests, object : CameraCaptureSession.CaptureCallback() {
                    override fun onCaptureCompleted(session: CameraCaptureSession, request: CaptureRequest, result: TotalCaptureResult) {
                        if (token == generation && requested > 0) focusValues.add(result.get(CaptureResult.LENS_FOCUS_DISTANCE))
                    }

                    override fun onCaptureFailed(session: CameraCaptureSession, request: CaptureRequest, failure: CaptureFailure) {
                        if (token == generation && requested > 0) abortBurst("A frame failed to capture. Try again.")
                    }
                }, camera)
            } catch (e: Exception) {
                abortBurst("Capture failed. Try again.")
            }
        }
    }

    /**
     * B21: captures [count] frames across a short manual focus sweep centred on the current autofocus distance
     * (FocusSweep.around, a quarter of the focus distance in diopters either side, at least 0.5 D), for focus stacking.
     * Refused with a message when the lens cannot be focused manually.
     */
    fun captureFocusSweep(count: Int) {
        camera.post {
            val nearest = minimumFocusDiopters
            val centre = (previewFocus ?: nearest / 2f).toDouble()
            val sweep = if (manualFocus) FocusSweep.around(centre, nearest.toDouble(), 0.0, max(0.5, 0.25 * centre), count) else emptyList()
            if (sweep.size != count) {
                ui { events.failed("This lens cannot be focused manually, so a focus sweep is not possible. Use Stack instead.") }
                return@post
            }
            capture(count, sweep.map { it.toFloat() })
        }
    }

    private fun abortBurst(message: String) {
        timeout?.let { camera.removeCallbacks(it) }
        timeout = null
        requested = 0
        collected = mutableListOf()
        ui { events.failed(message) }
    }

    private fun onImage(r: ImageReader, token: Int) {
        val image = runCatching { r.acquireNextImage() }.getOrNull() ?: return
        image.use {
            if (token != generation || requested == 0) return
            val buffer = it.planes[0].buffer
            val bytes = ByteArray(buffer.remaining()).also { b -> buffer.get(b) }
            collected.add(bytes)
            val done = collected.size
            val total = requested
            ui { events.progress(done, total) }
            if (done >= total) {
                timeout?.let { t -> camera.removeCallbacks(t) }
                timeout = null
                val frames = collected.toList()
                // Results normally arrive before their images; a frame whose result is missing counts as "not reported".
                val focus = List(frames.size) { i -> focusValues.getOrNull(i) }
                val id = lensId
                val z = zoom
                val closest = minimumFocusDiopters
                val fov = fieldOfView
                requested = 0
                collected = mutableListOf()
                ui {
                    events.geometry(id, z, focus, closest, fov)
                    events.burst(frames)
                    events.status("Live preview. Nothing is saved until you capture.", true)
                }
            }
        }
    }

    private fun fail(message: String, token: Int) {
        if (token != generation) return
        closeInternal()
        ui { events.status(message, false) }
    }

    private fun closeInternal() {
        generation++
        timeout?.let { camera.removeCallbacks(it) }
        timeout = null
        requested = 0
        collected = mutableListOf()
        runCatching { session?.close() }
        session = null
        runCatching { device?.close() }
        device = null
        runCatching { reader?.close() }
        reader = null
        runCatching { preview?.release() }
        preview = null
    }

    fun close() {
        camera.post { closeInternal() }
    }

    /** Closes the camera and stops the camera thread. The object cannot be reused afterwards. */
    fun release() {
        camera.post { closeInternal(); thread.quitSafely() }
    }
}
