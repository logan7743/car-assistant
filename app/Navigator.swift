import AVFoundation
import MapKit

/// Turn-by-turn directions inside the Car app: follows the route, says each turn ahead of time, and finds a new route after a wrong turn.
final class Navigator: NSObject, ObservableObject {
    @Published private(set) var route: MKRoute?
    @Published private(set) var name = ""
    @Published private(set) var instruction = ""
    @Published private(set) var toTurn = 0.0        // metres
    @Published private(set) var left = 0.0          // metres to the destination
    @Published var muted = UserDefaults.standard.bool(forKey: "muteDirections") { didSet { UserDefaults.standard.set(muted, forKey: "muteDirections"); if muted { player?.stop() } } }
    var secondsLeft: Double { guard let route, route.distance > 0 else { return 0 }; return route.expectedTravelTime * min(1, left / route.distance) }
    var room: (Double) -> Bool = { _ in true }      // asks Claude to pause for this many seconds; false while the driver is speaking
    var onCall: () -> Bool = { false }
    /// A turn is seconds away, so nothing else should start talking.
    var turnSoon: Bool { route != nil && toTurn < max(60, speed * 9) }
    private var speed = 0.0
    var log: (String) -> Void = { _ in }

    struct Turn { let at: Double, text: String }    // distance along the route, and what to do there
    private(set) var turns = [Turn](), points = [MKMapPoint](), along = [Double]()
    private var progress = 0, stray = 0, said = Set<String>(), target: MKMapItem?, routing = false
    private var player: AVAudioPlayer?, voice = AVSpeechSynthesizer()

    func go(to item: MKMapItem, name: String, from here: CLLocation?, failed: @escaping (String) -> Void) {
        target = item; routing = true
        let r = MKDirections.Request(); r.source = here.map { MKMapItem(placemark: MKPlacemark(coordinate: $0.coordinate)) } ?? .forCurrentLocation()
        r.destination = item; r.transportType = .automobile
        MKDirections(request: r).calculate { reply, error in
            DispatchQueue.main.async {
                self.routing = false
                guard self.target === item else { return }   // cancelled or replaced meanwhile
                guard let best = reply?.routes.first else { return failed(error?.localizedDescription ?? "no route") }
                self.follow(best, name: name); if let here { self.update(here) }
            }
        }
    }
    func end() { target = nil; route = nil; name = ""; instruction = ""; turns = []; points = []; along = []; said = []; player?.stop() }

    private func follow(_ new: MKRoute, name: String) {
        points = []; along = []; turns = []; said = []; progress = 0; stray = 0; self.name = name
        for step in new.steps {
            let line = UnsafeBufferPointer(start: step.polyline.points(), count: step.polyline.pointCount)
            if !step.instructions.isEmpty { turns.append(Turn(at: along.last ?? 0, text: step.instructions)) }
            for p in line {
                if let last = points.last { let d = last.distance(to: p); if d < 0.5 { continue }; along.append(along[along.count - 1] + d) } else { along.append(0) }
                points.append(p)
            }
        }
        route = new; left = along.last ?? new.distance
        if let first = turns.first(where: { $0.at > 8 }) ?? turns.first { instruction = first.text; toTurn = first.at }   // shown until the car reaches the route
        log("following route, \(turns.count) turns, \(Int(left)) m")
    }

    /// Call on every location update.
    func update(_ here: CLLocation) {
        guard route != nil, points.count > 1 else { return }
        let p = MKMapPoint(here.coordinate)
        // Look a little back and well ahead of the last position, so a road that crosses itself doesn't confuse it.
        var best = (off: Double.infinity, at: 0.0, index: progress)
        for i in max(0, progress - 5)..<(points.count - 1) {
            if along[i] - along[progress] > 1500, best.off < 60 { break }
            let a = points[i], b = points[i + 1], dx = b.x - a.x, dy = b.y - a.y, len = dx * dx + dy * dy
            let t = len > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len)) : 0
            let off = MKMapPoint(x: a.x + dx * t, y: a.y + dy * t).distance(to: p)
            if off < best.off { best = (off, along[i] + (along[i + 1] - along[i]) * t, i) }
        }
        let accuracy = max(0, here.horizontalAccuracy)
        if best.off > 45 + accuracy {
            stray += 1
            if stray >= 4, !routing, let target { log("off the route, finding a new one"); stray = 0; go(to: target, name: name, from: here) { self.log("reroute failed: \($0)") } }
            return
        }
        stray = 0; progress = best.index; left = max(0, along[along.count - 1] - best.at)
        if left < 35 { say("You've arrived at \(name)."); log("arrived"); return end() }
        guard let next = turns.first(where: { $0.at > best.at + 8 }) else { instruction = "Arrive at \(name)"; toTurn = left; return }
        instruction = next.text; toTurn = next.at - best.at
        speed = max(0, here.speed); let key = "\(Int(next.at))"
        if toTurn < max(45, speed * 6) { if said.insert(key + "now").inserted { said.insert(key + "soon"); say(next.text + ".", urgent: true) } }
        else if toTurn < max(300, speed * 32), said.insert(key + "soon").inserted { say("In \(Self.spoken(toTurn)), \(next.text.prefix(1).lowercased() + next.text.dropFirst()).") }
    }

    static let miles = Locale.current.measurementSystem != .metric
    static func short(_ m: Double) -> String {
        if miles { let ft = m * 3.28084; return ft < 1000 ? "\(max(0, Int((ft / 50).rounded()) * 50)) ft" : String(format: m > 16000 ? "%.0f mi" : "%.1f mi", m / 1609.34) }
        return m < 1000 ? "\(Int((m / 10).rounded()) * 10) m" : String(format: "%.1f km", m / 1000)
    }
    static func spoken(_ m: Double) -> String {
        guard miles else { return m < 950 ? "\(max(50, Int((m / 50).rounded()) * 50)) meters" : String(format: "%.1f kilometers", m / 1000) }
        let mi = m / 1609.34
        if mi < 0.18 { return "\(max(100, Int((m * 3.28084 / 100).rounded()) * 100)) feet" }
        if mi < 0.38 { return "a quarter mile" }; if mi < 0.63 { return "half a mile" }; if mi < 0.88 { return "three quarters of a mile" }
        return mi < 1.3 ? "one mile" : String(format: "%.0f miles", mi)
    }
    static func symbol(_ text: String) -> String {
        let t = text.lowercased()
        if t.contains("u-turn") { return "arrow.uturn.left" }
        if t.contains("roundabout") || t.contains("traffic circle") { return "arrow.triangle.turn.up.right.circle" }
        if t.contains("arrive") || t.contains("destination") { return "flag.checkered" }
        if t.contains("merge") { return "arrow.triangle.merge" }
        let l = t.range(of: "\\bleft\\b", options: .regularExpression)?.lowerBound, r = t.range(of: "\\bright\\b", options: .regularExpression)?.lowerBound
        let side: Bool? = l == nil && r == nil ? nil : r == nil || (l != nil && l! < r!)   // true is left; whichever word comes first wins
        if t.contains("exit") || t.contains("keep") || t.contains("slight") || t.contains("bear") { return side == true ? "arrow.up.left" : "arrow.up.right" }
        return side == nil ? "arrow.up" : side! ? "arrow.turn.up.left" : "arrow.turn.up.right"
    }

    /// Spoken in Claude's voice when it arrives in time, otherwise in the phone's own. Claude pauses for it.
    /// On a call only the turn itself is spoken, quietly. While the driver is talking there is just a sound.
    func say(_ text: String, urgent: Bool = false) {
        log("direction: \(text)")
        guard !muted, urgent || !onCall() else { return }
        Task { @MainActor in
            let audio = await Self.speech(text), p = audio.flatMap { try? AVAudioPlayer(data: $0) }
            guard !self.muted else { return }
            guard self.room((p?.duration ?? Double(text.count) * 0.075) + 0.4) else { return AudioServicesPlaySystemSound(1057) }
            if let p { self.player = p; p.volume = self.onCall() ? 0.35 : 1; if p.play() { return } }
            let words = AVSpeechUtterance(string: text); words.volume = self.onCall() ? 0.35 : 1; self.voice.speak(words)
        }
    }
    private static func speech(_ text: String) async -> Data? { await Brain.post("/speak", ["text": text], wait: 2.5) }
}
