#if os(iOS)
import Combine
import CoreLocation
import CoreMotion
import SwiftUI

/// B25 Sky screen (Telescope): what is up now from the person's location, computed on the phone by the shared engine,
/// and an optional "what is the phone pointing at" check using device motion. The location is typed or read once at
/// reduced accuracy, rounded to 0.1° and kept on this phone. Mirrors android/.../SkyScreen.kt.
struct SkyScreen: View {
    let accent: Color
    @Environment(\.colorScheme) private var scheme
    @AppStorage("sky.place") private var stored = ""
    @StateObject private var locator = SkyLocator()
    @StateObject private var motion = SkyMotion()
    @State private var entry = ""
    @State private var note = ""
    @State private var now = Date()
    @State private var sky: [SkyBridge.SkyObject] = []
    @State private var identification = ""
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    private let pointTick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var place: SkyLocation.Place? { SkyLocation.parse(stored) }

    private func setPlace(_ p: SkyLocation.Place?) {
        guard let p else { note = "Type latitude and longitude in decimal degrees, for example 51.5, -0.1."; return }
        stored = p.stored
        note = ""
    }

    private func refresh() {
        guard let p = place else { sky = []; return }
        let t = now.timeIntervalSince1970
        Task.detached(priority: .userInitiated) {
            let r = SkyBridge.objects(unixSeconds: t, latitudeDeg: p.latitudeDeg, longitudeDeg: p.longitudeDeg, minAltitudeDeg: -90, maxMagnitude: 4)
            await MainActor.run { sky = r.objects }
        }
    }

    private func identify() {
        guard motion.running, let p = place else { return }
        guard let d = motion.direction else { identification = motion.message; return }
        guard let radius = SkyPointing.radius(headingAccuracyDeg: motion.accuracyDeg) else { identification = SkyText.compassUnreliable; return }
        let r = SkyBridge.identify(unixSeconds: Date().timeIntervalSince1970, latitudeDeg: p.latitudeDeg, longitudeDeg: p.longitudeDeg,
                                   azimuthDeg: d.azimuthDeg, altitudeDeg: d.altitudeDeg, radiusDeg: radius)
        identification = SkyBridge.message(r, radiusDeg: radius) + (motion.magnetic ? " Heading is magnetic north; allow for local declination." : "")
    }

    var body: some View {
        let colors = BrandColors.resolve(scheme)
        let sun = sky.first { $0.kind == SkyBridge.sun }
        let up = sky.filter { $0.altitudeDeg >= 0 && $0.kind != SkyBridge.sun }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                CompactSafetyLine()
                GlassPanel(corner: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Your location").font(.subheadline.weight(.semibold)).foregroundColor(colors.text)
                        Text(place.map { "\($0.text) · kept on this phone, rounded to about 11 km" } ?? "Not set. Positions need your approximate location.")
                            .font(.caption).foregroundColor(colors.secondaryText)
                        TextField("Latitude, longitude", text: $entry).textFieldStyle(.roundedBorder).keyboardType(.numbersAndPunctuation)
                        HStack(spacing: 8) {
                            Button("Use typed") { setPlace(SkyLocation.parse(entry)) }.buttonStyle(.bordered).frame(maxWidth: .infinity, minHeight: 44)
                            Button("Use my location") { locator.request() }.buttonStyle(.bordered).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        if !note.isEmpty || !locator.message.isEmpty {
                            Text(note.isEmpty ? locator.message : note).font(.caption).foregroundColor(colors.text)
                        }
                    }
                    .padding(14)
                }
                if place != nil {
                    if let sun, sun.altitudeDeg > -6 {
                        Text(sun.altitudeDeg >= 0 ? "The Sun is up (\(SkyText.position(azimuthDeg: sun.azimuthDeg, altitudeDeg: sun.altitudeDeg))). Never point the phone at it."
                                                  : "Twilight: the Sun is just below the horizon. Stars will be hard to see.")
                            .font(.subheadline.weight(.semibold)).foregroundColor(Color(brandHex: colors.dark ? 0xFCD34D : 0x8A4C00))
                    }
                    SkyMapView(up: up, sun: sun, pointing: motion.running ? motion.direction : nil,
                               radiusDeg: motion.running ? SkyPointing.radius(headingAccuracyDeg: motion.accuracyDeg) : nil, accent: accent)
                        .aspectRatio(1, contentMode: .fit)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Sky map with \(up.count) objects above the horizon")
                    Text("Looking up: north at the top, east on the left. Dots are stars to magnitude 4; brighter stars are larger. \(InstrumentFormat.date(Int64(now.timeIntervalSince1970 * 1000))).")
                        .font(.caption).foregroundColor(colors.secondaryText)
                    GlassPanel(corner: 18) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("What is the phone pointing at?").font(.subheadline.weight(.semibold)).foregroundColor(colors.text)
                            Button {
                                if motion.running { motion.stop() } else { motion.start(trueNorth: locator.authorised) }
                                identification = ""
                            } label: {
                                Text(motion.running ? "Stop" : "Point the back of the phone at the sky").frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent).tint(accent)
                            if motion.running {
                                if let d = motion.direction {
                                    Text("Phone points \(SkyText.position(azimuthDeg: d.azimuthDeg, altitudeDeg: d.altitudeDeg))").font(.caption).foregroundColor(colors.secondaryText)
                                }
                                Text(identification).font(.subheadline).foregroundColor(colors.text).accessibilityAddTraits(.updatesFrequently)
                            }
                        }
                        .padding(14)
                    }
                    SectionLabel(text: "Up now").padding(.horizontal, 4).padding(.top, 4)
                    GlassPanel(corner: 18) {
                        VStack(alignment: .leading, spacing: 0) {
                            let listed = up.filter { $0.kind != SkyBridge.star } + Array(up.filter { $0.kind == SkyBridge.star }.prefix(10))
                            if listed.isEmpty {
                                Text("Nothing bright is above the horizon.").font(.subheadline).foregroundColor(colors.secondaryText).padding(14)
                            }
                            ForEach(Array(listed.enumerated()), id: \.offset) { i, o in
                                if i > 0 { Hairline() }
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(o.name).font(.body.weight(.medium)).foregroundColor(colors.text)
                                        Text(SkyText.position(azimuthDeg: o.azimuthDeg, altitudeDeg: o.altitudeDeg)).font(.caption).foregroundColor(colors.secondaryText)
                                    }
                                    Spacer()
                                    Text(SkyText.magnitude(o.magnitude)).font(.caption).foregroundColor(colors.secondaryText)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                Text(SkyText.limitations).font(.caption).foregroundColor(colors.secondaryText).padding(.bottom, 16)
            }
            .padding(16)
        }
        .onAppear { refresh() }
        .onDisappear { motion.stop() }
        .onReceive(tick) { now = $0; refresh() }
        .onReceive(pointTick) { _ in identify() }
        .onChange(of: stored) { _ in refresh() }
        .onReceive(locator.$place) { p in if let p { setPlace(p) } }
    }
}

/// Polar map of what is up; labels for the Moon, planets and the brightest stars.
private struct SkyMapView: View {
    let up: [SkyBridge.SkyObject]
    let sun: SkyBridge.SkyObject?
    let pointing: SkyPointing.Direction?
    let radiusDeg: Double?
    let accent: Color
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let caution = Color(brandHex: BrandColors.resolve(scheme).dark ? 0xFCD34D : 0x8A4C00)
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let r = size / 2 * 0.92
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let at: (Double, Double) -> CGPoint? = { az, alt in
                SkyMapProjection.project(azimuthDeg: az, altitudeDeg: alt).map { CGPoint(x: c.x + CGFloat($0.0) * r, y: c.y + CGFloat($0.1) * r) }
            }
            ZStack {
                Canvas { ctx, _ in
                    func circle(_ p: CGPoint, _ radius: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)) }
                    ctx.fill(circle(c, r), with: .color(Color(red: 0.043, green: 0.063, blue: 0.125)))
                    for alt in [30.0, 60.0] { ctx.stroke(circle(c, r * CGFloat((90 - alt) / 90)), with: .color(.white.opacity(0.12)), lineWidth: 1) }
                    ctx.stroke(circle(c, r), with: .color(accent.opacity(0.6)), lineWidth: 1.5)
                    for o in up.reversed() {
                        guard let p = at(o.azimuthDeg, o.altitudeDeg) else { continue }
                        let dot = CGFloat(SkyMapProjection.dot(o.magnitude)) * r
                        switch o.kind {
                        case SkyBridge.star: ctx.fill(circle(p, dot), with: .color(Color(red: 0.95, green: 0.96, blue: 1)))
                        case SkyBridge.moon: ctx.fill(circle(p, r * 0.04), with: .color(Color(red: 0.91, green: 0.89, blue: 0.78)))
                        default: ctx.fill(circle(p, max(dot, r * 0.018)), with: .color(Color(red: 1, green: 0.78, blue: 0.44)))
                        }
                    }
                    if let sun, let p = at(sun.azimuthDeg, sun.altitudeDeg) { ctx.stroke(circle(p, r * 0.05), with: .color(caution), lineWidth: 3) }
                    if let pointing, let p = at(pointing.azimuthDeg, max(pointing.altitudeDeg, 0)) {
                        ctx.stroke(circle(p, r * CGFloat((radiusDeg ?? 10) / 90)), with: .color(accent), lineWidth: 2.5)
                    }
                }
                ForEach(0..<4, id: \.self) { i in
                    let cardinal = [("N", 0.0, -1.06), ("S", 0.0, 1.06), ("E", -1.06, 0.0), ("W", 1.06, 0.0)][i]
                    Text(cardinal.0).font(.caption2.weight(.semibold)).foregroundColor(.white)
                        .position(x: c.x + CGFloat(cardinal.1) * r, y: c.y + CGFloat(cardinal.2) * r)
                }
                ForEach(Array(up.filter { $0.kind != SkyBridge.star || $0.magnitude < 1 }.enumerated()), id: \.offset) { _, o in
                    if let p = at(o.azimuthDeg, o.altitudeDeg) {
                        Text(o.name).font(.caption2.weight(.semibold))
                            .foregroundColor(o.kind == SkyBridge.star ? .white.opacity(0.8) : Color(red: 1, green: 0.84, blue: 0.54))
                            .fixedSize().position(x: p.x + 22, y: p.y - 9)
                    }
                }
                if let sun, let p = at(sun.azimuthDeg, sun.altitudeDeg) {
                    Text("Sun").font(.caption2.weight(.semibold)).foregroundColor(caution).position(x: p.x + 18, y: p.y - 9)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// One reduced-accuracy location fix on request. Nothing is tracked in the background.
final class SkyLocator: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published private(set) var place: SkyLocation.Place?
    @Published private(set) var message = ""
    var authorised: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    func request() {
        message = ""
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: message = "Location is off for MicroAstra. Type your location instead, or allow it in Settings."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if authorised { manager.requestLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        DispatchQueue.main.async { self.place = SkyLocation.place(latitudeDeg: l.coordinate.latitude, longitudeDeg: l.coordinate.longitude) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async { self.message = "No location fix. Type your location instead." }
    }
}

/// Device-motion attitude while the person checks what the phone points at. True north when location is allowed,
/// otherwise magnetic north (flagged). Accuracy from the magnetometer calibration.
final class SkyMotion: ObservableObject {
    private let manager = CMMotionManager()
    @Published private(set) var running = false
    @Published private(set) var direction: SkyPointing.Direction?
    @Published private(set) var accuracyDeg = -1.0
    @Published private(set) var magnetic = false
    @Published private(set) var message = "Waiting for the orientation sensor…"

    func start(trueNorth: Bool) {
        let frames = CMMotionManager.availableAttitudeReferenceFrames()
        let frame: CMAttitudeReferenceFrame
        if trueNorth && frames.contains(.xTrueNorthZVertical) { frame = .xTrueNorthZVertical; magnetic = false }
        else if frames.contains(.xMagneticNorthZVertical) { frame = .xMagneticNorthZVertical; magnetic = true }
        else { message = "This phone has no compass attitude, so pointing cannot be checked."; running = true; return }
        guard manager.isDeviceMotionAvailable else { message = "This phone has no orientation sensor, so pointing cannot be checked."; running = true; return }
        manager.deviceMotionUpdateInterval = 0.1
        running = true
        manager.startDeviceMotionUpdates(using: frame, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let m = motion.attitude.rotationMatrix
            // The magnetic and true-north frames share the axis layout (x north, y west, z up).
            self.direction = SkyPointing.fromIos([m.m11, m.m12, m.m13, m.m21, m.m22, m.m23, m.m31, m.m32, m.m33])
            self.accuracyDeg = SkyPointing.androidAccuracyDeg(Int(motion.magneticField.accuracy.rawValue) + 1)
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        running = false
        direction = nil
        accuracyDeg = -1
    }
}
#endif
