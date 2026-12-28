import AVFoundation
import MapKit
import SwiftUI

@main struct CarApp: App {
    @StateObject private var car = Assistant()
    @StateObject private var music = NowPlaying()
    @StateObject private var phone = MainPhone()
    var body: some Scene {
        WindowGroup {
            Dashboard().environmentObject(car).environmentObject(music).environmentObject(car.directions).environmentObject(phone)
                .preferredColorScheme(.dark).persistentSystemOverlays(.hidden).defersSystemGestures(on: .all).statusBarHidden()
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    car.wokenByHand()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if UIApplication.shared.applicationState == .active, !car.parked { Phone.dock(true) } }
                }
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true; music.start()
                    phone.heard = music.heard; phone.names = { [weak car] in car?.names = $0 }; phone.arrived = { [weak car] in car?.arrived($0) }
                    car.call = { [weak phone] in phone?.call ?? .init() }; car.answerCall = { [weak phone] in phone?.answer() }; car.declineCall = { [weak phone] in phone?.hangUp() }
                    phone.start(); car.start()
                }
                #if DEVTOOLS
                .onOpenURL { DevTools.open($0, car, phone) }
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
    @EnvironmentObject var phone: MainPhone
    @State private var welcome = true
    /// Directions keep the screen once you are talking; the call moves into a bar.
    private var fullCall: Bool { phone.call.on && (directions.route == nil || phone.call.state != "in a call") }
    @State private var moving = false
    /// Nothing else wants the screen, so a little friend may have it.
    private var free: Bool { !welcome && !talking && !car.parked && car.state != .blocked && directions.route == nil && !phone.call.on && car.unread.isEmpty }
    /// Two limits with a gap between them, so creeping in traffic doesn't make it jump back and forth.
    private var pace: Int { let v = car.location?.speed ?? 0; return v > 2.5 ? 2 : v < 1 ? 0 : 1 }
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
                    if free && !moving {
                        let edge = g.safeAreaInsets, full = CGSize(width: g.size.width + edge.leading + edge.trailing, height: g.size.height + edge.top + edge.bottom)   // the whole glass is its stage
                        Buddy(calm: false, size: upright ? min(340, g.size.width - 30) : min(320, g.size.height - 30), stage: full, home: CGSize(width: upright ? 0 : 95, height: 0))
                            .frame(width: g.size.width, height: g.size.height).offset(x: (edge.trailing - edge.leading) / 2, y: (edge.bottom - edge.top) / 2)
                            .transition(.asymmetric(insertion: .identity, removal: .opacity))
                    }
                    if upright { tall } else { wide }
                    if fullCall && !talking { CallScreen(upright: upright).transition(.opacity) }
                    else if !car.unread.isEmpty && !phone.call.on {
                        TextBanner(texts: car.unread, read: { car.readTexts(car.unread) }, close: car.forgetTexts)
                            .padding(16).padding(.top, upright ? 128 : 0)   // under the clock or the next turn, never over it
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: upright ? .top : .topTrailing).transition(.move(edge: .top).combined(with: .opacity))
                            .task(id: car.unread) { try? await Task.sleep(nanoseconds: 45_000_000_000); if !Task.isCancelled { car.forgetTexts() } }
                    }
                    if !fullCall && !talking { Waiting().padding(.bottom, upright ? 130 : 26).padding(.leading, upright ? 0 : 230).frame(maxHeight: .infinity, alignment: .bottom) }
                    if talking || car.state == .blocked {
                        Conversation().padding(.horizontal, 24).padding(.leading, !upright && directions.route != nil ? 310 : 0).padding(.trailing, !upright && directions.route != nil ? 84 : 0).padding(.bottom, upright ? 60 : 0).transition(.opacity.combined(with: .offset(y: 14)))
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .foregroundColor(.white)
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: talking)
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: directions.route)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: phone.call)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: car.unread)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: car.working === nil)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: car.ready.count)
        .onChange(of: music.playing) { Buddy.Turn.shared.dancing = $0 }
        .onChange(of: phone.call.ringing) { if $0 { car.callRings() } }
        .onChange(of: phone.call.state == "in a call") { if $0 { car.callRings() } }   // a call made or answered on the main phone may never ring here
        .onChange(of: phone.call.on) { if !$0 { car.callEnded() } }
        .animation(.easeInOut(duration: 0.9), value: welcome)
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: free)
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: moving)
        .task(id: pace) {
            if pace == 2 { moving = true } else if pace == 0, moving, (try? await Task.sleep(nanoseconds: 4_000_000_000)) != nil { moving = false }
        }
        .overlay { if car.parked { Color.black.ignoresSafeArea().onTapGesture(perform: car.wokenByHand) } }   // black costs an OLED screen nothing
        .onChange(of: car.parked) { if !$0 { greet() } }
        .onAppear(perform: greet)
    }
    private func greet() { welcome = true; Buddy.Turn.shared.arrive(); DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { welcome = false } }
    /// Phone on its side: everything down the left, map on the right.
    private var wide: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if directions.route != nil { TurnCard(); Spacer(minLength: 0); if !talking { TripCard() } } else { if !talking { Clock() }; Spacer(minLength: 0); if free && moving { Buddy(calm: true, size: music.title.isEmpty ? 150 : 100).transition(.opacity); Spacer(minLength: 0) } }
                if phone.call.on { CallBar() } else if !talking && !music.title.isEmpty { MusicCard() }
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
                if directions.route != nil { TurnCard() } else { Clock(); Spacer() }
                if directions.route == nil { Speed(location: car.location) }
            }
            Spacer()
            HStack(alignment: .bottom) { if directions.route != nil { Speed(location: car.location) } else if free && moving { Buddy(calm: true, size: 130).transition(.opacity) }; Spacer(); TalkButton(active: talking, tap: car.tapTalk) }
            if !talking {
                if directions.route != nil { TripCard() }
                if !phone.call.on && !music.title.isEmpty { MusicCard() }
            }
            if phone.call.on { CallBar() }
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
    private static let time: DateFormatter = { let f = DateFormatter(); f.dateFormat = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") == true ? "h:mm" : "H:mm"; return f }()
    var body: some View {
        TimelineView(.everyMinute) { t in
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.time.string(from: t.date))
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
        if car.state == .speaking, let label = car.label { return label }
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
            // Bluetooth sends no cover art, so without one the title gets the room.
            if let cover = music.cover { Image(uiImage: cover).resizable().scaledToFill().frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
            VStack(alignment: .leading, spacing: 2) {
                Text(music.title).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(2)
                Text(music.artist).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7)).lineLimit(1)
            }.padding(.leading, music.cover == nil ? 6 : 0)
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
    /// Apple's terms ask apps to show its map label, so it stays unless the owner turns it off in .env.
    private final class Map: MKMapView {
        private let plain = Bundle.main.infoDictionary?["HideMapLabel"] as? Bool ?? false
        private func tidy() { if plain { for v in subviews where ["Logo", "Attribution"].contains(where: String(describing: type(of: v)).contains) { v.isHidden = true; v.layer.opacity = 0 } } }
        override func didAddSubview(_ v: UIView) { super.didAddSubview(v); tidy() }
        override func layoutSubviews() { super.layoutSubviews(); tidy() }
    }
    let location: CLLocation?, heading: Double, route: MKRoute?, upright: Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MKMapView {
        let map = Map(); map.delegate = context.coordinator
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
        map.layoutMargins = upright ? UIEdgeInsets(top: 160, left: 0, bottom: route == nil ? 200 : 330, right: 0) : UIEdgeInsets(top: 0, left: 310, bottom: 0, right: 0)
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
/// car://ask?text=..., car://hear?file=..., car://shot, car://turn?to=wide|tall, car://at?place=lat,lon and car://drive?speed=13, for testing over the cable. Left out of normal builds.
enum DevTools {
    static var pretending = false
    /// car://hear?file=/path/clip.wav plays a recording into the microphone's place, in real time and without a sound.
    final class Recording {
        private let lock = NSLock()
        private var file: AVAudioFile?
        func open(_ path: String) { lock.lock(); file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)); lock.unlock() }
        func next(for live: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
            lock.lock(); defer { lock.unlock() }
            guard let f = file else { return live }
            let n = AVAudioFrameCount(Double(live.frameLength) / live.format.sampleRate * f.processingFormat.sampleRate)
            guard f.framePosition < f.length, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n), (try? f.read(into: b, frameCount: n)) != nil else { file = nil; return live }
            return b
        }
    }
    static let sound = Recording()
    private static var timer: Timer?, gone = 0.0
    private static func be(_ c: CLLocationCoordinate2D, _ speed: Double, _ course: Double, _ car: Assistant) {
        car.locationManager(CLLocationManager(), didUpdateLocations: [CLLocation(coordinate: c, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, course: course, speed: speed, timestamp: Date())])
    }
    private static func drive(_ speed: Double, _ car: Assistant) {
        timer?.invalidate(); gone = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in
            let p = car.directions.points, a = car.directions.along
            guard let end = a.last, let i = a.lastIndex(where: { $0 <= gone }), i + 1 < p.count, gone < end else { t.invalidate(); return }
            let f = (gone - a[i]) / max(0.1, a[i + 1] - a[i]), x = MKMapPoint(x: p[i].x + (p[i + 1].x - p[i].x) * f, y: p[i].y + (p[i + 1].y - p[i].y) * f)
            be(x.coordinate, speed, (atan2(p[i + 1].x - p[i].x, p[i].y - p[i + 1].y) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360), car); gone += speed
        }
    }
    static func open(_ url: URL, _ car: Assistant, _ phone: MainPhone) {
        let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value ?? ""
        if url.host == "ask" { car.send(text) }
        if url.host == "hear" { sound.open(text) }
        if url.host == "call" { phone.pretending = text != "no call"; phone.show(.init(state: text, name: "Sam Rivera", number: "555 010 0199", seconds: text == "in a call" ? 75 : nil)) }
        if url.host == "text" { if text.isEmpty { car.forgetTexts() } else { car.arrived(.init(handle: UUID().uuidString, from: text)) } }
        if url.host == "at" { let n = text.split(separator: ",").compactMap { Double($0) }; if n.count == 2 { pretending = true; be(.init(latitude: n[0], longitude: n[1]), 0, 0, car) } }
        if url.host == "power" { car.pretendUnplugged = text == "off" ? true : nil; car.powerChanged() }
        if url.host == "buddy" { Buddy.Turn.shared.hidden = text == "none"; Buddy.Turn.shared.kind = Buddy.Kind(rawValue: text) ?? .plush }
        if url.host == "arrive" { Buddy.Turn.shared.arrive() }
        if url.host == "speed" { pretending = true; be(car.location?.coordinate ?? .init(latitude: 41.5868, longitude: -93.6250), Double(text) ?? 0, 0, car) }
        if url.host == "drive" { drive(Double(text) ?? 13, car) }
        if url.host == "turn", let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: text == "tall" ? .portrait : .landscapeRight)) { _ in }
        }
        if url.host == "shot" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: shoot) }
    }
    /// Draws the app's own layers at rest, without the map. tools/screen.m takes pictures of the real screen.
    private static func shoot() {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.windows.first else { return }
        let file = URL(fileURLWithPath: "/var/mobile/Library/Caches/car-shot.png")
        let small = UIGraphicsImageRendererFormat(); small.scale = 1.25
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: small).image { window.layer.render(in: $0.cgContext) }
        try? image.pngData()?.write(to: file)
    }
}
#endif
