package com.microastra.foundation

/**
 * Layout contract while a camera is running. Live preview and the capture control share one screen that does not
 * scroll: safety banner, then the preview taking every remaining dp, then the capture bar. Mirrors
 * ios/Sources/CaptureLayout.swift. Pure values only, so the contract is unit-tested off-device.
 */
object CaptureLayout {
    enum class Mode { BROWSE, CAMERA }
    /** Smallest live preview the camera layout accepts, in dp. */
    const val MINIMUM_PREVIEW = 160f
    /** Capture bar: 72 dp shutter plus 8 dp above and below. */
    const val SHUTTER = 72f
    const val BAR = 88f
    const val SPACING = 10f

    /** Camera layout as soon as a camera is starting or running; browsing layout otherwise. */
    fun mode(active: Boolean, starting: Boolean): Mode = if (active || starting) Mode.CAMERA else Mode.BROWSE

    /** Height left for the live preview once the banner and capture bar are placed in [available] dp. */
    fun previewHeight(available: Float, banner: Float): Float {
        if (!available.isFinite() || !banner.isFinite() || available <= 0f || banner < 0f) return MINIMUM_PREVIEW
        return maxOf(MINIMUM_PREVIEW, available - banner - BAR - 2 * SPACING)
    }

    /** True when banner, preview and capture bar are all on screen together without scrolling. */
    fun fitsWithoutScrolling(available: Float, banner: Float): Boolean {
        if (!available.isFinite() || !banner.isFinite() || available <= 0f || banner < 0f) return false
        return banner + previewHeight(available, banner) + BAR + 2 * SPACING <= available + .5f
    }
}
