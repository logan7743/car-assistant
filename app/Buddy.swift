import QuartzCore
import SwiftUI

/// Little friends for when nothing else is on the screen.
/// Stopped: a big one with the whole screen as its stage. It makes an entrance, performs, and every few minutes hands over to the next one.
/// Moving: a small one that only breathes and blinks.
struct Buddy: View {
    enum Kind: String, CaseIterable { case plush, pixel, window, driver }
    enum Reaction: String { case hello, goodbye, music, message, giggle }
    let calm: Bool
    var size: CGFloat = 120
    var stage: CGSize? = nil          // the free screen; without it the character stays in its own square
    var home = CGSize.zero            // where it rests, measured from the middle of the stage
    @ObservedObject private var turn = Turn.shared
    @ObservedObject private var closet = Closet.shared
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            if !turn.hidden { Stage(kind: turn.kind, mood: still ? .still : calm ? .calm : .playful, size: size, home: home, outfit: closet.outfit) }
        }
        .frame(width: stage?.width ?? size, height: stage?.height ?? size).allowsHitTesting(!calm && !still).accessibilityHidden(true)
        .onAppear { if calm { turn.simple() } }
        .task(id: calm) {
            while !calm, !still, (try? await Task.sleep(nanoseconds: 240_000_000_000)) != nil { turn.next() }
        }
    }
    /// In front of the mirror: it stays where it is, only fidgets a little, and shows off whatever it is given to wear.
    struct Fitting: View {
        let size: CGFloat
        @ObservedObject private var turn = Turn.shared
        @ObservedObject private var closet = Closet.shared
        @Environment(\.accessibilityReduceMotion) private var still
        var body: some View { Stage(kind: turn.kind, mood: still ? .still : .fitting, size: size, home: .zero, outfit: closet.outfit).frame(width: size, height: size).accessibilityHidden(true) }
    }
    /// Whose turn it is, remembered so that each drive starts with a new one. Also the way in for the rest of the app.
    final class Turn: ObservableObject {
        static let shared = Turn()
        @Published var kind: Kind { didSet { UserDefaults.standard.set(kind.rawValue, forKey: "buddy") } }
        /// The one the driver picked. Without one they take turns.
        @Published var pinned: Kind? { didSet { UserDefaults.standard.set(pinned?.rawValue, forKey: "buddyPinned"); if let pinned, kind != pinned { kind = pinned } } }
        @Published var hidden = false   // to measure what they cost, and while the wardrobe is open
        var dancing = false             // music is playing: every other performance is a dance
        fileprivate weak var host: Host?
        fileprivate var grand = true, seen = Date.distantPast
        private init() { kind = Kind(rawValue: UserDefaults.standard.string(forKey: "buddy") ?? "") ?? .driver; pinned = Kind(rawValue: UserDefaults.standard.string(forKey: "buddyPinned") ?? ""); next() }
        func next() { if let pinned { if kind != pinned { kind = pinned }; return }; let all = Kind.allCases; kind = all[(all.firstIndex(of: kind)! + 1) % all.count] }
        /// The toy window and the car are too detailed to be small, unless the driver wants one of them and no other.
        func simple() { if pinned != nil { return }; if kind == .window { kind = .plush } else if kind == .driver { kind = .pixel } }
        /// Someone just got in: the next appearance is the full entrance. Otherwise it only pops back up.
        func arrive() { grand = true }
        func react(_ what: Reaction) { host?.react(what) }
    }

    private struct Stage: UIViewRepresentable {
        let kind: Kind, mood: BuddyFigure.Mood, size: CGFloat, home: CGSize, outfit: Outfit
        func makeUIView(context: Context) -> Host { Host() }
        func updateUIView(_ view: Host, context: Context) { view.set(kind, mood, size, home, outfit) }
        static func dismantleUIView(_ view: Host, coordinator: ()) { view.end() }
    }
    static func figure(_ kind: Kind) -> BuddyFigure {
        switch kind { case .plush: return PlushBlock(); case .pixel: return PixelBlock(); case .window: return ToyWindow(); case .driver: return LittleDriver() }
    }
    final class Host: UIView {
        private(set) var figure: BuddyFigure?
        private var kind: Kind?, mood = BuddyFigure.Mood.still, size: CGFloat = 0, home = CGSize.zero, outfit = Outfit()
        private var leaving: BuddyFigure?, swap: DispatchWorkItem?, away = UIApplication.shared.applicationState == .background
        init() {
            super.init(frame: .zero)
            // Core Animation drops everything in the background, and this app keeps running there.
            NotificationCenter.default.addObserver(self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(back), name: UIApplication.willEnterForegroundNotification, object: nil)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        }
        required init?(coder: NSCoder) { nil }
        fileprivate func set(_ kind: Kind, _ mood: BuddyFigure.Mood, _ size: CGFloat, _ home: CGSize, _ outfit: Outfit) {
            let moodChanged = mood != self.mood, moved = size != self.size || home != self.home
            self.mood = mood; self.size = size; self.home = home
            if outfit != self.outfit { self.outfit = outfit; figure?.wear(outfit); setNeedsLayout() }
            if moved { setNeedsLayout() }
            if kind != self.kind { self.kind = kind; change() } else if moodChanged { refresh() }
        }
        /// The old one makes its exit, then the new one its entrance.
        private func change() {
            finishSwap()
            guard let old = figure, mood == .playful, window != nil, !away, old.ready else { figure?.leave(); figure = nil; bring(); return }
            leaving = old; figure = nil
            let work = DispatchWorkItem { [weak self] in self?.finishSwap(); Turn.shared.grand = true; self?.bring() }
            swap = work; DispatchQueue.main.asyncAfter(deadline: .now() + old.exit(), execute: work)
        }
        private func finishSwap() { swap?.cancel(); swap = nil; leaving?.leave(); leaving = nil }
        private func bring() {
            guard let kind else { return }
            let new = Buddy.figure(kind); new.wear(outfit); figure = new; layer.addSublayer(new.root); setNeedsLayout(); refresh()
        }
        fileprivate func end() { finishSwap(); figure?.stop() }
        @objc private func left() { away = true; refresh() }
        @objc private func back() { away = false; refresh() }
        override func didMoveToWindow() { super.didMoveToWindow(); refresh() }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let figure else { return }
            var size = size, middle = bounds.midY + home.height
            if figure.crown > 0 {   // a tall hat near the top of the screen: everything gets a little smaller, with the feet where they were
                let feet = middle + (figure.floor - 50) / 100 * size; size = min(size, (feet - 3) / (figure.tall + figure.crown) * 100); middle = feet - (figure.floor - 50) / 100 * size
            }
            figure.lay(out: bounds, size: size, home: CGPoint(x: bounds.midX + home.width, y: middle), scale: window?.screen.scale ?? UIScreen.main.scale); refresh()
        }
        private func refresh() {
            if swap != nil, window == nil || away || mood != .playful { finishSwap(); bring(); return }
            guard let figure else { return }
            guard window != nil, !away else { figure.stop(); return }
            let turn = Turn.shared
            if mood == .playful { turn.host = self }
            guard figure.ready else { return }   // not drawn yet: layoutSubviews comes back here
            if mood == .playful, !figure.met { figure.entrance = turn.grand || Date().timeIntervalSince(turn.seen) > 900 ? "enter" : "pop"; turn.grand = false }
            if mood == .playful { turn.seen = Date() }
            figure.start(mood)
        }
        fileprivate func react(_ what: Reaction) { if mood == .playful, window != nil, !away { figure?.react(what.rawValue) } }
        @objc private func tapped() { if mood == .fitting { figure?.react("giggle") } else { react(.giggle) } }
        /// Only the character itself takes touches; the map around it stays usable.
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { (mood == .playful || mood == .fitting) && figure?.touches(layer.convert(point, to: figure?.root)) == true }
    }
}

func rgb(_ hex: UInt, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }

/// Where the parts of a performance are written down: which part moves, from when to when, and how.
final class Score {
    enum Ease { case smooth, rise, fall, snap, over, line
        var curve: (Double, Double, Double, Double) {
            switch self { case .smooth: return (0.42, 0, 0.58, 1); case .rise: return (0.5, 1, 0.89, 1); case .fall: return (0.11, 0, 0.5, 0)
            case .snap: return (0.22, 1, 0.36, 1); case .over: return (0.34, 1.56, 0.64, 1); case .line: return (0, 0, 1, 1) }
        }
        func at(_ x: Double) -> Double {   // for the pixel character, which moves in steps
            let (a, b, c, d) = curve; var lo = 0.0, hi = 1.0
            func f(_ t: Double, _ p: Double, _ q: Double) -> Double { let m = 1 - t; return 3 * m * m * t * p + 3 * m * t * t * q + t * t * t }
            for _ in 0..<18 { let m = (lo + hi) / 2; if f(m, a, c) < x { lo = m } else { hi = m } }
            return f(lo, b, d)
        }
    }
    struct Key { var t: Double, v: CGFloat, ease: Ease }
    fileprivate(set) var tracks: [String: [Key]] = [:]
    fileprivate(set) var looks: [(Double, Creature.Eyes)] = []
    fileprivate(set) var bits: [(CALayer, CAAnimation, Double)] = []
    var stays = false, length = 0.0, fill = CAMediaTimingFillMode.removed
    private let rest: (String) -> CGFloat
    init(_ rest: @escaping (String) -> CGFloat) { self.rest = rest }
    func home(_ part: String) -> CGFloat { rest(part) }

    /// Move a part to `v` between two moments. Calls for one part go in order of time.
    func m(_ part: String, _ from: Double, _ to: Double, _ v: CGFloat, _ ease: Ease = .smooth) {
        var keys = tracks[part] ?? [Key(t: 0, v: rest(part), ease: .line)]; let old = keys.last!
        if from > old.t + 0.001 { keys.append(Key(t: from, v: old.v, ease: .line)) }
        keys.append(Key(t: max(to, keys.last!.t + 0.01), v: v, ease: ease)); tracks[part] = keys; length = max(length, to)
    }
    /// Where a part has got to so far.
    func now(_ part: String) -> CGFloat { tracks[part]?.last?.v ?? rest(part) }
    func set(_ part: String, _ v: CGFloat) { tracks[part] = [Key(t: 0, v: v, ease: .line)] }
    func jump(_ part: String, _ t: Double, _ v: CGFloat) { m(part, t, t + 0.01, v, .line) }
    /// Back and forth, ending at rest.
    func wag(_ part: String, _ from: Double, _ to: Double, _ size: CGFloat, _ beat: Double, fades: Bool = false) {
        let n = max(1, Int(((to - from) / beat).rounded())), r = rest(part)
        for i in 0..<n { let a = from + Double(i) * beat; m(part, a, a + beat, i == n - 1 ? r : r + (i % 2 == 0 ? size : -size) * (fades ? 1 - CGFloat(i) / CGFloat(n) : 1)) }
    }
    /// The same around a held position.
    func wag2(_ part: String, _ from: Double, _ to: Double, _ middle: CGFloat, _ size: CGFloat, _ beat: Double) { for i in 0..<Int((to - from) / beat) { let a = from + Double(i) * beat; m(part, a, a + beat, middle + (i % 2 == 0 ? size : -size)) } }
    func eye(_ t: Double, _ look: Creature.Eyes) { looks.append((t, look)); length = max(length, t) }
    func bit(_ l: CALayer, _ a: CAAnimation, _ t: Double) { bits.append((l, a, t)); length = max(length, t + a.duration) }
}

/// Timing and lifecycle for any character. Core Animation does the drawing; a one-shot timer picks the next thing to do, and between those it rests.
/// A character draws itself on a 100-unit square around its home and overrides `build`, `shows`, `beats` and `perform`.
class BuddyFigure {
    enum Mood { case still, calm, playful, fitting }
    struct Part { let layers: [CALayer], path: String, rest: CGFloat, gain: CGFloat }
    let root = CALayer()
    private(set) var u: CGFloat = 0, px: CGFloat = 3, mood = Mood.still, met = false
    private(set) var world = CALayer(), trip = CALayer(), lift = CALayer(), roll = CALayer(), pose = CALayer(), shade = CALayer()
    private(set) var parts: [String: Part] = [:]
    private var box = CGRect.zero, home = CGPoint.zero, timer: Timer?, bag: [String] = [], nextShow = Date(), last = "", danced = false, busy = Date.distantPast, waiting: String?, images: [String: CGImage] = [:]
    var entrance = "enter"
    private(set) var outfit = Closet.shared.outfit
    private var stale = false
    /// Takes effect at the next layout, because a taller hat may need more room.
    func wear(_ new: Outfit) { if new != outfit { outfit = new; stale = u > 0 } }
    var fronts: [CALayer] = []                // worn only at the front: gone while its back is turned
    var hatSize: CGFloat { 1 }
    var crown: CGFloat { outfit.hat.height * hatSize }   // how far the hat reaches above `tall`
    var proud: String { "shimmy" }            // what it does with something new on
    var ready: Bool { u > 0 }

    var floor: CGFloat { 86 }                 // where it stands
    var middle: CGFloat { 34 }                // height of its centre above the floor, for rolling
    var tall: CGFloat { 68 }                  // how high it reaches, for jumping
    var shows: [String] { [] }                // performances, a few seconds each
    var beats: [String] { ["blink", "look"] } // small signs of life
    var eyes: CAShapeLayer? { nil }
    func eyePath(_ look: Creature.Eyes) -> CGPath? { nil }
    func build() {}
    func breathe(after: Double) { breath("tsy", 1.04, after) }
    func perform(_ move: String, _ s: Score) {}
    func airborne(_ s: Score, _ from: Double, _ to: Double) {}   // limbs during a jump
    func stride(_ s: Score, _ from: Double, _ to: Double, _ side: CGFloat) {}   // limbs during a run

    // The stage, in units from home.
    func off(_ side: CGFloat) -> CGFloat { side * ((side < 0 ? home.x : box.width - home.x) / u + 60) }   // out of sight
    func reach(_ side: CGFloat) -> CGFloat { max(4, min(44, (side < 0 ? home.x : box.width - home.x) / u - 46)) }   // as far as it can stray and still be all there
    func edge(_ side: CGFloat) -> CGFloat { side * (side < 0 ? home.x : box.width - home.x) / u }
    /// Where to go for the middle to be `v` below the top of the screen, or for only the top `v` of it to show above the bottom.
    func fromTop(_ v: CGFloat) -> CGFloat { (v < 0 ? v - crown : v) - (home.y / u - 50 + floor - middle) }
    func fromBottom(_ v: CGFloat) -> CGFloat { below - 14 - crown - v - (box.height > box.width ? 32 : 0) }   // upright, the music card is in the way
    var sky: CGFloat { max(6, min(42, home.y / u - 50 + floor - tall - crown - 3)) }
    var above: CGFloat { -(home.y / u - 50 + floor + 24) }
    var below: CGFloat { (box.height - home.y) / u + 50 - floor + tall + crown + 14 }
    static var today: () -> Date = { Date() }
    static var winter: Bool { Calendar.current.component(.month, from: today()) == 12 }
    static var late: Bool { let h = Calendar.current.component(.hour, from: today()); return h >= 22 || h < 5 }

    func lay(out box: CGRect, size: CGFloat, home: CGPoint, scale: CGFloat) {
        let new = size / 100
        guard new > 0, box.width > 0, stale || new != u || scale != px || box != self.box || home != self.home else { return }
        let m = mood; if m != .still { stop() }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        self.box = box; self.home = home
        root.bounds = CGRect(x: 0, y: 0, width: size, height: size); root.position = home
        if stale || new != u || scale != px {
            stale = false; u = new; px = scale; fronts = []; images = [:]; parts = [:]; root.sublayers?.forEach { $0.removeFromSuperlayer() }
            (world, trip, lift, roll, pose) = (CALayer(), CALayer(), CALayer(), CALayer(), CALayer())
            trip.position = p(50, floor); world.position = trip.position; roll.position = p(0, -middle); pose.position = p(0, middle)
            shade = shadow(0, 0, 84, 14); trip.addSublayer(shade); trip.addSublayer(lift); lift.addSublayer(roll); roll.addSublayer(pose)
            root.addSublayer(trip); root.addSublayer(world)
            part("x", [trip], "transform.translation.x"); part("y", [lift], "transform.translation.y"); part("spin", [roll], "transform.rotation.z"); part("turn", [roll], "transform.scale.x", 1)
            part("sx", [pose], "transform.scale.x", 1); part("sy", [pose], "transform.scale.y", 1); part("lean", [pose], "transform.rotation.z")
            part("px", [pose], "transform.translation.x"); part("py", [pose], "transform.translation.y"); part("shade", [shade], "transform.scale", 1)
            build()
        }
        CATransaction.commit()
        if m != .still { start(m) }
    }
    func part(_ name: String, _ layers: [CALayer], _ path: String, _ rest: CGFloat = 0, gain: CGFloat = 1) { parts[name] = Part(layers: layers, path: path, rest: rest, gain: gain) }

    func start(_ new: Mood) {
        guard ready, new != mood || (new != .still && timer == nil) else { return }
        let running = mood != .still
        stop(); mood = new
        if running { let fade = CATransition(); fade.type = .fade; fade.duration = 0.5; root.add(fade, forKey: kCATransition) }
        guard new != .still else { return }
        if new == .calm { breathe(after: 0); wait(.random(in: 9...16)) }
        else if new == .fitting { met = true; run(proud) }
        else if met { breathe(after: 0); nextShow = Date() + 4; wait(2.6) }
        else { met = true; run(entrance); nextShow = Date() + .random(in: 6...7) }
    }
    func stop() {
        timer?.invalidate(); timer = nil; mood = .still; busy = .distantPast; waiting = nil
        func clear(_ l: CALayer) { l.removeAllAnimations(); l.sublayers?.forEach(clear) }
        clear(root); world.sublayers?.forEach { $0.removeFromSuperlayer() }
    }
    func leave() { stop(); root.removeFromSuperlayer() }
    /// Says goodbye and goes. Returns how long until the next one may come.
    func exit() -> Double { timer?.invalidate(); return play("exit") * 0.9 }

    private func wait(_ seconds: Double) {
        timer?.invalidate()
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.wake() }
        t.tolerance = 0.2; RunLoop.main.add(t, forMode: .common); timer = t
    }
    private func wake() {
        if mood == .calm { breathe(after: 0); play("blink"); wait(.random(in: 9...16)); return }
        if let next = waiting { waiting = nil; run(next); return }
        guard mood == .playful, Date() >= nextShow else { let beat = beats.filter { $0 != last }.randomElement() ?? "blink"; last = beat; run(beat); return }
        if Buddy.Turn.shared.dancing, !danced { danced = true; run("music") } else {
            danced = false
            if bag.isEmpty {   // each once before any comes back, except the big scene at the front of the list: it opens the round and returns halfway
                bag = shows.dropFirst().shuffled(); if Self.late, shows.contains("nap") { bag.append("nap") }
                if let big = shows.first { bag.insert(big, at: bag.count / 2); bag.append(big) }
            }
            run(bag.removeLast())
        }
    }
    /// One thing, one breath, then complete rest until the next.
    private func run(_ move: String) {
        let long = play(move); breathe(after: long)
        if !beats.contains(move) { nextShow = Date() + long + .random(in: 2...5); busy = Date() + long }
        wait(long + .random(in: 1.3...2.2))
    }
    func react(_ what: String) {
        guard mood == .playful || mood == .fitting, ready else { return }
        if what == "goodbye" { let long = play("goodbye"); timer?.invalidate(); let gone = play("exit", after: long); entrance = "pop"; met = false; mood = .calm
            DispatchQueue.main.asyncAfter(deadline: .now() + long + gone + 20) { [weak self] in if let self, self.mood == .calm, self.root.superlayer != nil { self.start(.playful) } }   // still here after all
        } else if Date() < busy {   // let a scene finish; a tap that would be answered much too late is forgotten
            if what != "giggle" || busy.timeIntervalSinceNow < 2 { waiting = what }
        } else { run(what) }
    }
    func touches(_ q: CGPoint) -> Bool {
        guard ready else { return false }
        let x = trip.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0, y = lift.presentation()?.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
        return CGRect(x: 8 * u + x, y: (floor - tall - crown) * u + y, width: 84 * u, height: (tall + crown + 4) * u).contains(q)
    }

    /// Plays a move and returns how long it takes. Started by surprise, it first glides from wherever it is back to where the move begins.
    @discardableResult func play(_ move: String, after delay: Double = 0) -> Double {
        let s = Score { [weak self] in self?.parts[$0]?.rest ?? 0 }
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        perform(move, s)
        let settle = delay > 0 ? 0 : interrupt(s)
        s.fill = delay + settle > 0 ? (s.stays ? .forwards : .removed) : s.stays ? .both : .backwards   // already in place in the very first frame
        emit(s, CACurrentMediaTime() + delay + settle)
        for (l, a, t) in s.bits {
            a.beginTime = CACurrentMediaTime() + delay + settle + t; l.add(a, forKey: "bit")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + settle + t + a.duration + 0.3) { [weak l] in CATransaction.begin(); CATransaction.setDisableActions(true); l?.removeFromSuperlayer(); CATransaction.commit() }
        }
        return s.length + settle
    }
    func scale(_ part: Part) -> CGFloat { part.path.contains("translation") ? u * part.gain : part.path.contains("rotation") ? part.gain : 1 }
    private func interrupt(_ s: Score) -> Double {
        var now: [(Part, CGFloat)] = [], settle = 0.0
        for (name, part) in parts {
            guard let l = part.layers.first, l.animationKeys()?.isEmpty == false, let v = l.presentation()?.value(forKeyPath: part.path) as? CGFloat else { continue }
            let first = s.tracks[name]?.first?.v ?? part.rest, gap = abs(v / scale(part) - first)
            if gap > (part.path.contains("translation") ? 0.4 : 0.01) { now.append((part, v)); settle = max(settle, name.hasSuffix("x") && gap > 20 ? min(0.7, max(0.2, Double(gap) / 150)) : 0.2) }
        }
        for part in parts.values { part.layers.forEach { $0.removeAllAnimations() } }
        eyes?.removeAllAnimations(); fronts.forEach { $0.removeAllAnimations() }; world.sublayers?.forEach { $0.removeFromSuperlayer() }
        for b in s.bits where b.0.superlayer == nil { world.addSublayer(b.0) }
        for (part, v) in now {
            let name = parts.first { $0.value.layers.first === part.layers.first && $0.value.path == part.path }?.key ?? ""
            let to = (s.tracks[name]?.first?.v ?? part.rest) * scale(part), a = CAKeyframeAnimation(keyPath: part.path)
            a.values = [v, to, to]; a.duration = settle + 0.06; a.keyTimes = [0, NSNumber(value: settle / a.duration), 1]; a.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear)]
            part.layers.forEach { $0.add(a, forKey: "settle " + part.path) }
        }
        return settle
    }
    func emit(_ s: Score, _ start: Double) {
        if let y = s.tracks["y"], s.tracks["shade"] == nil { s.shadeFollows(y, sky) }
        for (name, keys) in s.finished { guard let part = parts[name] else { assertionFailure(name); continue }
            let a = CAKeyframeAnimation(keyPath: part.path), long = keys.last!.t
            let unit = scale(part)
            a.duration = long; a.keyTimes = keys.map { NSNumber(value: $0.t / long) }; a.values = keys.map { $0.v * unit }
            a.timingFunctions = keys.dropFirst().map { let c = $0.ease.curve; return CAMediaTimingFunction(controlPoints: Float(c.0), Float(c.1), Float(c.2), Float(c.3)) }
            a.beginTime = start; a.fillMode = s.fill; a.isRemovedOnCompletion = !s.stays
            part.layers.forEach { $0.add(a, forKey: "\(name) \(start)") }
        }
        guard let eyes, !s.looks.isEmpty else { return }
        var looks = s.looks; if looks[0].0 > 0 { looks.insert((0, looks[0].1), at: 0); looks[0].1 = .rest }
        let long = max(s.length, looks.last!.0 + 0.1)
        for (path, value) in [("path", { self.eyePath($0) as Any }), ("fillColor", { Creature.color($0) as Any })] as [(String, (Creature.Eyes) -> Any)] {
            let a = CAKeyframeAnimation(keyPath: path); a.calculationMode = .discrete; a.duration = long; a.beginTime = start
            a.values = looks.map { value($0.1) }; a.keyTimes = looks.map { NSNumber(value: $0.0 / long) } + [1]
            a.fillMode = s.fill; a.isRemovedOnCompletion = !s.stays
            eyes.add(a, forKey: "\(path) \(start)")
        }
        guard looks.contains(where: { $0.1 == .none }) else { return }
        for l in fronts {
            let a = CAKeyframeAnimation(keyPath: "opacity"); a.calculationMode = .discrete; a.duration = long; a.beginTime = start
            a.values = looks.map { $0.1 == .none ? 0 : 1 }; a.keyTimes = looks.map { NSNumber(value: $0.0 / long) } + [1]; a.fillMode = s.fill; a.isRemovedOnCompletion = !s.stays; l.add(a, forKey: "front \(start)")
        }
    }
    func breath(_ name: String, _ to: CGFloat, _ after: Double) {   // slow enough for 15 frames a second
        guard let part = parts[name] else { return }
        let a = CABasicAnimation(keyPath: part.path); a.fromValue = 1; a.toValue = mood == .calm ? 1 + (to - 1) * 0.6 : to; a.duration = mood == .calm ? 2.2 : 0.95; a.autoreverses = true
        a.beginTime = CACurrentMediaTime() + after; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.preferredFrameRateRange = .init(minimum: 10, maximum: 15, preferred: 15); part.layers.forEach { $0.add(a, forKey: "breath \(after)") }
    }

    // Moves everyone shares. Each returns the moment it is over.
    /// Crouch, leap, land with a squash. `x` is where it comes down.
    @discardableResult func hop(_ s: Score, _ t: Double, _ high: CGFloat, _ air: Double = 0.5, x: CGFloat? = nil, soft: CGFloat = 1) -> Double {
        let up = t + 0.2, down = up + air
        s.m("sy", t, up, 1 - 0.22 * soft); s.m("sx", t, up, 1 + 0.14 * soft)
        s.m("sy", up, up + 0.1, 1 + 0.14 * soft, .snap); s.m("sx", up, up + 0.1, 1 - 0.09 * soft, .snap)
        s.m("y", up, up + air / 2, -high, .rise); s.m("y", up + air / 2, down, 0, .fall)
        s.m("sy", up + air * 0.35, up + air * 0.6, 1); s.m("sx", up + air * 0.35, up + air * 0.6, 1)
        if let x { s.m("x", up, down, x, .line) }
        airborne(s, up, down)
        return land(s, down, soft)
    }
    @discardableResult func land(_ s: Score, _ t: Double, _ hard: CGFloat = 1) -> Double {
        s.m("sy", t, t + 0.08, 1 - 0.27 * hard, .rise); s.m("sx", t, t + 0.08, 1 + 0.2 * hard, .rise)
        s.m("sy", t + 0.08, t + 0.24, 1 + 0.07 * hard); s.m("sx", t + 0.08, t + 0.24, 1 - 0.05 * hard)
        s.m("sy", t + 0.24, t + 0.38, 1); s.m("sx", t + 0.24, t + 0.38, 1)
        if outfit.hat.loose, parts["hat"] != nil { s.m("hat", t + 0.04, t + 0.16, -3.4 * hard, .snap); s.m("hat", t + 0.16, t + 0.32, 0, .fall) }   // it comes down a moment later than the head
        return t + 0.38
    }
    func dash(_ s: Score, _ from: Double, _ to: Double, _ x: CGFloat, _ ease: Score.Ease = .line) {
        let side: CGFloat = x >= (s.tracks["x"]?.last?.v ?? 0) ? 1 : -1; s.m("x", from, to, x, ease); stride(s, from, to, side)
    }

    // Little things in the air: they exist for a second or two.
    enum Bit: String { case puff, heart, spark, note, flake, coin, dot, block }
    /// Positions are units from where the character stands at home.
    func bit(_ s: Score, _ kind: Bit, _ t: Double, _ life: Double, from a: (CGFloat, CGFloat), to b: (CGFloat, CGFloat), size: CGFloat, grow: CGFloat = 1, arc: CGFloat = 0, spin: CGFloat = 0, fade: Bool = true, tint: UInt = 0xFFD25A) {
        let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: size * u, height: size * u); l.opacity = 0; l.contents = image(kind, tint, size); l.contentsScale = px; l.magnificationFilter = blocky ? .nearest : .linear
        world.addSublayer(l)
        func track(_ path: String, _ v: [CGFloat], _ t: [Double]? = nil, _ curves: [CAMediaTimingFunctionName] = []) -> CAKeyframeAnimation {
            let k = CAKeyframeAnimation(keyPath: path); k.values = v; k.keyTimes = t?.map { NSNumber(value: $0) }; k.duration = life; if !curves.isEmpty { k.timingFunctions = curves.map { CAMediaTimingFunction(name: $0) } }; return k
        }
        let top = min(a.1, b.1) - arc, g = CAAnimationGroup(); g.duration = life
        g.animations = [track("transform.translation.x", [a.0 * u, b.0 * u], nil, [arc > 0 ? .linear : .easeOut]),
                        arc > 0 ? track("transform.translation.y", [a.1 * u, top * u, b.1 * u], [0, 0.5, 1], [.easeOut, .easeIn]) : track("transform.translation.y", [a.1 * u, b.1 * u], nil, [kind == .flake ? .linear : .easeOut]),
                        track("transform.scale", [grow > 1 ? 0.4 : 0.1, 1, grow], [0, 0.2, 1]), track("opacity", fade ? [0, 1, 1, 0] : [1, 1, 1, 1], kind == .block ? [0, 0.05, 0.92, 1] : [0, 0.12, 0.55, 1]), track("transform.rotation.z", [0, spin])]
        s.bit(l, g, t)
    }
    var blocky: Bool { false }
    private func image(_ kind: Bit, _ tint: UInt, _ size: CGFloat) -> CGImage? {
        let name = "\(kind) \(tint)"; if let done = images[name] { return done }
        let art: [String]
        switch kind {
        case .heart: art = ["0110110", "1211111", "1111111", "0111110", "0011100", "0001000"]
        case .spark: art = ["00100", "00100", "11211", "00100", "00100"]
        case .coin: art = ["01110", "12211", "12131", "11131", "01110"]
        case .puff: art = ["0110", "1111", "1111", "0110"]
        case .block: art = ["22222", "21113", "21113", "21113", "33333"]
        case .dot: art = ["011", "121", "111"]
        default: art = ["1"]
        }
        let color: UInt = [Bit.heart: 0xFF4F7B, .spark: 0xFFE9A8, .puff: 0xDCE6EE, .note: 0x7FD6F0, .flake: 0xFFFFFF, .coin: 0xFFC93C, .block: 0x3E8FB0][kind] ?? tint
        let l = blocky && kind != .flake && kind != .note
            ? sprite(art, kind == .block ? ["1": color, "2": 0x7CC9E4, "3": 0x25607A] : ["1": color, "2": 0xFFF3E6, "3": 0xD98E1F]) : picture(max(size, 10), max(size, 10)) { c in
            let n = max(size, 10) / 10; c.scaleBy(x: n, y: n); c.setFillColor(rgb(color)); c.setStrokeColor(rgb(color))
            switch kind {
            case .puff: c.setFillColor(rgb(color, 0.85)); for (x, y, r) in [(3.4, 5.8, 2.6), (6.4, 6, 2.8), (5, 3.8, 2.7)] as [(CGFloat, CGFloat, CGFloat)] { c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
            case .heart: c.addPath(Creature.heart(CGPoint(x: 5, y: 5), 8.6)); c.fillPath(); c.setFillColor(rgb(0xFFFFFF, 0.55)); c.fillEllipse(in: CGRect(x: 2.2, y: 2.6, width: 1.8, height: 1.4))
            case .spark: c.move(to: CGPoint(x: 5, y: 0.4)); for i in 1...8 { let a = CGFloat(i) * .pi / 4 - .pi / 2, r: CGFloat = i % 2 == 0 ? 4.6 : 1.2; c.addLine(to: CGPoint(x: 5 + cos(a) * r, y: 5 + sin(a) * r)) }; c.fillPath()
            case .note: c.setLineWidth(1); c.setLineCap(.round); c.fillEllipse(in: CGRect(x: 1, y: 6.4, width: 3.2, height: 2.6)); c.fillEllipse(in: CGRect(x: 5.8, y: 5.6, width: 3.2, height: 2.6))
                c.move(to: CGPoint(x: 3.8, y: 7.4)); c.addLine(to: CGPoint(x: 3.8, y: 2.2)); c.addLine(to: CGPoint(x: 8.6, y: 1.4)); c.addLine(to: CGPoint(x: 8.6, y: 6.6)); c.strokePath()
            default: c.fillEllipse(in: CGRect(x: 1, y: 1, width: 8, height: 8))
            }
        }
        images[name] = (l.contents as! CGImage); return images[name]
    }
    /// Pixel art from rows of digits.
    func sprite(_ rows: [String], _ colors: [Character: UInt]) -> CALayer {
        let w = rows[0].count, h = rows.count, l = CALayer(), side = max(w, h)
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return l }
        for (y, row) in rows.enumerated() { for (x, d) in row.enumerated() { if let hex = colors[d] { c.setFillColor(rgb(hex)); c.fill(CGRect(x: x + (side - w) / 2, y: side - 1 - y - (side - h) / 2, width: 1, height: 1)) } } }
        l.contents = c.makeImage(); l.magnificationFilter = .nearest; return l
    }
    func hearts(_ s: Score, _ t: Double, _ n: Int, x: CGFloat = 0, y: CGFloat = -60) {
        for i in 0..<n { let side: CGFloat = i % 2 == 0 ? 1 : -1, w = CGFloat(i / 2 + 1); bit(s, .heart, t + Double(i) * 0.16, 1.5, from: (x + side * 12 * w, y + 14), to: (x + side * (14 * w + 8), y - 16 - 5 * w), size: 13 - w, spin: side * 0.3) }
    }
    func puffs(_ s: Score, _ t: Double, x: CGFloat, spread: CGFloat = 40) {
        for side in [-1, 1] as [CGFloat] { bit(s, .puff, t, 0.7, from: (x + side * spread * 0.7, -3), to: (x + side * (spread + 14), -9), size: 13, grow: 1.5); bit(s, .puff, t + 0.05, 0.55, from: (x + side * spread * 0.6, -2), to: (x + side * (spread + 4), -14), size: 8, grow: 1.4) }
    }
    func snow(_ s: Score) {
        guard Self.winter else { return }
        let wide = edge(1) - edge(-1); for i in 0..<21 { let x = edge(-1) + wide * CGFloat((i * 61 + i / 7 * 37) % 190) / 190; bit(s, .flake, Double(i % 7) * 0.35, 3.2, from: (x, above + 30), to: (x + 14, 8), size: 2 + CGFloat(i % 3), fade: true) }
    }

    // Building blocks. Distances are in units.
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * u, y: y * u) }
    /// A picture drawn once, in units, y pointing down.
    func picture(_ w: CGFloat, _ h: CGFloat, _ scale: CGFloat = 1, _ draw: (CGContext) -> Void) -> CALayer {
        let s = u * px * scale, W = Int((w * s).rounded(.up)), H = Int((h * s).rounded(.up)), layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: w * u * scale, height: h * u * scale); layer.contentsScale = px
        guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return layer }
        c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: CGFloat(W) / w, y: -CGFloat(H) / h); draw(c)
        layer.contents = c.makeImage(); return layer
    }
    /// Darkens or lightens the inside edge of a shape so it looks round. Offsets are in units, down and right positive.
    func rim(_ c: CGContext, _ path: CGPath, _ color: CGColor, _ dx: CGFloat, _ dy: CGFloat, _ blur: CGFloat, _ scale: CGFloat = 1) {
        let s = u * px * scale, hole = CGMutablePath(); hole.addRect(path.boundingBox.insetBy(dx: -40, dy: -40)); hole.addPath(path)
        c.saveGState(); c.addPath(path); c.clip(); c.setShadow(offset: CGSize(width: dx * s, height: -dy * s), blur: blur * s, color: color)
        c.setFillColor(rgb(0, 1)); c.addPath(hole); c.fillPath(using: .evenOdd); c.restoreGState()
    }
    func shadow(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CALayer {
        let l = CAGradientLayer(); l.type = .radial; l.startPoint = CGPoint(x: 0.5, y: 0.5); l.endPoint = CGPoint(x: 1, y: 1)
        l.colors = [rgb(0, 0.55), rgb(0, 0.3), rgb(0, 0)]; l.locations = [0, 0.5, 1]; l.bounds = CGRect(x: 0, y: 0, width: w * u, height: h * u); l.position = p(x, y); return l
    }
}

extension Score {
    /// Higher than a jump goes, or below the floor, it hangs in from an edge and there is no ground to throw a shadow on.
    func shadeFollows(_ y: [Key], _ sky: CGFloat) { tracks["shade"] = y.map { Key(t: $0.t, v: $0.v > 5 || $0.v < -sky - 6 ? 0.001 : max(0.35, 1 - abs($0.v) / 60), ease: $0.ease) } }
    /// Every part ends where it rests, unless the character is leaving.
    var finished: [(String, [Key])] {
        tracks.sorted { $0.key < $1.key }.map { name, keys in
            var keys = keys; let r = name == "shade" ? 1 : home(name)
            if keys.count == 1 { keys.append(Key(t: max(0.1, stays ? length : 0.1), v: stays ? keys[0].v : r, ease: .smooth)) }
            if !stays, abs(keys.last!.v - r) > 0.001 { keys.append(Key(t: keys.last!.t + 0.3, v: r, ease: .smooth)) }
            length = max(length, keys.last!.t); return (name, keys)
        }
    }
}

/// The block creature: wide body, four stubby legs, block arms, and eyes that say everything, since it has no mouth.
/// Limbs are tucked behind the body and turn around a point inside it, so they cannot come loose.
final class Creature {
    enum Skin { case felt, vinyl }
    enum Eyes { case rest, open, happy, shut, wide, heart, wink, none }
    let pose = CALayer(), torso = CALayer(), face = CALayer(), eyes = CAShapeLayer()
    private(set) var arms: [CALayer] = [], legs: [CALayer] = []
    let body: CALayer
    private let k: CGFloat, u: CGFloat, happy: Bool
    private static let drawn: NSCache<NSString, AnyObject> = { let c = NSCache<NSString, AnyObject>(); c.countLimit = 16; return c }()

    /// `pose` sits on the floor, in the middle. The body is 58 wide and 46 high, standing on 12-unit legs.
    init(_ figure: BuddyFigure, scale k: CGFloat, skin: Skin, legs hasLegs: Bool = true, happy: Bool, armInFront: Bool = false) {
        self.k = k; u = figure.u; self.happy = happy
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { figure.p(x * k, y * k) }
        let dye = Dye.of(figure.outfit.color)
        func block(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ dark: CGFloat, seam: Bool = false) -> CALayer {
            let name = "\(w) \(h) \(dark) \(skin) \(k) \(figure.u) \(figure.px) \(figure.outfit.color)" as NSString   // felt takes long to draw: four legs share one picture, and a new hat needs no new felt
            if let done = Creature.drawn.object(forKey: name) { let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: (w + 4) * k * figure.u, height: (h + 4) * k * figure.u); l.contentsScale = figure.px; l.contents = done; return l }
            let new = figure.picture(w + 4, h + 4, k) { c in
                let box = CGRect(x: 2, y: 2, width: w, height: h), path = CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil)
                var seed: UInt64 = 11; func roll() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
                func hair(_ x: CGFloat, _ y: CGFloat, _ color: CGColor, _ length: CGFloat) {
                    let a = roll() * 2 * .pi; c.setStrokeColor(color); c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + cos(a) * length, y: y + sin(a) * length)); c.strokePath()
                }
                c.setLineCap(.round); c.setLineWidth(0.28)
                if skin == .felt {   // fuzz around the edge
                    let edge = path.copy(dashingWithPhase: 0, lengths: [0.01, 0.17])
                    edge.applyWithBlock { e in if e.pointee.type == .moveToPoint { let q = e.pointee.points[0]; hair(q.x, q.y, rgb(dye.fuzz, 0.6), 0.25 + roll() * 0.75) } }
                }
                c.saveGState(); c.addPath(path); c.clip()
                let tones = (skin == .felt ? dye.felt : dye.vinyl).map { rgb($0) }
                c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: [0, 1])!, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w * 0.25, y: h + 4), options: [.drawsAfterEndLocation])
                if skin == .felt {
                    for _ in 0..<Int(w * h * 3.2) { hair(2 + roll() * w, 2 + roll() * h, roll() < 0.5 ? rgb(dye.pale, 0.20) : rgb(dye.deep, 0.17), 0.9) }
                }
                c.restoreGState()
                figure.rim(c, path, rgb(dye.shade, 0.55), -1, -1.6, min(w, h) * 0.24, k)
                figure.rim(c, path, rgb(dye.glow, skin == .felt ? 0.45 : 0.75), 0.7, 0.9, min(w, h) * 0.12, k)
                if dark > 0 { c.addPath(path); c.setFillColor(rgb(dye.limb, dark)); c.fillPath() }
                if seam, skin == .felt {
                    let inner = CGPath(roundedRect: box.insetBy(dx: 2.6, dy: 2.6), cornerWidth: r - 1.6, cornerHeight: r - 1.6, transform: nil)
                    c.setLineWidth(0.55); c.addPath(inner.copy(dashingWithPhase: 0, lengths: [1.7, 1.5])); c.setStrokeColor(rgb(dye.seam, 0.6)); c.strokePath()
                } else if seam {
                    c.setLineWidth(2.2); c.setStrokeColor(rgb(0xFFFFFF, 0.5)); c.move(to: CGPoint(x: 9, y: 6.4)); c.addLine(to: CGPoint(x: 21, y: 6.4)); c.strokePath()
                }
            }
            if let picture = new.contents { Creature.drawn.setObject(picture as AnyObject, forKey: name) }
            return new
        }
        body = block(58, 46, 8.5, 0, seam: true); body.position = p(0, -23)
        torso.position = p(0, -12)
        if hasLegs {
            for x in [-21.8, -7.4, 7.4, 21.8] as [CGFloat] {
                let hip = CALayer(), leg = block(12.4, 22, 4, 0.10); hip.position = p(x, -16); leg.position = p(0, 5); hip.addSublayer(leg); pose.addSublayer(hip); legs.append(hip)
            }
        }
        for side in [-1, 1] as [CGFloat] {
            let short = side > 0 && armInFront, shoulder = CALayer(), arm = block(short ? 17 : 27, 14.5, 5, 0.06)   // most of a long arm hides behind the body until it goes up
            shoulder.position = short ? p(31, -16) : p(side * 27, -21); arm.position = p(side * (short ? 3.8 : -1), 0); shoulder.addSublayer(arm); arms.append(shoulder)
            if figure.outfit.neck == .hoodie { shoulder.addSublayer(figure.sleeve(side, short: short, k)) }
        }
        pose.addSublayer(torso); torso.addSublayer(arms[0]); if !armInFront { torso.addSublayer(arms[1]) }
        torso.addSublayer(body); torso.addSublayer(face); if armInFront { torso.addSublayer(arms[1]) }

        let worn = figure.neck(figure.outfit.neck, k)
        for l in [worn.around, worn.front] { if let l { torso.insertSublayer(l, below: face) } }
        if let front = worn.front { figure.fronts.append(front) }
        eyes.path = path(.rest); eyes.fillColor = Creature.color(.rest); eyes.contentsScale = figure.px; face.position = p(0, -25); face.addSublayer(eyes)
        if let glasses = figure.glasses(figure.outfit.glasses, k) { face.insertSublayer(glasses, at: figure.outfit.glasses.clear ? 0 : 1); figure.fronts.append(glasses) }

        // Raising an arm also slides it up and out, or it would hide behind the body.
        for (i, side) in ["L", "R"].enumerated() {
            let out: CGFloat = i == 0 ? -1 : 1, far: CGFloat = i == 1 && armInFront ? 0.35 : 1
            figure.part("a" + side, [arms[i]], "transform.rotation.z", gain: -out); figure.part("a" + side + "x", [arms[i]], "transform.translation.x", gain: far < 1 ? -0.5 : out); figure.part("a" + side + "y", [arms[i]], "transform.translation.y", gain: far)
        }
        for (i, leg) in legs.enumerated() { figure.part("l\(i)", [leg], "transform.translation.y"); figure.part("l\(i)r", [leg], "transform.rotation.z") }
        figure.part("cx", [pose], "transform.translation.x"); figure.part("cy", [pose], "transform.translation.y"); figure.part("csx", [pose], "transform.scale.x", 1); figure.part("csy", [pose], "transform.scale.y", 1); figure.part("clean", [pose], "transform.rotation.z")
        figure.part("ty", [torso], "transform.translation.y"); figure.part("tilt", [torso], "transform.rotation.z"); figure.part("tsy", [torso], "transform.scale.y", 1)
        figure.part("fx", [face], "transform.translation.x"); figure.part("fy", [face], "transform.translation.y"); figure.part("fsx", [face], "transform.scale.x", 1); figure.part("fsy", [face], "transform.scale.y", 1)
    }
    static func color(_ look: Eyes) -> CGColor { look == .heart ? rgb(0xB8103F) : rgb(0x1B1210) }
    static func heart(_ o: CGPoint, _ w: CGFloat) -> CGPath {
        let h = CGMutablePath(), r = w / 2; h.move(to: CGPoint(x: o.x, y: o.y + r * 0.95))
        h.addCurve(to: CGPoint(x: o.x, y: o.y - r * 0.45), control1: CGPoint(x: o.x - r * 1.75, y: o.y - r * 0.25), control2: CGPoint(x: o.x - r * 0.75, y: o.y - r * 1.45))
        h.addCurve(to: CGPoint(x: o.x, y: o.y + r * 0.95), control1: CGPoint(x: o.x + r * 0.75, y: o.y - r * 1.45), control2: CGPoint(x: o.x + r * 1.75, y: o.y - r * 0.25)); h.closeSubpath(); return h
    }
    func path(_ look: Eyes) -> CGPath {
        let all = CGMutablePath(), s = k * u, look = look == .rest ? (happy ? Eyes.happy : .open) : look
        func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
        func line(_ points: [CGPoint], bend: CGPoint? = nil) {
            let l = CGMutablePath(); l.move(to: points[0]); if let bend { l.addQuadCurve(to: points[1], control: bend) } else { points.dropFirst().forEach { l.addLine(to: $0) } }
            all.addPath(l.copy(strokingWithWidth: 3.7 * s, lineCap: .round, lineJoin: .round, miterLimit: 4))
        }
        for side in [-1, 1] as [CGFloat] {
            func block(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat) { all.addPath(CGPath(roundedRect: CGRect(x: (side * 16.5 - w / 2) * s, y: -h / 2 * s, width: w * s, height: h * s), cornerWidth: r * s, cornerHeight: r * s, transform: nil)) }
            switch look {
            case .none: break
            case .wide: block(10, 15, 4.6)
            case .shut: line([q(side * 16.5 - 5, 1), q(side * 16.5 + 5, 1)], bend: q(side * 16.5, 6))
            case .heart: all.addPath(Creature.heart(q(side * 16.5, 0), 15 * s))
            case .happy: line([q(side * 21.8, -5.5), q(side * 11.8, 0), q(side * 21.8, 5.5)])
            case .wink where side > 0: line([q(side * 21.8, -5.5), q(side * 11.8, 0), q(side * 21.8, 5.5)])
            default: block(6.4, 12, 1.9)
            }
        }
        return all
    }
}
