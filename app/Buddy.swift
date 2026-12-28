import QuartzCore
import SwiftUI

/// Little friends for when nothing else is on the screen. They breathe, blink, look around, and every so often do something silly.
/// Stopped: a big one, and another takes over every few minutes. Moving: a small one that only breathes and blinks.
struct Buddy: View {
    enum Kind: String, CaseIterable { case plush, pixel, window, driver }
    let calm: Bool
    var size: CGFloat = 120
    @ObservedObject private var turn = Turn.shared
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            if !turn.hidden { Stage(kind: turn.kind, mood: still ? .still : calm ? .calm : .playful).id(turn.kind).transition(.scale(scale: 0.7).combined(with: .opacity)) }
        }
        .frame(width: size, height: size).allowsHitTesting(false).accessibilityHidden(true)
        .animation(.spring(response: 0.6, dampingFraction: 0.75), value: turn.kind)
        .onAppear { if calm { turn.simple() } }
        .task(id: calm) {
            while !calm, !still, (try? await Task.sleep(nanoseconds: 240_000_000_000)) != nil { turn.next() }
        }
    }
    /// Whose turn it is, remembered so that each drive starts with a new one.
    final class Turn: ObservableObject {
        static let shared = Turn()
        @Published var kind: Kind { didSet { UserDefaults.standard.set(kind.rawValue, forKey: "buddy") } }
        @Published var hidden = false   // to measure what they cost
        private init() { kind = Kind(rawValue: UserDefaults.standard.string(forKey: "buddy") ?? "") ?? .driver; next() }
        func next() { let all = Kind.allCases; kind = all[(all.firstIndex(of: kind)! + 1) % all.count] }
        /// The toy window and the car are too detailed to be small.
        func simple() { if kind == .window { kind = .plush } else if kind == .driver { kind = .pixel } }
    }

    private struct Stage: UIViewRepresentable {
        let kind: Kind, mood: BuddyFigure.Mood
        func makeUIView(context: Context) -> Host {
            switch kind { case .plush: return Host(PlushBlock()); case .pixel: return Host(PixelBlock()); case .window: return Host(ToyWindow()); case .driver: return Host(LittleDriver()) }
        }
        func updateUIView(_ view: Host, context: Context) { view.mood = mood }
        static func dismantleUIView(_ view: Host, coordinator: ()) { view.figure.stop() }
    }
    final class Host: UIView {
        let figure: BuddyFigure
        var mood = BuddyFigure.Mood.still { didSet { if mood != oldValue { refresh() } } }
        private var away = UIApplication.shared.applicationState == .background
        init(_ who: BuddyFigure) {
            figure = who
            super.init(frame: .zero)
            isUserInteractionEnabled = false; layer.addSublayer(figure.root)
            // Core Animation drops everything in the background, and this app keeps running there.
            NotificationCenter.default.addObserver(self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(back), name: UIApplication.willEnterForegroundNotification, object: nil)
        }
        required init?(coder: NSCoder) { nil }
        @objc private func left() { away = true; refresh() }
        @objc private func back() { away = false; refresh() }
        override func didMoveToWindow() { super.didMoveToWindow(); refresh() }
        override func layoutSubviews() {
            super.layoutSubviews()
            figure.lay(out: bounds, scale: window?.screen.scale ?? UIScreen.main.scale)
        }
        private func refresh() { if window == nil || away { figure.stop() } else { figure.start(mood) } }
    }
}


func rgb(_ hex: UInt, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }

/// Timing and lifecycle for any character. Core Animation does the drawing; a one-shot timer wakes every few seconds to pick the next small thing.
/// A character overrides `surprises`, `build`, `breathe` and `perform`, and draws on a 100-unit square.
class BuddyFigure {
    enum Mood { case still, calm, playful }
    let root = CALayer()
    private(set) var u: CGFloat = 0, px: CGFloat = 3, mood = Mood.still
    private var timer: Timer?, nextSurprise = Date(), last = "", delay = 0.0, move = ""

    var surprises: [String] { [] }
    func build() {}
    func breathe() {}
    func perform(_ move: String) {}   // "blink", "look" or one of the surprises

    func lay(out box: CGRect, scale: CGFloat) {
        let new = min(box.width, box.height) / 100
        guard new > 0, new != u || scale != px || root.position != CGPoint(x: box.midX, y: box.midY) else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.bounds = CGRect(x: 0, y: 0, width: 100 * new, height: 100 * new); root.position = CGPoint(x: box.midX, y: box.midY)
        if new != u || scale != px { u = new; px = scale; root.sublayers?.forEach { $0.removeFromSuperlayer() }; build() }
        CATransaction.commit()
        if mood != .still { let m = mood; stop(); start(m) }
    }
    func start(_ new: Mood) {
        guard new != mood || (new != .still && timer == nil) else { return }
        let running = mood != .still
        stop(); mood = new
        if running { let fade = CATransition(); fade.type = .fade; fade.duration = 0.5; root.add(fade, forKey: kCATransition) }
        guard new != .still, u > 0 else { return }   // not drawn yet: lay(out:) starts it
        breathe(); nextSurprise = Date() + .random(in: 12...25); wait()
    }
    func stop() {
        timer?.invalidate(); timer = nil; mood = .still
        func clear(_ l: CALayer) { l.removeAllAnimations(); l.sublayers?.forEach(clear) }
        clear(root)
    }
    private func wait(after move: String = "blink") {   // longer moves finish before the next one starts
        let t = Timer(timeInterval: (move == "blink" ? 0 : 2.5) + (mood == .calm ? .random(in: 9...16) : .random(in: 3.5...7)), repeats: false) { [weak self] _ in self?.wake() }
        t.tolerance = 0.5; RunLoop.main.add(t, forMode: .common); timer = t
    }
    private func wake() {
        var move = mood == .playful && .random(in: 0..<3) == 0 ? "look" : "blink"
        if mood == .playful, Date() >= nextSurprise, let surprise = surprises.filter({ $0 != last }).randomElement() {
            move = surprise; last = surprise; nextSurprise = Date() + .random(in: 20...40)
        }
        if mood == .calm { breathe() }
        play(move); wait(after: move)
    }
    func play(_ move: String, after delay: Double = 0) { self.move = move; self.delay = delay; perform(move) }

    // Building blocks. Distances are in units.
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * u, y: y * u) }
    func add(_ a: CAKeyframeAnimation, _ layer: CALayer) {
        a.beginTime = CACurrentMediaTime() + delay; layer.add(a, forKey: "\(move) \(a.keyPath ?? "") \(delay)")
    }
    func go(_ layers: [CALayer], _ path: String, _ seconds: Double, _ keys: [(Double, CGFloat)]) {
        let a = CAKeyframeAnimation(keyPath: path), unit = path.contains("translation") ? u : 1
        a.keyTimes = keys.map { NSNumber(value: $0.0 / seconds) }; a.values = keys.map { $0.1 * unit }; a.duration = seconds
        a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: keys.count - 1)
        layers.forEach { add(a.copy() as! CAKeyframeAnimation, $0) }
    }
    func forever(_ layer: CALayer, _ path: String, _ from: CGFloat, _ to: CGFloat, _ seconds: Double) {
        let a = CABasicAnimation(keyPath: path), unit = path.contains("translation") ? u : 1
        a.fromValue = from * unit; a.toValue = to * unit; a.duration = seconds; a.autoreverses = true
        a.repeatCount = mood == .calm ? 1 : .infinity   // moving: one breath, then a rest until the next blink
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); a.preferredFrameRateRange = .init(minimum: 10, maximum: 15, preferred: 15); layer.add(a, forKey: path)
    }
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

/// The block creature: wide body, four stubby legs, block arms, and eyes that are either open or squeezed "> <".
/// Limbs are tucked behind the body and turn around a point inside it, so they cannot come loose.
final class Creature {
    enum Skin { case felt, vinyl }
    let pose = CALayer(), torso = CALayer(), face = CALayer(), open = CAShapeLayer(), squeezed = CAShapeLayer()
    private(set) var arms: [CALayer] = [], legs: [CALayer] = []
    let body: CALayer
    private let figure: BuddyFigure, happy: Bool

    /// `pose` sits on the floor, in the middle. The body is 58 wide and 46 high, standing on 12-unit legs.
    init(_ figure: BuddyFigure, scale k: CGFloat, skin: Skin, legs hasLegs: Bool = true, happy: Bool, armInFront: Bool = false) {
        self.figure = figure; self.happy = happy
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { figure.p(x * k, y * k) }
        func block(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ dark: CGFloat, seam: Bool = false) -> CALayer {
            figure.picture(w + 4, h + 4, k) { c in
                let box = CGRect(x: 2, y: 2, width: w, height: h), path = CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil)
                var seed: UInt64 = 11; func roll() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
                func hair(_ x: CGFloat, _ y: CGFloat, _ color: CGColor, _ length: CGFloat) {
                    let a = roll() * 2 * .pi; c.setStrokeColor(color); c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + cos(a) * length, y: y + sin(a) * length)); c.strokePath()
                }
                c.setLineCap(.round); c.setLineWidth(0.28)
                if skin == .felt {   // fuzz around the edge
                    let edge = path.copy(dashingWithPhase: 0, lengths: [0.01, 0.17])
                    edge.applyWithBlock { e in if e.pointee.type == .moveToPoint { let q = e.pointee.points[0]; hair(q.x, q.y, rgb(0xEE6A47, 0.6), 0.25 + roll() * 0.75) } }
                }
                c.saveGState(); c.addPath(path); c.clip()
                let tones = skin == .felt ? [rgb(0xF57A55), rgb(0xE65A38)] : [rgb(0xFF8E66), rgb(0xE9603F)]
                c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: [0, 1])!, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w * 0.25, y: h + 4), options: [.drawsAfterEndLocation])
                if skin == .felt {
                    for _ in 0..<Int(w * h * 3.2) { hair(2 + roll() * w, 2 + roll() * h, roll() < 0.5 ? rgb(0xFFC2A0, 0.20) : rgb(0x9C2A14, 0.17), 0.9) }
                }
                c.restoreGState()
                figure.rim(c, path, rgb(0x7A1C0C, 0.55), -1, -1.6, min(w, h) * 0.24, k)
                figure.rim(c, path, rgb(0xFFD9C0, skin == .felt ? 0.45 : 0.75), 0.7, 0.9, min(w, h) * 0.12, k)
                if dark > 0 { c.addPath(path); c.setFillColor(rgb(0x8A2410, dark)); c.fillPath() }
                if seam, skin == .felt {
                    let inner = CGPath(roundedRect: box.insetBy(dx: 2.6, dy: 2.6), cornerWidth: r - 1.6, cornerHeight: r - 1.6, transform: nil)
                    c.setLineWidth(0.55); c.addPath(inner.copy(dashingWithPhase: 0, lengths: [1.7, 1.5])); c.setStrokeColor(rgb(0xA8351B, 0.6)); c.strokePath()
                } else if seam {
                    c.setLineWidth(2.2); c.setStrokeColor(rgb(0xFFFFFF, 0.5)); c.move(to: CGPoint(x: 9, y: 6.4)); c.addLine(to: CGPoint(x: 21, y: 6.4)); c.strokePath()
                }
            }
        }
        body = block(58, 46, 8.5, 0, seam: true); body.position = p(0, -23)
        torso.position = p(0, -12)
        if hasLegs {
            for x in [-21.8, -7.4, 7.4, 21.8] as [CGFloat] {
                let hip = CALayer(), leg = block(12.4, 22, 4, 0.10); hip.position = p(x, -16); leg.position = p(0, 5); hip.addSublayer(leg); pose.addSublayer(hip); legs.append(hip)
            }
        }
        for side in [-1, 1] as [CGFloat] {
            let shoulder = CALayer(), arm = block(17, 16, 4.5, 0.06); shoulder.position = side > 0 && armInFront ? p(31, -16) : p(side * 27, -21); arm.position = p(side * 3.8, 0); shoulder.addSublayer(arm); arms.append(shoulder)
        }
        pose.addSublayer(torso); torso.addSublayer(arms[0]); if !armInFront { torso.addSublayer(arms[1]) }
        torso.addSublayer(body); torso.addSublayer(face); if armInFront { torso.addSublayer(arms[1]) }

        let ink = rgb(skin == .felt ? 0x17110F : 0x2A1310), blocks = CGMutablePath(), chevrons = CGMutablePath()
        for side in [-1, 1] as [CGFloat] {
            let o = p(side * 16.5, -25), w = 6.4 * k * figure.u, h = 12 * k * figure.u
            blocks.addRoundedRect(in: CGRect(x: o.x - w / 2, y: o.y - h / 2, width: w, height: h), cornerWidth: w * 0.3, cornerHeight: w * 0.3)
            chevrons.move(to: p(side * 21.8, -30.5)); chevrons.addLine(to: p(side * 11.8, -25)); chevrons.addLine(to: p(side * 21.8, -19.5))
        }
        open.path = blocks; open.fillColor = ink; squeezed.path = chevrons; squeezed.fillColor = nil; squeezed.strokeColor = ink
        squeezed.lineWidth = 3.7 * k * figure.u; squeezed.lineCap = .round; squeezed.lineJoin = .round
        for l in [open, squeezed] { l.contentsScale = figure.px; face.addSublayer(l) }
        (happy ? open : squeezed).opacity = 0
    }
    /// The other pair of eyes, between two moments.
    func flip(_ seconds: Double, _ from: Double, _ to: Double) {
        for (layer, rest) in [(open, happy ? 0 : 1), (squeezed, happy ? 1 : 0)] as [(CALayer, CGFloat)] {
            figure.go([layer], "opacity", seconds, [(0, rest), (from, rest), (from + 0.08, 1 - rest), (to, 1 - rest), (to + 0.08, rest), (seconds, rest)])
        }
    }
    func blink() { flip(0.6, 0.05, happy ? 0.45 : 0.3) }
    func look(_ side: CGFloat, _ reach: CGFloat = 4.5) {
        if happy { flip(5, 0.1, 4.6) }
        figure.go([face], "transform.translation.x", 5, [(0, 0), (0.7, reach * side), (2.1, reach * side), (3, -reach * side), (4.2, -reach * side), (5, 0)])
        figure.go([torso], "transform.rotation.z", 5, [(0, 0), (0.8, 0.035 * side), (2.1, 0.035 * side), (3.1, -0.035 * side), (4.2, -0.035 * side), (5, 0)])
    }
    func wave(_ side: Int, _ seconds: Double = 3.4) {
        let s: CGFloat = side == 1 ? 1 : -1
        figure.go([arms[side]], "transform.translation.y", seconds, [(0, 0), (0.6, -6), (2.7, -6), (seconds, 0)])
        figure.go([arms[side]], "transform.translation.x", seconds, [(0, 0), (0.6, 3.5 * s), (2.7, 3.5 * s), (seconds, 0)])
        figure.go([arms[side]], "transform.rotation.z", seconds, [(0, 0), (0.6, -0.95 * s), (1, -0.35 * s), (1.4, -0.95 * s), (1.8, -0.35 * s), (2.2, -0.95 * s), (2.6, -0.5 * s), (seconds, 0)])
    }
}
