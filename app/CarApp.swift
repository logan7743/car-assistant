import CoreImage
import IOSurface
import MapKit
import SwiftUI

@main struct CarApp: App {
    @StateObject private var car = Assistant()
    @StateObject private var music = NowPlaying()
    var body: some Scene {
        WindowGroup {
            Dashboard().environmentObject(car).environmentObject(music).environmentObject(car.directions)
                .preferredColorScheme(.dark).persistentSystemOverlays(.hidden).defersSystemGestures(on: .all).statusBarHidden()
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if UIApplication.shared.applicationState == .active { Phone.dock(true) } }
                }
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true; car.start(); music.start() }
                #if DEVTOOLS
                .onOpenURL { DevTools.open($0, car) }
                #endif
        }
    }
}

extension Color {
    static let night = Color(red: 0.03, green: 0.05, blue: 0.08)
    static let panel = Color(red: 0.09, green: 0.12, blue: 0.17).opacity(0.9)   // blur over a live map is redrawn every frame
    static let ember = Color(red: 1.0, green: 0.55, blue: 0.30)
    static let rose = Color(red: 0.96, green: 0.36, blue: 0.48)
    static let tide = Color(red: 0.22, green: 0.62, blue: 0.78)
}

struct Dashboard: View {
    @EnvironmentObject var car: Assistant
    @EnvironmentObject var music: NowPlaying
    @EnvironmentObject var directions: Navigator
    @State private var welcome = true
    private var talking: Bool { [.listening, .thinking, .speaking].contains(car.state) }

    var body: some View {
        GeometryReader { g in
            let upright = g.size.height > g.size.width
            ZStack {
                CarMap(location: car.location, heading: car.heading, route: directions.route, upright: upright).ignoresSafeArea()
                    .scaleEffect(welcome ? 1.12 : 1)
                LinearGradient(stops: [.init(color: .night.opacity(0.92), location: 0), .init(color: .night.opacity(0), location: upright ? 0.34 : 0.5)],
                               startPoint: upright ? .top : .leading, endPoint: upright ? .bottom : .trailing).ignoresSafeArea().allowsHitTesting(false)
                Color.night.opacity(welcome ? 0.94 : talking ? 0.45 : 0).ignoresSafeArea().allowsHitTesting(false)
                VoiceGlow(state: car.state, meter: car.meter).ignoresSafeArea().allowsHitTesting(false)

                if welcome {
                    Welcome(name: Bundle.main.infoDictionary?["DriverName"] as? String ?? "").transition(.opacity.combined(with: .scale(scale: 1.06)))
                } else {
                    if upright { tall } else { wide }
                    if talking || car.state == .blocked {
                        Conversation().padding(.horizontal, 24).padding(.bottom, upright ? 60 : 0).transition(.opacity.combined(with: .offset(y: 14)))
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .foregroundColor(.white)
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: talking)
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: directions.route)
        .animation(.easeInOut(duration: 0.9), value: welcome)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { welcome = false } }
    }
    /// Phone on its side: everything down the left, map on the right.
    private var wide: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if directions.route != nil && !talking { TurnCard(); Spacer(minLength: 0); TripCard() } else { Clock(); Spacer(minLength: 0) }
                if !talking && !music.title.isEmpty { MusicCard() }
            }
            .frame(width: 300, alignment: .leading).transition(.move(edge: .leading).combined(with: .opacity))
            Spacer()
            VStack(alignment: .trailing) { Speed(location: car.location); Spacer(); TalkButton(active: talking, tap: car.tapTalk) }
        }
        .padding(.vertical, 18).padding(.horizontal, 10)
    }
    /// Phone upright: turn or clock on top, map in the middle, cards at the bottom.
    private var tall: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                if directions.route != nil && !talking { TurnCard() } else { Clock(); Spacer() }
                if directions.route == nil { Speed(location: car.location) }
            }
            Spacer()
            HStack(alignment: .bottom) { if directions.route != nil { Speed(location: car.location) }; Spacer(); TalkButton(active: talking, tap: car.tapTalk) }
            if !talking {
                if directions.route != nil { TripCard() }
                if !music.title.isEmpty { MusicCard() }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

/// The next turn, big enough to read at a glance.
struct TurnCard: View {
    @EnvironmentObject var directions: Navigator
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: Navigator.symbol(directions.instruction)).font(.system(size: 44, weight: .bold)).frame(width: 60)
            VStack(alignment: .leading, spacing: 0) {
                Text(Navigator.short(directions.toTurn)).font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit()
                Text(directions.instruction).font(.system(size: 18, weight: .semibold, design: .rounded)).lineLimit(2).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(14).background(LinearGradient(colors: [.ember, .rose], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

struct Clock: View {
    var body: some View {
        TimelineView(.everyMinute) { t in
            VStack(alignment: .leading, spacing: 0) {
                Text(t.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()))
                    .font(.system(size: 68, weight: .medium, design: .rounded)).monospacedDigit().kerning(-1.5)
                Text(t.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(.system(size: 17, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7))
            }
        }
    }
}

struct Speed: View {
    let location: CLLocation?
    private let miles = Locale.current.measurementSystem != .metric
    var body: some View {
        let speed = max(0, location?.speed ?? 0) * (miles ? 2.23694 : 3.6)
        if speed >= 3 {
            VStack(spacing: -4) {
                Text("\(Int(speed.rounded()))").font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(miles ? "mph" : "km/h").font(.system(size: 14, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7))
            }
            .frame(width: 88, height: 88).background(Color.panel, in: Circle())
        }
    }
}

struct TalkButton: View {
    let active: Bool, tap: () -> Void
    var body: some View {
        Button(action: tap) {
            Image(systemName: active ? "xmark" : "waveform").font(.system(size: 30, weight: .semibold))
                .frame(width: 84, height: 84)
                .background(active ? AnyShapeStyle(Color.panel)
                            : AnyShapeStyle(LinearGradient(colors: [.ember, .rose], startPoint: .topLeading, endPoint: .bottomTrailing)), in: Circle())
                .shadow(color: active ? .clear : .rose.opacity(0.5), radius: 18, y: 6)
        }
        .buttonStyle(Press()).accessibilityLabel(active ? "Stop" : "Talk to Claude")
    }
}
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.92 : 1).animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct Conversation: View {
    @EnvironmentObject var car: Assistant
    var body: some View {
        VStack(spacing: 14) {
            if !car.heardText.isEmpty {
                Text(car.heardText).font(.system(size: 20, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.65)).lineLimit(2)
            }
            Text(main).font(.system(size: 30, weight: .semibold, design: .rounded)).lineLimit(5).minimumScaleFactor(0.6)
                .id(main).transition(.opacity)
        }
        .multilineTextAlignment(.center).frame(maxWidth: 520).padding(.bottom, 30)
        .animation(.easeOut(duration: 0.25), value: main).allowsHitTesting(false)
    }
    private var main: String {
        if !car.answer.isEmpty { return car.answer }
        return car.state == .listening ? (car.heardText.isEmpty ? "I'm listening" : "") : "One moment"
    }
}

struct TripCard: View {
    @EnvironmentObject var directions: Navigator
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(directions.name).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                Text(Date().addingTimeInterval(directions.secondsLeft).formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 24, weight: .semibold, design: .rounded)).foregroundColor(.ember)
                Text("\(max(1, Int(directions.secondsLeft / 60))) min, \(Navigator.short(directions.left))")
                    .font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            button(directions.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", directions.muted ? "Turn spoken directions on" : "Turn spoken directions off") { directions.muted.toggle() }
            button("xmark", "End route", action: directions.end)
        }.card()
    }
    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 17, weight: .bold)).frame(width: 48, height: 48).background(.white.opacity(0.12), in: Circle()) }
            .buttonStyle(Press()).accessibilityLabel(label)
    }
}

struct MusicCard: View {
    @EnvironmentObject var music: NowPlaying
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let cover = music.cover { Image(uiImage: cover).resizable().scaledToFill() }
                else { Image(systemName: "music.note").font(.title2).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.1)) }
            }.frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(music.title).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1)
                Text(music.artist).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: music.toggle) { Image(systemName: music.playing ? "pause.fill" : "play.fill").font(.system(size: 24)).frame(width: 44, height: 58) }
                .buttonStyle(Press()).accessibilityLabel(music.playing ? "Pause" : "Play")
            Button(action: music.skip) { Image(systemName: "forward.fill").font(.system(size: 20)).frame(width: 40, height: 58) }
                .buttonStyle(Press()).accessibilityLabel("Next")
        }.card()
    }
}
extension View {
    func card() -> some View { padding(12).background(Color.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous)) }
}

/// The light along the bottom edge: calm when idle, rising with whoever is talking.
/// Soft gradient layers moved by Core Animation, so the graphics chip does the work and idle costs nothing.
struct VoiceGlow: UIViewRepresentable {
    let state: CarState, meter: Meter
    func makeUIView(context: Context) -> Glow { Glow(meter) }
    func updateUIView(_ view: Glow, context: Context) { view.show(state) }

    final class Glow: UIView {
        private let meter: Meter, band = CALayer(), blobs: [CAGradientLayer]
        private var link: CADisplayLink?, base: CGFloat = 0.1, rise: CGFloat = 0.1, state: CarState?
        init(_ meter: Meter) {
            self.meter = meter
            blobs = [Color.tide, .rose, .ember, .rose, .tide].map { color in
                let layer = CAGradientLayer(); layer.type = .radial
                layer.colors = [0.85, 0.5, 0.16, 0].map { UIColor(color).withAlphaComponent($0).cgColor }
                layer.locations = [0, 0.35, 0.7, 1]; layer.startPoint = CGPoint(x: 0.5, y: 0.5); layer.endPoint = CGPoint(x: 1, y: 1)
                return layer
            }
            super.init(frame: .zero)
            isUserInteractionEnabled = false; band.anchorPoint = CGPoint(x: 0.5, y: 1); layer.addSublayer(band); blobs.forEach(band.addSublayer)
        }
        required init?(coder: NSCoder) { nil }
        override func layoutSubviews() {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let w = bounds.width, h = bounds.height
            band.bounds = bounds; band.position = CGPoint(x: w / 2, y: h)
            for (i, blob) in blobs.enumerated() {
                blob.bounds = CGRect(x: 0, y: 0, width: w * 0.5, height: h * 1.7)
                blob.position = CGPoint(x: w * (CGFloat(i) + 0.5) / 5, y: h)
            }
            band.transform = CATransform3DMakeScale(1, rise, 1)
            CATransaction.commit()
        }
        func show(_ new: CarState) {
            guard new != state else { return }
            state = new
            switch new { case .listening: base = 0.42; case .thinking: base = 0.36; case .speaking: base = 0.48; default: base = 0.12 }
            let moving = [.listening, .thinking, .speaking].contains(new)
            for (i, blob) in blobs.enumerated() {
                blob.removeAnimation(forKey: "drift")
                guard moving else { continue }
                let drift = CABasicAnimation(keyPath: "transform.translation.x")
                drift.fromValue = -40; drift.toValue = 40; drift.autoreverses = true; drift.repeatCount = .infinity
                drift.duration = (new == .thinking ? 0.8 : 2.2) + Double(i) * 0.23; drift.timeOffset = Double(i) * 0.9
                drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); blob.add(drift, forKey: "drift")
            }
            band.opacity = moving ? 1 : 0.7
            if link == nil {
                let l = CADisplayLink(target: self, selector: #selector(step)); l.preferredFrameRateRange = .init(minimum: 24, maximum: 30, preferred: 30)
                l.add(to: .main, forMode: .common); link = l
            }
        }
        @objc private func step() {
            let still = ![.listening, .thinking, .speaking].contains(state ?? .waiting)
            rise += (base - rise) * 0.16
            CATransaction.begin(); CATransaction.setDisableActions(true)
            band.transform = CATransform3DMakeScale(1, rise + (still ? 0 : meter.next() * 0.42), 1)
            CATransaction.commit()
            if still && abs(base - rise) < 0.003 { link?.invalidate(); link = nil }
        }
    }
}

struct CarMap: UIViewRepresentable {
    let location: CLLocation?, heading: Double, route: MKRoute?, upright: Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(); map.delegate = context.coordinator
        let look = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        look.showsTraffic = true; look.pointOfInterestFilter = MKPointOfInterestFilter(including: [.gasStation, .evCharger, .parking])
        map.preferredConfiguration = look
        map.showsUserLocation = true; map.showsCompass = false; map.tintColor = UIColor(.ember)
        for g in [UIPanGestureRecognizer(), UIPinchGestureRecognizer()] {
            g.addTarget(context.coordinator, action: #selector(Coordinator.touched)); g.delegate = context.coordinator; map.addGestureRecognizer(g)
        }
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        map.layoutMargins = upright ? UIEdgeInsets(top: 160, left: 0, bottom: 200, right: 0) : UIEdgeInsets(top: 0, left: 310, bottom: 0, right: 0)
        if route !== c.shown {
            c.shown = route; map.removeOverlays(map.overlays)
            if let route { map.addOverlay(route.polyline, level: .aboveRoads) }
        }
        guard let here = location, Date().timeIntervalSince(c.lastTouch) > 8 else { return }
        if let last = c.lastPlace, last.distance(from: here) < 2, abs(c.lastHeading - heading) < 3 { return }
        let first = c.lastPlace == nil
        c.lastPlace = here; c.lastHeading = heading
        // Aim ahead of the car, so more of the road in front is visible.
        let camera = MKMapCamera(lookingAtCenter: here.coordinate.ahead(180, heading), fromDistance: 900 + max(0, here.speed) * 28, pitch: 58, heading: heading)
        if first { map.camera = camera } else { UIView.animate(withDuration: 1, delay: 0, options: [.curveLinear, .allowUserInteraction]) { map.camera = camera } }
    }
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var shown: MKRoute?, lastTouch = Date.distantPast, lastPlace: CLLocation?, lastHeading = 0.0
        @objc func touched() { lastTouch = Date(); if lastPlace != nil { lastHeading = -999 } }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let line = MKGradientPolylineRenderer(overlay: overlay)
            line.setColors([UIColor(.ember), UIColor(.rose)], locations: [0, 1]); line.lineWidth = 9; line.lineCap = .round
            return line
        }
    }
}
extension CLLocationCoordinate2D {
    func ahead(_ meters: Double, _ degrees: Double) -> CLLocationCoordinate2D {
        let a = degrees * .pi / 180
        return .init(latitude: latitude + meters * cos(a) / 111_000, longitude: longitude + meters * sin(a) / (111_000 * max(0.01, cos(latitude * .pi / 180))))
    }
}

#if DEVTOOLS
/// car://ask?text=... and car://shot, for testing over the cable. Left out of normal builds.
enum DevTools {
    static func open(_ url: URL, _ car: Assistant) {
        let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value ?? ""
        if url.host == "ask" { car.send(text) }
        if url.host == "shot" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: shoot) }
    }
    private static func shoot() {
        let dir = "/var/mobile/Library/Caches/"
        typealias Render = @convention(c) (UInt32, CFString, IOSurfaceRef, Int32, Int32) -> Void
        var drawn: UIImage?, how = "none"
        let size = UIScreen.main.nativeBounds.size, w = Int(size.width), h = Int(size.height)
        let rgba: [CFString: Any] = [kIOSurfaceWidth: w, kIOSurfaceHeight: h, kIOSurfaceBytesPerElement: 4,
                                     kIOSurfaceBytesPerRow: (w * 4 + 63) / 64 * 64, kIOSurfacePixelFormat: 0x42475241]
        if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CARenderServerRenderDisplay"), let surface = IOSurfaceCreate(rgba as CFDictionary) {
            unsafeBitCast(f, to: Render.self)(0, "LCD" as CFString, surface, 0, 0)
            let raw = CIImage(ioSurface: surface)
            if let cg = CIContext().createCGImage(raw, from: raw.extent) { drawn = UIImage(cgImage: cg); how = "display" }
        }
        if drawn == nil, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first {
            drawn = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }; how = "window"
        }
        try? drawn?.pngData()?.write(to: URL(fileURLWithPath: dir + "car-shot.png"))
        try? "state \(UIApplication.shared.applicationState.rawValue) capture \(how)"
            .write(toFile: dir + "car-shot.txt", atomically: true, encoding: .utf8)
    }
}
#endif
