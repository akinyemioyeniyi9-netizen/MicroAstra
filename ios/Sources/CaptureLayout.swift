import Foundation

/// Layout contract while a camera is running. Live preview and the capture control share one screen that does not
/// scroll: safety banner, then the preview taking every remaining point, then the capture bar. Mirrors Android
/// CaptureLayout.kt. Pure values only, so the contract is unit-tested off-device.
public enum CaptureLayout {
    public enum Mode: Equatable { case browse, camera }
    /// Smallest live preview the camera layout accepts, in points.
    public static let minimumPreview = 160.0
    /// Capture bar: 72-point shutter plus 8 points above and below.
    public static let shutter = 72.0
    public static let bar = 88.0
    public static let spacing = 10.0

    /// Camera layout as soon as a camera is starting or running; browsing layout otherwise.
    public static func mode(active: Bool, starting: Bool) -> Mode { active || starting ? .camera : .browse }

    /// Height left for the live preview once the banner and capture bar are placed in `available` points.
    public static func previewHeight(available: Double, banner: Double) -> Double {
        guard available.isFinite, banner.isFinite, available > 0, banner >= 0 else { return minimumPreview }
        return max(minimumPreview, available - banner - bar - 2 * spacing)
    }

    /// True when banner, preview and capture bar are all on screen together without scrolling.
    public static func fitsWithoutScrolling(available: Double, banner: Double) -> Bool {
        guard available.isFinite, banner.isFinite, available > 0, banner >= 0 else { return false }
        return banner + previewHeight(available: available, banner: banner) + bar + 2 * spacing <= available + 0.5
    }
}
