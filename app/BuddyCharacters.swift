import QuartzCore

/// What the block creatures have in common: arms to wave, legs to walk on, and a snore bubble.
class BlockFigure: BuddyFigure {
    var c: Creature!
    var bare: Bool { false }   // no hat on the creature itself
    override var eyes: CAShapeLayer? { c?.eyes }
    override func eyePath(_ look: Creature.Eyes) -> CGPath? { c?.path(look) }
    func dress(_ creature: Creature, _ k: CGFloat) {
        c = creature
        if !bare, let hat = hat(outfit.hat, k) { creature.torso.addSublayer(hat); part("hat", [hat], "transform.translation.y") }
        let bubble = picture(16, 16) { c in
            c.setFillColor(rgb(0xBFE9F7, 0.55)); c.fillEllipse(in: CGRect(x: 1, y: 1, width: 14, height: 14)); c.setStrokeColor(rgb(0xF2FCFF, 0.9)); c.setLineWidth(0.8); c.strokeEllipse(in: CGRect(x: 1, y: 1, width: 14, height: 14))
            c.setFillColor(rgb(0xFFFFFF, 0.9)); c.fillEllipse(in: CGRect(x: 4, y: 3.6, width: 3.4, height: 2.6))
        }
        bubble.anchorPoint = CGPoint(x: 0.1, y: 0.9); bubble.position = p(2 * k, -13 * k); bubble.opacity = 0; creature.torso.addSublayer(bubble)
        part("bub", [bubble], "transform.scale", 0.05); part("bubo", [bubble], "opacity"); part("cz", [creature.pose], "zPosition")
    }
    func arm(_ s: Score, _ side: String, _ from: Double, _ to: Double, _ up: CGFloat, _ ease: Score.Ease = .smooth) {
        s.m("a" + side, from, to, up, ease); s.m("a" + side + "x", from, to, max(0, up) * 6, ease); s.m("a" + side + "y", from, to, -max(0, up) * 13, ease)
    }
    func arms(_ s: Score, _ from: Double, _ to: Double, _ up: CGFloat, _ ease: Score.Ease = .smooth) { arm(s, "L", from, to, up, ease); arm(s, "R", from, to, up, ease) }
    /// Returns when the arm is down again.
    @discardableResult func wave(_ s: Score, _ side: String, _ t: Double, _ times: Int) -> Double {
        arm(s, side, t, t + 0.22, 1.15, .over)
        for i in 0..<times { let a = t + 0.22 + Double(i) * 0.34; s.m("a" + side, a, a + 0.17, 0.5); s.m("a" + side, a + 0.17, a + 0.34, 1.3) }
        let end = t + 0.5 + Double(times) * 0.34; arm(s, side, end - 0.28, end, 0); return end
    }
    override func airborne(_ s: Score, _ from: Double, _ to: Double) {
        let mid = (from + to) / 2
        arms(s, from - 0.18, from, -0.35); arms(s, from, from + 0.14, 1.1, .snap); arms(s, mid, to + 0.06, 0.5); arms(s, to + 0.06, to + 0.16, -0.3); arms(s, to + 0.16, to + 0.36, 0, .over)
        for i in 0..<c.legs.count { let out: CGFloat = i < 2 ? 1 : -1; s.m("l\(i)r", from, from + 0.14, 0.34 * out, .snap); s.m("l\(i)r", mid, to, 0) }
    }
    /// Legs in two pairs: one swings forward through the air while the other pushes back along the ground.
    private func legs(_ s: Score, _ from: Double, _ to: Double, _ pace: Double, _ side: CGFloat, _ swing: CGFloat, _ lift: CGFloat, _ y: String, _ base: CGFloat, _ bob: CGFloat) {
        let n = max(2, Int(((to - from) / pace).rounded())), step = (to - from) / Double(n)
        for i in 0..<n {
            let a = from + Double(i) * step, b = a + step, h = a + step / 2, last = i == n - 1
            s.m(y, a, h, base - bob, .rise); s.m(y, h, b, base, .fall)
            for l in 0..<c.legs.count {
                let flies = (l % 2 == 0) == (i % 2 == 0)
                if flies { s.m("l\(l)", a, h, -lift); s.m("l\(l)", h, b, 0) }
                s.m("l\(l)r", a, b, last ? 0 : flies ? -swing * side : swing * side, flies ? .smooth : .line)
            }
            s.m("aL", a, b, last ? 0 : i % 2 == 0 ? swing * 1.2 : -swing); s.m("aR", a, b, last ? 0 : i % 2 == 0 ? -swing : swing * 1.2)
            s.m("tilt", a, b, last ? 0 : side * 0.05 + (i % 2 == 0 ? 0.045 : -0.045))
        }
    }
    override func stride(_ s: Score, _ from: Double, _ to: Double, _ side: CGFloat) { legs(s, from, to, 0.13, side, 0.45, 6, "y", 0, 5) }
    /// Strolls to `x` and returns when it gets there. Looks where it is going.
    @discardableResult func walk(_ s: Score, _ t: Double, _ x: CGFloat, by part: String = "x", _ y: String = "y", base: CGFloat = 0, speed: CGFloat = 62) -> Double {
        let gap = x - s.now(part), side: CGFloat = gap > 0 ? 1 : -1, end = t + max(0.4, Double(abs(gap) / speed))
        s.m(part, t, end, x, .line); legs(s, t, end, 0.21, side, 0.34, 5, y, base, 2.6); s.m("fx", t, t + 0.2, 8 * side); s.m("fx", end - 0.05, end + 0.15, 0); return end
    }
    /// Climbs or jumps between places: over the edge of a window, or in and out of a car. `front` is whether it comes down in front.
    func vault(_ s: Score, _ t: Double, x: CGFloat, y: CGFloat, peak: CGFloat, air: Double = 0.55, size: CGFloat = 1, front: Bool) -> Double {
        let was = s.now("csy"), up = t + 0.18, mid = up + air * 0.45, down = up + air
        s.m("csy", t, up, was * 0.78); s.m("csx", t, up, was * 1.12); s.m("csy", up, mid, size * 1.1, .snap); s.m("csx", up, mid, size * 0.94, .snap)
        s.m("cy", up, mid, peak, .rise); s.m("cy", mid, down, y, .fall); s.m("cx", up, down, x, .line); s.jump("cz", front && self is ToyWindow ? up : mid, front ? 5 : 0); airborne(s, up, down)
        s.m("csy", down, down + 0.08, size * 0.74, .rise); s.m("csx", down, down + 0.08, size * 1.16, .rise); s.m("csy", down + 0.08, down + 0.32, size, .over); s.m("csx", down + 0.08, down + 0.32, size, .over)
        return down + 0.4
    }
    /// Turns right round on the spot. The face slides off one edge and comes back on the other.
    @discardableResult func twirl(_ s: Score, _ t: Double, _ turns: Int, _ q: Double = 0.1, look: Creature.Eyes = .happy) -> Double {
        var t = t; let w = s.now("csx")
        for _ in 0..<turns {
            s.eye(t, look); s.m("fx", t, t + q, 15, .fall); s.m("fsx", t, t + q, 0.25, .fall); s.m("csx", t, t + q, w * 0.68); s.eye(t + q, .none)
            s.m("csx", t + q, t + 2 * q, w); s.m("csx", t + 2 * q, t + 3 * q, w * 0.68); s.jump("fx", t + 3 * q - 0.01, -15); s.eye(t + 3 * q, look)
            s.m("fx", t + 3 * q, t + 4 * q, 0, .rise); s.m("fsx", t + 3 * q, t + 4 * q, 1, .rise); s.m("csx", t + 3 * q, t + 4 * q, w); t += 4 * q
        }
        return t
    }
    func snore(_ s: Score, _ t: Double, _ times: Int) -> Double {
        s.m("bubo", t, t + 0.1, 1)
        for i in 0..<times { let a = t + Double(i) * 1.2; s.m("tsy", a, a + 0.6, 1.1); s.m("tsy", a + 0.6, a + 1.2, 1); s.m("bub", a, a + 0.7, 1); if i < times - 1 { s.m("bub", a + 0.7, a + 1.2, 0.35) } }
        let pop = t + Double(times - 1) * 1.2 + 0.8; s.m("bub", pop, pop + 0.07, 1.5, .snap); s.m("bubo", pop, pop + 0.07, 0); return pop
    }
    /// Swinging from side to side with alternate arms, in time.
    func groove(_ s: Score, _ t: Double, _ n: Int, _ sway: CGFloat, by part: String, _ y: String, base: CGFloat = 0, notes: CGFloat? = nil) -> Double {
        let beat = 0.27
        for i in 0..<n {
            let a = t + Double(i) * beat, side: CGFloat = i % 2 == 0 ? 1 : -1, last = i == n - 1
            s.m(part, a, a + beat, last ? 0 : side * sway); s.m("tilt", a, a + beat, last ? 0 : side * 0.17); s.m(y, a, a + beat / 2, base - 6, .rise); s.m(y, a + beat / 2, a + beat, base, .fall)
            s.m("tsy", a, a + beat / 2, 1.08); s.m("tsy", a + beat / 2, a + beat, last ? 1 : 0.9); arm(s, "L", a, a + beat, last ? 0 : i % 2 == 0 ? 1.2 : -0.3); arm(s, "R", a, a + beat, last ? 0 : i % 2 == 0 ? -0.3 : 1.2)
            for l in 0..<c.legs.count { s.m("l\(l)r", a, a + beat, last ? 0 : (l < 2) == (i % 2 == 0) ? side * 0.4 : 0) }
            if let notes, i % 2 == 0 { let q: CGFloat = i % 4 == 0 ? 1 : -1; bit(s, .note, a, 1.4, from: (q * 34, notes), to: (q * 48, notes - 26), size: 15, spin: 0.4) }
        }
        return t + Double(n) * beat
    }
    /// Small signs of life that suit any creature. Returns false if it was something else.
    func beat(_ move: String, _ s: Score) -> Bool {
        let side: CGFloat = Bool.random() ? 1 : -1
        switch move {
        case "blink":
            if mood == .calm { s.eye(0.05, .shut); s.eye(0.3, .rest); s.length = 0.5; break }
            s.eye(0, .shut); s.eye(0.14, .open); s.eye(0.4, .shut); s.eye(0.54, .rest); s.m("tsy", 0, 0.14, 0.94); s.m("tsy", 0.14, 0.4, 1.03); s.m("tsy", 0.4, 0.6, 1)
        case "look":
            s.eye(0, .open); s.eye(1.05, .shut); s.eye(1.17, .open); s.eye(2.2, .rest)
            for (part, far) in [("fx", 7), ("tilt", 0.09)] as [(String, CGFloat)] { s.m(part, 0.05, 0.3, far * side, .over); s.m(part, 1, 1.3, -far * side, .over); s.m(part, 2, 2.3, 0) }
            s.m("fy", 0.05, 0.3, -2.5); s.m("fy", 2, 2.3, 0)
        case "wink": s.eye(0.1, .wink); s.eye(0.75, .rest); s.m("tilt", 0, 0.2, 0.14, .over); s.m("tilt", 0.7, 1, 0); arm(s, "L", 0.05, 0.25, 0.9, .over); arm(s, "L", 0.7, 1, 0)
        case "tap": for i in 0..<4 { let t = Double(i) * 0.24; s.m("l3r", t, t + 0.12, -0.5); s.m("l3r", t + 0.12, t + 0.24, 0) }; s.m("fy", 0, 0.2, 2); s.m("fy", 0.9, 1.1, 0); s.wag("tilt", 0, 0.96, 0.06, 0.24)
        case "shimmy": s.eye(0, .happy); s.eye(1, .rest); s.wag("tilt", 0, 1, 0.12, 0.14, fades: true); arms(s, 0, 0.15, 0.7); arms(s, 0.8, 1.05, 0)
        default: return false
        }
        return true
    }
}

/// A. The plush toy on its own. Rests with squeezed eyes and opens them to look around. The whole screen is its playground.
final class PlushBlock: BlockFigure {
    override var tall: CGFloat { 67 }
    override var hatSize: CGFloat { 1.16 }
    override var shows: [String] { ["hide", "roam", "cartwheel", "bounce", "twirl", "dance", "nap", "butterfly", "love", "sneeze"] }
    override var beats: [String] { ["blink", "look", "wink", "tap", "shimmy", "skip"] }
    override func build() {
        dress(Creature(self, scale: 1.16, skin: .felt, happy: true), 1.16); pose.addSublayer(c.pose)
        let fly = CALayer(); fly.position = p(50, floor)
        let wings = [-1, 1].map { (side: CGFloat) -> CALayer in
            let w = picture(9, 13) { c in
                c.setFillColor(rgb(0x7FD6F0)); c.fillEllipse(in: CGRect(x: 0.4, y: 0.4, width: 8.6, height: 7.4)); c.setFillColor(rgb(0x4FA9DE)); c.fillEllipse(in: CGRect(x: 2, y: 6.6, width: 6.6, height: 5.8)); c.setFillColor(rgb(0xF6FCFF)); c.fillEllipse(in: CGRect(x: 2.4, y: 2.6, width: 2.8, height: 2.6))
            }
            let hinge = CALayer(); hinge.transform = CATransform3DMakeScale(-side, 1, 1); w.anchorPoint = CGPoint(x: 1, y: 0.5); hinge.addSublayer(w); fly.addSublayer(hinge); return w
        }
        fly.opacity = 0; root.addSublayer(fly)
        part("bx", [fly], "transform.translation.x"); part("by", [fly], "transform.translation.y"); part("bo", [fly], "opacity"); part("flap", wings, "transform.scale.x", 1); part("bz", [fly], "transform.rotation.z")
    }
    /// Looks in around one side of the screen and slips away again.
    private func side(_ s: Score, _ t: Double, _ side: CGFloat, _ look: Creature.Eyes, _ stay: Double) -> Double {
        s.jump("x", t, off(side)); s.jump("spin", t, side * -0.24); s.eye(t, .open); arm(s, side > 0 ? "L" : "R", t, t + 0.05, 0.9)
        s.m("x", t + 0.05, t + 0.45, edge(side) + side * 4, .over); s.m("fx", t + 0.5, t + 0.7, -7 * side); s.m("fy", t + 0.8, t + 0.95, -5); s.m("fy", t + 1.05, t + 1.2, 3); s.eye(t + 1.1, look)
        let out = t + 1.1 + stay; s.m("x", out, out + 0.2, off(side), .fall); arm(s, side > 0 ? "L" : "R", out + 0.2, out + 0.25, 0); s.jump("fx", out + 0.22, 0); s.jump("fy", out + 0.22, 0); s.jump("spin", out + 0.22, 0); return out + 0.25
    }
    override func perform(_ move: String, _ s: Score) {
        if beat(move, s) { return }
        let far = reach(1), near = reach(-1)
        switch move {
        case "enter":   // falls in, bounces, shakes itself, waves
            snow(s); s.set("y", above); s.eye(0, .wide); s.set("sy", 1.12); s.set("sx", 0.94)
            arms(s, 0, 0.05, 1.2); s.m("y", 0.15, 0.7, 0, .fall); puffs(s, 0.7, x: 0); s.eye(0.7, .happy)
            var t = land(s, 0.7, 1.35); arms(s, 0.7, 0.8, -0.5); arms(s, 0.8, 0.86, 0); t = hop(s, t - 0.02, min(sky, 26), 0.46); t = hop(s, t - 0.1, 9, 0.28, soft: 0.6)
            s.wag("tilt", t, t + 0.84, 0.17, 0.12, fades: true); for i in 0..<4 { s.wag("l\(i)r", t, t + 0.6, i % 2 == 0 ? 0.25 : -0.25, 0.12) }
            t += 0.9; s.eye(t, .open); s.m("tilt", t, t + 0.25, -0.14, .over); wave(s, "R", t, 3); hearts(s, t + 0.5, 4, y: -66); s.eye(t + 0.45, .happy); s.m("tilt", t + 1.3, t + 1.6, 0)
        case "pop":
            s.set("y", below); s.eye(0, .wide); s.m("y", 0, 0.42, -10, .snap); s.m("y", 0.42, 0.62, 0, .fall); s.eye(0.5, .rest); arms(s, 0, 0.2, 1.1); arms(s, 0.6, 0.85, 0); land(s, 0.62, 0.8)
        case "exit":
            s.eye(0, .happy); let t = wave(s, "L", 0, 1) - 0.1; s.m("x", t, t + 0.25, -8); s.m("lean", t, t + 0.25, -0.12); s.m("lean", t + 0.25, t + 0.4, 0.08)
            dash(s, t + 0.25, t + 1.15, off(1), .fall); for i in 0..<4 { let x = CGFloat(i) * 22 - 10; bit(s, .puff, t + 0.35 + Double(i) * 0.13, 0.6, from: (x, -4), to: (x - 14, -12), size: 13, grow: 1.4) }; s.stays = true
        case "hide":   // hide and seek, with everyone in the car as the seekers
            s.eye(0, .open); s.m("fx", 0, 0.2, -7); s.m("fx", 0.45, 0.7, 7); var t = walk(s, 0.8, off(1), speed: 88)
            t = side(s, t + 0.35, 1, .wink, 0.7)
            s.jump("x", t, -min(near, 30)); s.jump("y", t, below); s.eye(t, .open); s.m("y", t + 0.3, t + 0.6, fromBottom(38), .over)   // up from below
            s.m("fx", t + 0.7, t + 0.85, -7); s.m("fx", t + 1.15, t + 1.35, 7); s.eye(t + 1.6, .wide); s.m("y", t + 1.75, t + 1.95, below, .fall); t += 2
            s.jump("fx", t, 0); s.jump("x", t, min(far, 26)); s.jump("spin", t, .pi); s.jump("y", t, fromTop(-50)); s.eye(t, .open); arms(s, t, t + 0.05, 0.7)   // head first from above
            s.m("y", t + 0.3, t + 0.75, fromTop(6), .over); s.m("spin", t + 0.8, t + 1.1, .pi + 0.16); s.m("spin", t + 1.1, t + 1.5, .pi - 0.16); s.m("spin", t + 1.5, t + 1.8, .pi); s.eye(t + 1.3, .happy); s.m("y", t + 2, t + 2.2, fromTop(-50), .fall); t += 2.25
            arms(s, t, t + 0.05, 0); s.jump("x", t, off(-1)); s.jump("spin", t + 0.05, 0); s.jump("y", t + 0.05, 0); t = side(s, t + 0.2, -1, .happy, 0.35)
            s.jump("x", t, off(-1)); s.eye(t, .happy); dash(s, t + 0.1, t + 1, 8, .rise); s.m("lean", t + 0.95, t + 1.1, -0.16, .snap); s.m("lean", t + 1.1, t + 1.35, 0); s.m("x", t + 1.1, t + 1.4, 0); bit(s, .puff, t + 1, 0.7, from: (28, -3), to: (44, -9), size: 16, grow: 1.5)
            t = hop(s, t + 1.4, min(sky, 22), 0.45); hearts(s, t - 0.5, 4, y: -66)
        case "roam":   // walks and jumps all over the place
            let left = max(near, min(112, -edge(-1) - 46)), right = max(far, min(60, edge(1) - 46)); s.eye(0, .open)
            var t = walk(s, 0.1, -left * 0.45); t = hop(s, t, sky * 0.6, 0.5, x: -left); s.eye(t, .wide); t = hop(s, t - 0.05, sky, 0.62); s.eye(t - 0.4, .happy); puffs(s, t - 0.38, x: -left)   // up to the top
            for (i, x) in [-left * 0.5, 0, right * 0.6].enumerated() { t = hop(s, t - 0.1, sky * (0.5 + 0.25 * CGFloat(i)), 0.46, x: x) }
            s.eye(t, .open); t = walk(s, t, off(1), speed: 80)   // out on the right, over the top, and back in from the left
            s.jump("x", t + 0.2, off(-1)); s.eye(t + 0.2, .happy); t = walk(s, t + 0.3, -left * 0.5, speed: 95); s.m("spin", t + 0.2, t + 0.85, 2 * .pi); t = hop(s, t, sky, 0.65, x: 0); s.jump("spin", t, 0); puffs(s, t - 0.38, x: 0); s.eye(t, .happy); arms(s, t, t + 0.2, 1.2, .over); arms(s, t + 0.7, t + 0.95, 0)
        case "cartwheel":
            s.eye(0, .open); s.m("lean", 0, 0.3, -0.16); arms(s, 0, 0.3, 1.1)
            func over(_ t: Double, _ x: CGFloat, _ angle: CGFloat) { s.m("x", t, t + 0.75, x); s.m("spin", t, t + 0.75, angle); for i in 0..<4 { let a = t + Double(i) * 0.1875; s.m("y", a, a + 0.09, -11, .rise); s.m("y", a + 0.09, a + 0.1875, i % 2 == 0 ? -2 : 0, .fall) } }
            s.m("lean", 0.3, 0.45, 0); s.eye(0.35, .happy); over(0.35, far, 2 * .pi); var t = land(s, 1.1, 0.8); over(t, -near, 0); t = land(s, t + 0.75, 0.8)
            over(t, 0, 2 * .pi); t = land(s, t + 0.75, 1); s.jump("spin", t, 0); arms(s, t - 0.3, t, 1.2, .over); puffs(s, t - 0.38, x: 0); hearts(s, t - 0.2, 2, y: -66); arms(s, t + 0.7, t + 1, 0)
        case "bounce":
            s.eye(0, .open); var t = hop(s, 0, sky * 0.4, 0.36, x: -near * 0.6); t = hop(s, t - 0.02, sky * 0.7, 0.48, x: far * 0.6); s.eye(t, .wide)
            s.m("sy", t, t + 0.3, 0.6); s.m("sx", t, t + 0.3, 1.25); arms(s, t, t + 0.3, -0.5); t += 0.32   // a deep one
            s.eye(t, .happy); s.m("spin", t + 0.25, t + 0.85, 2 * .pi); t = hop(s, t, sky, 0.75, x: 0); s.jump("spin", t, 0); puffs(s, t - 0.38, x: 0); s.wag("tilt", t, t + 0.6, 0.1, 0.12, fades: true)
        case "twirl":
            arms(s, 0, 0.25, -0.5); s.m("sy", 0, 0.25, 0.86); s.m("sy", 0.25, 0.45, 1.08); arms(s, 0.25, 0.5, 1.1); s.m("y", 0.25, 0.6, -8)
            let t = twirl(s, 0.3, 4, 0.085); s.m("y", t, t + 0.15, 0, .fall); s.m("sy", t, t + 0.2, 1); s.wag("lean", t + 0.15, t + 1.3, 0.15, 0.28, fades: true); arms(s, t + 0.1, t + 0.5, 0); s.eye(t + 0.1, .wide); s.eye(t + 1.2, .rest)
            for i in 0..<6 { let a = CGFloat(i) * 1.05; bit(s, .spark, 0.6 + Double(i) * 0.17, 0.8, from: (cos(a) * 38, -36 + sin(a) * 28), to: (cos(a) * 60, -36 + sin(a) * 40), size: 14, spin: 1.2) }
        case "dance", "music": s.eye(0, .happy); var t = groove(s, 0, move == "music" ? 16 : 10, 17, by: "x", "y", notes: -62); t = twirl(s, t, 2, 0.08); hop(s, t, 16, 0.4)
        case "hello":
            s.eye(0, .open); s.m("tilt", 0, 0.25, -0.18, .over); let t = wave(s, "R", 0.05, 4); s.eye(0.5, .happy); s.m("tilt", t - 0.3, t, 0); hop(s, t + 0.02, 14, 0.4); hearts(s, 0.6, 3, y: -66)
        case "goodbye": s.eye(0, .open); s.m("tilt", 0, 0.3, 0.16, .over); let t = wave(s, "L", 0.1, 4); s.eye(0.9, .happy); s.m("tilt", t - 0.3, t, 0); s.eye(t, .shut); s.m("tsy", t, t + 0.5, 1.1); s.m("tsy", t + 0.5, t + 0.9, 1)
        case "nap":
            s.eye(0, .open); s.eye(0.4, .shut); s.eye(0.7, .open); s.eye(1, .shut); s.m("sy", 0.4, 1.2, 0.84); s.m("sx", 0.4, 1.2, 1.09); s.m("tilt", 0.8, 1.5, 0.17); arms(s, 0.6, 1.2, -0.6)
            let t = snore(s, 1.3, 3); s.eye(t, .wide); s.m("tilt", t, t + 0.1, 0); s.m("sy", t, t + 0.1, 0.8); s.m("sx", t, t + 0.1, 1.1); hop(s, t + 0.12, 20, 0.4); s.eye(t + 1.2, .shut); s.eye(t + 1.35, .open); s.m("fx", t + 1.2, t + 1.4, -7); s.m("fx", t + 1.7, t + 1.9, 7); s.m("fx", t + 2.1, t + 2.3, 0)
        case "butterfly":   // it follows one with its eyes, jumps for it, and ends up wearing it
            let path: [(Double, CGFloat, CGFloat)] = [(0, -near - 60, -70), (0.7, -near - 10, -34), (1.3, -30, -76), (1.9, 0, -78), (2.5, 34, -80), (3.1, 40, -46), (3.7, 14, -84), (4.3, 0, -68 - crown)]
            s.set("bx", path[0].1); s.set("by", path[0].2); s.set("bo", 1); for (a, b) in zip(path, path.dropFirst()) { s.m("bx", a.0, b.0, b.1); s.m("by", a.0, b.0, b.2) }
            s.wag("flap", 0, 4.32, 0.35, 0.09); s.m("bz", 0, 1, 0.3); s.m("bz", 2, 3, -0.3); s.m("bz", 3.6, 4.2, 0)
            s.eye(0.2, .open); s.m("fx", 0.2, 0.7, -8); s.m("tilt", 0.2, 0.7, -0.08); s.m("fx", 1.2, 1.9, 0); s.m("fy", 1.2, 1.9, -5); s.m("fx", 1.9, 2.5, 8); s.m("tilt", 1.9, 2.5, 0.1); s.eye(2.4, .wide)
            hop(s, 2.55, min(sky, 18), 0.42, x: min(18, far)); s.eye(3.3, .open); s.m("tilt", 3.2, 3.6, 0); s.m("fx", 3.3, 3.7, 0); s.m("x", 3.55, 4, 0); s.eye(4.3, .shut); s.eye(4.45, .open); s.m("fy", 4.3, 4.5, -7); s.eye(4.9, .heart)
            s.m("flap", 4.6, 5, 0.45); s.m("flap", 5, 5.4, 1); s.m("flap", 5.4, 5.8, 0.45); s.m("flap", 5.8, 6, 1); s.eye(6.1, .open); s.wag("flap", 6, 7.08, 0.35, 0.09); s.m("bx", 6.1, 7, off(1) + 30, .fall); s.m("by", 6.1, 7, -96); s.m("fx", 6.2, 6.7, 8); s.m("bo", 7, 7.05, 0); s.m("fy", 6.9, 7.1, 0); wave(s, "R", 6.3, 2)
        case "love":
            s.eye(0, .wide); s.m("sy", 0, 0.2, 0.86); s.eye(0.3, .heart); s.m("sy", 0.2, 0.4, 1.1, .snap); s.m("sy", 0.5, 0.7, 1); arms(s, 0.2, 0.45, 0.8)
            for i in 0..<4 { let t = 0.7 + Double(i) * 0.42; s.m("sy", t, t + 0.14, 1.09); s.m("sx", t, t + 0.14, 1.08); s.m("sy", t + 0.14, t + 0.42, 1); s.m("sx", t + 0.14, t + 0.42, 1) }   // a heartbeat
            s.wag("tilt", 0.7, 2.7, 0.1, 0.5); hearts(s, 0.5, 6, y: -64); hearts(s, 1.6, 6, y: -62); arms(s, 2.4, 2.7, 0); s.eye(2.6, .happy); s.length = 2.9
        case "sneeze":
            s.eye(0, .open); s.wag("fx", 0, 0.5, 2, 0.1); s.eye(0.5, .shut); s.m("lean", 0.5, 1.3, -0.17); s.m("sy", 0.5, 1.3, 1.12); arms(s, 0.5, 1.3, 0.8); s.m("fy", 0.5, 1.3, -5)
            s.eye(1.38, .happy); s.m("lean", 1.38, 1.48, 0.24, .snap); s.m("sy", 1.38, 1.48, 0.78, .snap); arms(s, 1.38, 1.5, -0.6, .snap); s.m("fy", 1.38, 1.48, 4, .snap); s.m("x", 1.42, 1.8, -min(near, 26), .snap)
            for i in 0..<5 { let y = -34 + CGFloat(i - 2) * 7; bit(s, .puff, 1.42, 0.8, from: (14, -26), to: (52 + CGFloat(i % 2) * 14, y), size: 11 + CGFloat(i % 3) * 3, grow: 1.6) }
            s.m("lean", 1.7, 2, 0, .over); s.m("sy", 1.7, 2, 1, .over); arms(s, 1.8, 2.1, 0); s.m("fy", 1.8, 2, 0); s.eye(1.95, .wide); s.eye(2.7, .shut); s.eye(2.85, .open); walk(s, 2.9, 0)
        case "message": s.eye(0, .wide); hop(s, 0, 18, 0.36); s.m("tilt", 1, 1.2, 0.14, .over); s.m("fx", 1, 1.2, 8); s.m("fy", 1, 1.2, -5); arm(s, "R", 1, 1.2, 1.1, .over); s.eye(1.3, .open); s.m("tilt", 2.2, 2.5, 0); arm(s, "R", 2.2, 2.5, 0); s.m("fx", 2.2, 2.5, 0); s.m("fy", 2.2, 2.5, 0)
        case "skip": s.eye(0, .happy); s.eye(0.9, .rest); hop(s, 0, 12, 0.36, soft: 0.7)
        default:   // giggle
            s.eye(0, .happy); s.m("sy", 0, 0.1, 0.78, .snap); s.m("sx", 0, 0.1, 1.16, .snap); s.m("sy", 0.1, 0.3, 1.05); s.m("sx", 0.1, 0.3, 1); s.m("sy", 0.3, 0.4, 1); arms(s, 0, 0.15, 0.9); s.wag("tilt", 0.1, 1.2, 0.13, 0.1, fades: true); for i in 0..<3 { let t = 0.4 + Double(i) * 0.24; s.m("y", t, t + 0.12, -6, .rise); s.m("y", t + 0.12, t + 0.24, 0, .fall) }
            arms(s, 0.95, 1.2, 0); hearts(s, 0.1, 2, y: -66)
        }
    }
}

/// B. A game sprite: small pictures, 30 pixels square, swapped a few times a second. It moves in steps of whole pixels, and has the run of the screen.
final class PixelBlock: BuddyFigure {
    private enum Eyes { case open, happy, shut, wide, wink, heart }
    private struct Frame: Hashable { var sink = 0, hop = 0, left = 0, right = 0, legs = [0, 0, 0, 0], eyes = Eyes.open, look = 0, gaze = 0, lean = 0, bubble = 0, back = false }
    private var sprite = CALayer(), glasses = CALayer(), frames: [(Double, Frame)] = [], drawn: [Frame: CGImage] = [:], sway: Timer?
    private let cell: CGFloat = 100 / 30
    override var blocky: Bool { true }
    override var floor: CGFloat { 93 }
    override var middle: CGFloat { 30 }
    override var tall: CGFloat { 60 }
    override var hatSize: CGFloat { 1.1 }
    override var proud: String { "skip" }
    override var shows: [String] { (edge(1) - edge(-1) > 160 ? ["platform"] : []) + ["hide", "victory", "coin", "shades", "nap", "moonwalk", "juggle", "grow", "invaders", "love"].filter { $0 != "shades" || outfit.glasses == .none } }
    override var beats: [String] { ["blink", "look", "wink", "tap", "skip"] }

    override func build() {
        let c = max(1, (100 * u * px / 30).rounded(.down)) / px, corner = ((100 * u - 30 * c) / 2 * px).rounded() / px   // whole screen pixels, so edges stay sharp
        sprite = CALayer(); sprite.frame = CGRect(x: corner - 50 * u, y: corner - floor * u, width: 30 * c, height: 30 * c); sprite.magnificationFilter = .nearest; sprite.contents = still(Frame()); pose.addSublayer(sprite)
        glasses = self.sprite(["1111111111111111", "0122211001222110", "0112111001121110", "0011110000111100"], ["1": 0x11151C, "2": 0x8FD3F0]); glasses.frame = CGRect(x: sprite.frame.minX + 7 * c, y: sprite.frame.minY + 7 * c, width: 16 * c, height: 16 * c); glasses.opacity = 0; pose.addSublayer(glasses)
        part("show", [sprite], "opacity", 1); part("gy", [glasses], "transform.translation.y"); part("go", [glasses], "opacity")
    }
    private func still(_ f: Frame) -> CGImage {
        if let done = drawn[f] { return done }
        let c = CGContext(data: nil, width: 30, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: 30); c.scaleBy(x: 1, y: -1)
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt) { c.setFillColor(rgb(color)); c.fill(CGRect(x: x, y: y, width: w, height: h)) }
        let dye = Dye.of(outfit.color).pixel, base = dye[0], light = dye[1], dark = dye[2], ink: UInt = 0x1C1210
        let floor = 28 - f.hop, x = 5 + f.lean, y = 10 + f.sink - f.hop, h = 14, mid = y + 6
        for i in 0..<4 { let lx = 6 + i * 5, top = y + h, long = floor - top - f.legs[i]; if long > 0 { box(lx, top, 3, long, base); box(lx + 2, top, 1, long, dark); box(lx, top + long - 1, 3, 1, dark) } }
        for (ax, up, inner) in [(x - 3, f.left, x - 1), (x + 20, f.right, x + 20)] {   // a raised arm keeps its inner column against the body
            let ay = mid - up; box(ax, ay, 3, 5, base); box(ax, ay, 3, 1, light); box(ax, ay + 4, 3, 1, dark); box(inner, ay + 1, 1, 3, dark)
            if outfit.neck == .hoodie { let sx = ax < x ? ax + 1 : ax; box(sx, ay, 2, 1, 0x8490C0); box(sx, ay + 1, 2, 3, 0x5A6596); box(sx, ay + 4, 2, 1, 0x363E6B) }   // a sleeve, and the hand sticking out
        }
        box(x + 1, y, 18, h, base); box(x, y + 1, 20, h - 2, base)
        box(x + 1, y, 18, 1, light); box(x, y + 1, 1, h - 3, light); box(x + 2, y + 2, 3, 1, light); box(x + 2, y + 3, 1, 1, light)
        box(x + 1, y + h - 1, 18, 1, dark); box(x + 19, y + 2, 1, h - 3, dark); box(x + 18, y + h - 2, 1, 1, dark)
        func wear(_ cloth: PixelCloth?, _ shift: Int = 0) { guard let cloth else { return }; for (row, line) in cloth.rows.enumerated() { for (col, d) in line.enumerated() { if let color = cloth.colors[d] { box(x + cloth.x + col + shift, y + cloth.y + row, 1, 1, color) } } } }
        let neck = PixelCloth.neck(outfit.neck); wear(neck.around); if !f.back { wear(neck.front) }
        let e = f.look, ey = y + 4 + f.gaze
        func block(_ w: Int, _ h: Int, _ up: Int) { for q in [x + 5 + e, x + 15 + e] { box(q - w / 2, ey - up, w, h, ink) } }
        func chevron(_ right: Bool) { for (row, d) in [0, 1, 2, 1, 0].enumerated() { box(right ? x + 15 - d + e : x + 3 + d + e, ey + row, 2, 1, ink) } }
        if !f.back, outfit.glasses == .none || outfit.glasses == .round {   // the others cover its eyes, and a squeezed eye would stick out below
            switch f.eyes {
            case .open: block(2, 4, 0)
            case .happy: chevron(false); chevron(true)
            case .wink: box(x + 4 + e, ey, 2, 4, ink); chevron(true)
            case .shut: box(x + 3 + e, ey + 3, 4, 1, ink); box(x + 13 + e, ey + 3, 4, 1, ink)
            case .wide: block(4, 5, 1); for q in [x + 4 + e, x + 14 + e] { box(q, ey, 1, 1, 0xFFFFFF) }
            case .heart: for q in [x + 3 + e, x + 12 + e] { for (row, line) in ["11011", "11111", "01110", "00100"].enumerated() { for (col, on) in line.enumerated() where on == "1" { box(q + col, ey + row, 1, 1, 0xA80F3A) } } }
            }
        }
        if !f.back { wear(PixelCloth.glasses(outfit.glasses), e) }
        wear(PixelCloth.hat(outfit.hat))
        if f.bubble > 0 { let r = f.bubble, bx = x + 9, by = ey + 7 - r; if r < 3 { box(bx, by, r + 1, r + 1, 0x9ADBF0) } else { box(bx + 1, by, 2, 4, 0x9ADBF0); box(bx, by + 1, 4, 2, 0x9ADBF0) }; if r > 1 { box(bx + 1, by + 1, 1, 1, 0xFFFFFF) } }
        let done = c.makeImage()!; drawn[f] = done; return done
    }
    /// Breathing is a picture change about once a second, with nothing at all in between.
    override func breathe(after: Double) {
        sway?.invalidate(); var low = false
        let t = Timer(fire: Date() + after + 0.6, interval: mood == .calm ? 2.4 : 1.2, repeats: true) { [weak self] t in
            guard let self, self.mood != .still, self.root.superlayer != nil else { t.invalidate(); return }
            low.toggle(); CATransaction.begin(); CATransaction.setDisableActions(true); self.sprite.contents = self.still(Frame(sink: low ? 1 : 0)); CATransaction.commit()
        }
        t.tolerance = 0.2; RunLoop.main.add(t, forMode: .common); sway = t
    }
    override func stop() { sway?.invalidate(); sway = nil; sprite.removeAllAnimations(); super.stop() }

    /// Everything in steps: positions sampled fifteen times a second and rounded to whole pixels.
    override func emit(_ s: Score, _ start: Double) {
        func step(_ path: String, _ values: [Any], _ times: [Double], _ long: Double, _ layers: [CALayer]) {
            let a = CAKeyframeAnimation(keyPath: path); a.calculationMode = .discrete; a.values = values; a.keyTimes = times.map { NSNumber(value: $0 / long) } + [1]; a.duration = long; a.beginTime = start
            a.fillMode = s.fill; a.isRemovedOnCompletion = !s.stays; layers.forEach { $0.add(a, forKey: "\(path) \(start)") }
        }
        if let y = s.tracks["y"], s.tracks["shade"] == nil { s.shadeFollows(y, sky) }
        for (name, keys) in s.finished {
            guard let part = parts[name] else { continue }
            let long = keys.last!.t, moves = part.path.contains("translation"), times = Array(Swift.stride(from: 0, to: long - 0.004, by: 1.0 / 15)) + (s.stays ? [long - 0.003] : []); var k = 0
            let values = times.map { t -> CGFloat in
                while k + 1 < keys.count - 1, keys[k + 1].t <= t + 0.004 { k += 1 }
                let a = keys[k], b = keys[k + 1], v = a.v + (b.v - a.v) * CGFloat(b.ease.at(min(1, max(0, (t - a.t) / max(0.001, b.t - a.t)))))
                if t > long - 0.0035 { return moves ? (b.v / cell).rounded() * cell * u : b.v }
                return moves ? (v / cell).rounded() * cell * u : v
            }
            step(part.path, values, times, long, part.layers)
        }
        if !frames.isEmpty { let long = max(s.length, frames.last!.0 + 0.1); step("contents", frames.map { still($0.1) }, frames.map(\.0), long, [sprite]) }
    }
    private func at(_ t: Double, _ f: Frame) { frames.append((t, f)) }
    private func leap(_ s: Score, _ t: Double, _ high: CGFloat, _ air: Double = 0.5, x: CGFloat? = nil, eyes: Eyes = .happy) -> Double {
        at(t, Frame(sink: 3, left: -1, right: -1, eyes: eyes)); at(t + 0.17, Frame(left: 5, right: 5, eyes: eyes)); at(t + 0.17 + air * 0.4, Frame(left: 4, right: 4, legs: [1, 2, 2, 1], eyes: eyes)); at(t + 0.17 + air, Frame(sink: 3, left: -1, right: -1, eyes: eyes)); at(t + 0.34 + air, Frame(eyes: eyes))
        s.m("y", t + 0.17, t + 0.17 + air / 2, -high, .rise); s.m("y", t + 0.17 + air / 2, t + 0.17 + air, 0, .fall); if let x { s.m("x", t + 0.17, t + 0.17 + air, x, .line) }
        return t + 0.42 + air
    }
    /// A four-legged trot; faster is a run.
    @discardableResult private func walk(_ s: Score, _ t: Double, _ x: CGFloat, speed: CGFloat = 62, eyes: Eyes = .open) -> Double {
        let gap = x - s.now("x"), side = gap > 0 ? 1 : -1, end = t + max(0.3, Double(abs(gap) / speed)), pace = speed > 100 ? 0.1 : 0.16; s.m("x", t, end, x, .line); var a = t, i = 0
        while a < end - 0.04 { let odd = i % 2; at(a, Frame(hop: odd, left: odd * 2, right: 2 - odd * 2, legs: odd == 0 ? [2, 0, 2, 0] : [0, 2, 0, 2], eyes: eyes, look: side * 2, lean: speed > 100 ? side : 0)); a += pace; i += 1 }
        return end
    }
    private func dance(_ s: Score, _ t: Double, _ n: Int, notes: Bool = false) -> Double {
        for i in 0..<n {
            let a = t + Double(i) * 0.25, odd = i % 2; at(a, Frame(hop: odd, left: odd * 5, right: 5 - odd * 5, legs: odd == 0 ? [2, 0, 2, 0] : [0, 2, 0, 2], eyes: .happy, lean: odd * 2 - 1)); s.m("x", a, a + 0.12, i == n - 1 ? 0 : CGFloat(odd * 2 - 1) * -4 * cell)
            if i % 2 == 0 { let side: CGFloat = i % 4 == 0 ? 1 : -1; bit(s, notes ? .note : .heart, a, 1.3, from: (side * 30, -58), to: (side * 44, -84), size: 14) }
        }
        return t + Double(n) * 0.25
    }
    private func spin(_ t: Double) -> Double {
        var t = t; for _ in 0..<2 { for f in [Frame(left: 2, right: 2, eyes: .happy, look: 2), Frame(left: 2, right: 2, back: true), Frame(left: 2, right: 2, back: true), Frame(left: 2, right: 2, eyes: .happy, look: -2)] { at(t, f); t += 0.09 } }; return t
    }
    /// The sprite cut into squares, each falling into place or flying off.
    private func pieces(_ s: Score, _ f: Frame, _ long: Double, _ place: (Int, Int, Double) -> (CGFloat, CGFloat, CGFloat)) {
        let whole = still(f)
        for row in (outfit.hat == .none ? 1 : 0)..<6 { for col in 0..<6 {
            guard let cut = whole.cropping(to: CGRect(x: col * 5, y: row * 5, width: 5, height: 5)) else { continue }
            let l = CALayer(), side = sprite.bounds.width / 6; l.contents = cut; l.magnificationFilter = .nearest; l.opacity = 0
            l.frame = CGRect(x: sprite.frame.minX + CGFloat(col) * side, y: sprite.frame.minY + CGFloat(row) * side, width: side, height: side); world.addSublayer(l)
            let times = Array(Swift.stride(from: 0, to: long, by: 1.0 / 20)), spots = times.map { place(row, col, $0) }, g = CAAnimationGroup(); g.duration = long
            let tracks: [(String, [CGFloat])] = [("transform.translation.x", spots.map { ($0.0 / cell).rounded() * cell * u }), ("transform.translation.y", spots.map { ($0.1 / cell).rounded() * cell * u }), ("opacity", spots.map { $0.2 })]
            g.animations = tracks.map { path, v in
                let a = CAKeyframeAnimation(keyPath: path); a.calculationMode = .discrete; a.values = v; a.keyTimes = times.map { NSNumber(value: $0 / long) } + [1]; a.duration = long; return a
            }
            s.bit(l, g, 0)
        } }
    }
    private func side(_ s: Score, _ t: Double, _ side: CGFloat, _ eyes: Eyes, _ stay: Double) -> Double {
        let q = Int(side), up = side > 0 ? Frame(left: 4) : Frame(right: 4); func f(_ e: Eyes, _ look: Int, _ gaze: Int = 0) -> Frame { var f = up; f.eyes = e; f.look = look; f.gaze = gaze; return f }
        s.jump("x", t, off(side)); at(t, f(.open, 0)); s.m("x", t + 0.05, t + 0.35, edge(side) + side * 3, .rise); at(t + 0.5, f(.open, -2 * q)); at(t + 0.85, f(.open, -2 * q, -1)); at(t + 1.05, f(.open, -q, 1)); at(t + 1.25, f(eyes, -q))
        s.m("x", t + 1.25 + stay, t + 1.45 + stay, off(side), .fall); return t + 1.5 + stay
    }
    override func perform(_ move: String, _ s: Score) {
        frames = []; defer { s.length = max(s.length, (frames.last?.0 ?? 0) + 0.12) }
        let far = reach(1), near = reach(-1), side = Bool.random() ? 1 : -1
        switch move {
        case "blink": if mood == .calm { at(0, Frame(eyes: .shut)); at(0.25, Frame()) } else { at(0, Frame(eyes: .shut)); at(0.17, Frame()); at(0.4, Frame(eyes: .shut)); at(0.55, Frame()) }
        case "look": at(0, Frame(look: side)); at(0.1, Frame(look: 2 * side, gaze: -1)); at(0.9, Frame(eyes: .shut)); at(1.05, Frame(look: -2 * side)); at(1.9, Frame(look: -side)); at(2, Frame())
        case "wink": at(0, Frame(right: 3, eyes: .wink, lean: 1)); at(0.8, Frame()); bit(s, .spark, 0.1, 0.7, from: (30, -52), to: (40, -60), size: 15)
        case "tap": for i in 0..<6 { at(Double(i) * 0.15, Frame(legs: [0, 0, 0, i % 2 == 0 ? 2 : 0], gaze: 1)) }; at(0.9, Frame())
        case "skip": _ = leap(s, 0, 4 * cell, 0.34)
        case "enter":   // builds itself out of falling squares
            snow(s); let f = Frame(eyes: .shut), top = above
            pieces(s, f, 1.75) { row, col, t in
                let start = Double(5 - row) * 0.2 + Double((col * 7 + row * 3) % 6) * 0.06, q = (t - start) / 0.4
                return q < 0 ? (0, top, 0) : (0, q >= 1 ? 0 : top * CGFloat(1 - q * q), 1)
            }
            s.set("show", 0); s.set("shade", 0.35); s.m("shade", 0.4, 1.6, 1); s.jump("show", 1.7, 1); at(0, f); at(1.75, Frame(sink: 1, eyes: .shut)); at(2, Frame(eyes: .wide)); at(2.2, Frame(eyes: .wide, look: -2)); at(2.45, Frame(eyes: .wide, look: 2))
            var t = leap(s, 2.75, min(sky, 9 * cell), 0.55); puffs(s, t - 0.25, x: 0); t = dance(s, t, 7); at(t, Frame(left: 5, right: 5, eyes: .happy)); at(t + 0.6, Frame())
        case "pop": s.set("y", below); s.m("y", 0, 0.45, -4 * cell, .snap); s.m("y", 0.45, 0.65, 0, .fall); at(0, Frame(left: 4, right: 4, eyes: .wide)); at(0.65, Frame(sink: 2, eyes: .happy)); at(0.85, Frame(eyes: .happy)); at(1.1, Frame())
        case "exit":
            for i in 0..<5 { at(Double(i) * 0.14, Frame(right: i % 2 == 0 ? 5 : 2, eyes: .happy)) }; at(0.7, Frame(eyes: .shut)); s.jump("show", 0.95, 0); s.m("shade", 0.95, 1.7, 0.35)
            pieces(s, Frame(eyes: .shut), 2.1) { row, col, t in
                let start = 0.95 + Double(row) * 0.08 + Double((col * 5 + row) % 4) * 0.05, q = CGFloat(max(0, (t - start) / 0.75)), out = CGFloat(col) - 2.5
                return t < 0.93 ? (0, 0, 0) : (out * 22 * q, -46 * q + 70 * q * q, max(0, 1 - q * q))
            }
            s.stays = true
        case "hide":   // hide and seek
            at(0, Frame(look: -2)); at(0.4, Frame(look: 2)); var t = walk(s, 0.8, edge(-1) - 40, speed: 90); t = self.side(s, t + 0.4, -1, .wink, 0.6)
            s.jump("x", t, min(far, 24)); s.jump("spin", t, .pi); s.jump("y", t, fromTop(-46)); at(t, Frame(left: 3, right: 3)); s.m("y", t + 0.25, t + 0.65, fromTop(6), .rise)   // head first from above
            at(t + 0.9, Frame(left: 3, right: 3, look: -2)); at(t + 1.3, Frame(left: 3, right: 3, look: 2)); at(t + 1.7, Frame(left: 5, right: 5, eyes: .happy)); s.m("y", t + 2.1, t + 2.3, fromTop(-46), .fall); t += 2.35
            s.jump("spin", t, 0); s.jump("x", t, -min(near, 30)); s.jump("y", t, below); at(t, Frame()); s.m("y", t + 0.2, t + 0.5, fromBottom(37), .rise); at(t + 0.7, Frame(look: 2)); at(t + 1.1, Frame(look: -2)); at(t + 1.5, Frame(eyes: .wide)); s.m("y", t + 1.7, t + 1.9, below, .fall); t += 1.95
            s.jump("x", t, off(1)); s.jump("y", t + 0.08, 0); t = self.side(s, t + 0.2, 1, .happy, 0.3); at(t, Frame(eyes: .happy)); t = walk(s, t + 0.15, 0, speed: 130, eyes: .happy); bit(s, .puff, t, 0.6, from: (-32, -3), to: (-46, -9), size: 13); at(t, Frame(sink: 2, eyes: .happy, lean: -1)); t = leap(s, t + 0.25, 6 * cell, 0.45); hearts(s, t - 0.4, 4)
        case "platform":   // a level of its own: blocks to jump on, up to the top and down again
            let left = max(near, min(108, -edge(-1) - 46)), right = max(far, min(54, edge(1) - 46)), high = min(sky, 9 * cell); var t = walk(s, 0, -left)
            let steps: [(CGFloat, CGFloat)] = [(-left * 0.55, high * 0.45), (-left * 0.1, high * 0.9), (right * 0.5, high * 0.45)], start = t
            for (i, q) in steps.enumerated() { for n in 0..<4 { bit(s, .block, start - 0.7 + Double(i) * 0.12, 4.6 - Double(i) * 0.12, from: (q.0 - 20 + CGFloat(n) * 13.3, 7 - q.1), to: (q.0 - 20 + CGFloat(n) * 13.3, 7 - q.1), size: 13.3, fade: true) } }
            for q in steps {
                at(t, Frame(sink: 3, eyes: .open, look: 2)); at(t + 0.15, Frame(left: 5, right: 5, eyes: .open, look: 2)); s.m("x", t + 0.15, t + 0.6, q.0, .line); s.m("y", t + 0.15, t + 0.4, -q.1 - 3 * cell, .rise); s.m("y", t + 0.4, t + 0.6, -q.1, .fall); at(t + 0.6, Frame(sink: 2, eyes: .happy)); at(t + 0.75, Frame(eyes: .happy)); t += 0.85
            }
            at(t, Frame(sink: 3)); at(t + 0.15, Frame(left: 5, right: 5, eyes: .happy)); s.m("x", t + 0.15, t + 0.65, right, .line); s.m("y", t + 0.15, t + 0.35, -steps[2].1 - 5 * cell, .rise); s.m("y", t + 0.35, t + 0.65, 0, .fall); at(t + 0.65, Frame(sink: 3, left: -1, right: -1, eyes: .happy)); t += 0.85
            t = walk(s, t, off(1), speed: 120, eyes: .happy); s.jump("x", t + 0.2, off(-1)); t = walk(s, t + 0.35, 0, speed: 130, eyes: .happy); at(t, Frame(sink: 2, eyes: .happy, lean: 1)); at(t + 0.2, Frame(left: 5, right: 5, eyes: .happy)); at(t + 0.8, Frame())
        case "victory": var t = leap(s, 0, 5 * cell, 0.4); t = leap(s, t, min(sky, 8 * cell), 0.5); t = dance(s, t, 8); at(t, Frame(left: 5, right: 5, eyes: .heart)); hearts(s, t, 4); at(t + 1, Frame(eyes: .happy)); at(t + 1.3, Frame())
        case "music": var t = dance(s, 0, 10, notes: true); t = spin(t); t = dance(s, t, 6, notes: true); at(t, Frame())
        case "coin":   // jumps under spinning coins
            var t = 0.5; at(0, Frame(gaze: -1)); let high = min(sky, 7 * cell) * 0.7
            for x in [far * 0.7, -near * 0.7, 0] {
                let y = -60 - high - 6; bit(s, .coin, t - 0.45, 0.87, from: (x, y), to: (x, y), size: 17, fade: false); for q in [-1, 1] as [CGFloat] { bit(s, .spark, t + 0.42, 0.5, from: (x + q * 6, y), to: (x + q * 20, y + 6), size: 11) }
                t = leap(s, t, high, 0.5, x: x)
            }
            at(t, Frame(left: 5, right: 5, eyes: .happy)); at(t + 0.7, Frame())
        case "shades":   // they come down from the sky, and it knows
            at(0, Frame()); at(0.3, Frame(gaze: -1)); s.set("gy", above + 30); s.set("go", 1); s.m("gy", 0.3, 1.9, 0, .line); at(1.9, Frame()); s.jump("go", 5.05, 0)
            at(2.4, Frame(right: 5)); bit(s, .spark, 2.4, 0.8, from: (20, -50), to: (28, -58), size: 17); for i in 0..<3 { bit(s, .spark, 2.8 + Double(i) * 0.35, 0.7, from: (CGFloat(i - 1) * 36, -62), to: (CGFloat(i - 1) * 46, -76), size: 13) }
            for i in 0..<6 { at(2.9 + Double(i) * 0.3, Frame(left: i % 2 * 5, right: 5 - i % 2 * 5, legs: i % 2 == 0 ? [1, 0, 1, 0] : [0, 1, 0, 1])); s.m("x", 2.9 + Double(i) * 0.3, 3 + Double(i) * 0.3, i == 5 ? 0 : CGFloat(i % 2 * 2 - 1) * 3 * cell) }
            s.m("gy", 4.75, 5.04, above + 30, .fall); at(4.7, Frame(eyes: .wide, gaze: -1)); at(5.4, Frame(eyes: .happy)); at(5.8, Frame())
        case "nap":
            at(0, Frame(eyes: .shut)); at(0.3, Frame()); at(0.6, Frame(sink: 1, eyes: .shut)); var t = 1.0
            for _ in 0..<2 { for (i, b) in [0, 1, 2, 3, 2, 1].enumerated() { at(t, Frame(sink: i > 1 && i < 5 ? 2 : 3, left: -1, right: -1, eyes: .shut, bubble: b)); t += 0.28 } }
            at(t, Frame(sink: 3, eyes: .wide)); t = leap(s, t + 0.15, 6 * cell, 0.42, eyes: .wide); at(t, Frame(eyes: .wide, look: -2)); at(t + 0.4, Frame(eyes: .wide, look: 2)); at(t + 0.8, Frame(eyes: .shut)); at(t + 0.95, Frame())
        case "moonwalk":
            let n = 8; for i in 0..<n { at(Double(i) * 0.2, Frame(left: 1, right: 1, legs: i % 2 == 0 ? [0, 1, 0, 1] : [1, 0, 1, 0], eyes: .shut, look: 2, lean: i % 2)) }; s.m("x", 0, 1.6, -near, .line)
            var t = spin(1.6); at(t, Frame(left: 5, right: -1, eyes: .happy)); bit(s, .spark, t, 0.7, from: (-near - 34, -66), to: (-near - 38, -74), size: 15); t = walk(s, t + 0.5, 0, speed: 90, eyes: .happy); at(t, Frame(left: 5, right: 5, eyes: .happy)); at(t + 0.5, Frame())
        case "juggle":
            let tints: [UInt] = [0x7FD6F0, 0xFFD25A, 0x8BE39B], n = 12
            for i in 0..<n { let t = 0.3 + Double(i) * 0.24, q: CGFloat = i % 2 == 0 ? 1 : -1; bit(s, .dot, t, 0.72, from: (-42 * q, -44), to: (42 * q, -44), size: 11, arc: 34, fade: false, tint: tints[i % 3]); at(t, Frame(left: i % 2 == 0 ? 3 : 0, right: i % 2 == 0 ? 0 : 3, eyes: i > 7 ? .happy : .open, look: i % 2 == 0 ? -1 : 1, gaze: -1)) }
            let t = 0.3 + Double(n) * 0.24 + 0.4; at(t, Frame(left: 5, right: 5, eyes: .happy)); for i in 0..<3 { bit(s, .spark, t, 0.8, from: (CGFloat(i - 1) * 24, -66), to: (CGFloat(i - 1) * 44, -84), size: 15) }; at(t + 1, Frame())
        case "grow":   // a power-up, in calm steps
            let big: CGFloat = min(1.35, 1 + sky / 60); at(0, Frame(sink: 1, eyes: .shut)); for (i, v) in [1 + (big - 1) / 3, 1 + (big - 1) * 0.6, big].enumerated() { let t = 0.35 + Double(i) * 0.28; s.jump("sx", t, v); s.jump("sy", t, v) }
            at(0.35, Frame(eyes: .wide)); at(1.1, Frame(left: 5, right: 5, eyes: .happy)); for i in 0..<4 { at(1.7 + Double(i) * 0.3, Frame(sink: i % 2 * 2, left: i % 2 == 0 ? 2 : 5, right: i % 2 == 0 ? 2 : 5, eyes: .happy)) }
            for i in 0..<6 { let a = CGFloat(i) * 1.05 + 0.5; bit(s, .spark, 1.05, 0.9, from: (cos(a) * 40, -34 + sin(a) * 30), to: (cos(a) * 66, -34 + sin(a) * 46), size: 14) }
            for (i, v) in [1 + (big - 1) / 2, 1].enumerated() { s.jump("sx", 2.9 + Double(i) * 0.25, v); s.jump("sy", 2.9 + Double(i) * 0.25, v) }; at(2.9, Frame(sink: 1, eyes: .shut)); at(3.4, Frame())
        case "invaders":   // marches across the way they used to
            var t = 0.0, x: CGFloat = 0; let steps: [CGFloat] = [1, 1, 1, 0, -1, -1, -1, -1, -1, -1, 0, 1, 1, 1]
            for (i, d) in steps.enumerated() { x += d * min(far, near) / 3; at(t, Frame(left: i % 2 * 5, right: i % 2 * 5, legs: i % 2 == 0 ? [0, 1, 1, 0] : [1, 0, 0, 1])); s.jump("x", t, i == steps.count - 1 ? 0 : x); if d == 0 { s.jump("y", t, i < 6 ? -2 * cell : 0) }; t += 0.28 }
            _ = leap(s, t, 6 * cell, 0.45)
        case "love": at(0, Frame(eyes: .wide)); for i in 0..<5 { at(0.3 + Double(i) * 0.4, Frame(sink: 2, left: 2, right: 2, eyes: .heart)); at(0.5 + Double(i) * 0.4, Frame(left: 4, right: 4, eyes: .heart)) }; hearts(s, 0.4, 6); hearts(s, 1.3, 4); at(2.5, Frame(eyes: .happy)); at(3, Frame())
        case "hello": for i in 0..<8 { at(Double(i) * 0.2, Frame(right: i % 2 == 0 ? 6 : 2, eyes: i < 2 ? .open : .happy, lean: -1)) }; _ = leap(s, 1.6, 5 * cell, 0.4); hearts(s, 0.4, 2)
        case "goodbye": for i in 0..<7 { at(Double(i) * 0.2, Frame(left: i % 2 == 0 ? 6 : 2, eyes: .happy, lean: 1)) }; at(1.4, Frame()); at(1.7, Frame(eyes: .shut)); at(1.9, Frame()); at(2.2, Frame(sink: 1, eyes: .shut)); s.length = 2.7
        case "message": let t = leap(s, 0, 5 * cell, 0.36, eyes: .wide); at(t, Frame(right: 5, eyes: .wide, look: 2, gaze: -1)); at(t + 1.1, Frame())
        default: var t = leap(s, 0, 4 * cell, 0.3); t = leap(s, t - 0.02, 3 * cell, 0.26); hearts(s, 0.2, 2); at(t, Frame())
        }
    }
}

/// C. The plush toy living in a small cream machine. The case is a picture with a hole, so it hides whatever slips below the window.
final class ToyWindow: BlockFigure {
    private var card: CALayer!, fog = CAGradientLayer()
    override var floor: CGFloat { 96 }
    override var middle: CGFloat { 47 }
    override var tall: CGFloat { 93 }
    override var bare: Bool { true }   // there is no room for a hat inside, so the machine wears it
    override var shows: [String] { ["outing", "peek", "press", "jack", "card", "channels", "shake", "waddle", "twirl", "disco", "nap", "love"] }
    override var beats: [String] { ["blink", "look", "wink", "shimmy", "knock"] }

    /// A rounded box, a little narrower at the top.
    private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ lean: CGFloat, _ r: CGFloat) -> CGPath {
        let q = [CGPoint(x: x + lean, y: y), CGPoint(x: x + w - lean, y: y), CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h)], path = CGMutablePath()
        path.move(to: CGPoint(x: x + w / 2, y: y)); for i in 1...4 { path.addArc(tangent1End: q[i % 4], tangent2End: q[(i + 1) % 4], radius: r) }; path.closeSubpath(); return path
    }
    override func build() {
        let hole = box(12.5, 14, 75, 53, 2.6, 9), frame = box(8.5, 10, 83, 61, 2.8, 12.5), shell = box(2.5, 3, 95, 93, 4.5, 16)
        let back = picture(100, 100) { c in
            c.addPath(frame); c.clip(); c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0x7F6B53), rgb(0xB79D7A), rgb(0xE3CDA6)] as CFArray, locations: [0, 0.72, 1])!, start: CGPoint(x: 0, y: 10), end: CGPoint(x: 0, y: 68), options: [.drawsAfterEndLocation])
        }
        let door = picture(100, 100) { c in
            let ring = CGMutablePath(); ring.addPath(frame); ring.addPath(hole); c.saveGState(); c.addPath(ring); c.clip(using: .evenOdd); c.addPath(frame); c.setFillColor(rgb(0x34507A)); c.fillPath()
            self.rim(c, frame, rgb(0x8FB2DC, 0.7), 0.4, 0.6, 1.2); self.rim(c, frame, rgb(0x0E1B30, 0.7), -0.5, -0.8, 1.6); c.restoreGState()
            c.saveGState(); c.addPath(hole); c.clip()   // glass: a dark lip and two soft streaks
            self.rim(c, hole, rgb(0x2A1C10, 0.6), 0, 1.6, 5)
            for (x, w, a) in [(64, 9, 0.17), (76, 3, 0.13)] as [(CGFloat, CGFloat, CGFloat)] {
                c.setFillColor(rgb(0xFFFFFF, a)); c.move(to: CGPoint(x: x + 14, y: 12)); c.addLine(to: CGPoint(x: x + 14 + w, y: 12)); c.addLine(to: CGPoint(x: x - 4 + w, y: 42)); c.addLine(to: CGPoint(x: x - 4, y: 42)); c.fillPath()
            }
            c.restoreGState()
            c.setFillColor(rgb(0xC9D8EA)); c.addPath(CGPath(roundedRect: CGRect(x: 9.6, y: 36, width: 2, height: 9), cornerWidth: 1, cornerHeight: 1, transform: nil)); c.fillPath()
        }
        let front = picture(100, 100) { c in
            let ring = CGMutablePath(); ring.addPath(shell); ring.addPath(frame); c.saveGState(); c.addPath(ring); c.clip(using: .evenOdd)
            c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0xF7EBCF), rgb(0xE2CDA4)] as CFArray, locations: [0, 1])!, start: CGPoint(x: 20, y: 0), end: CGPoint(x: 45, y: 100), options: [.drawsAfterEndLocation])
            self.rim(c, shell, rgb(0x6B4E2A, 0.55), -1.5, -2.5, 8); self.rim(c, shell, rgb(0xFFFFFF, 0.8), 0.8, 1, 3)
            self.rim(c, frame, rgb(0x8A6A3C, 0.8), 0, 0, 1.5); c.restoreGState()
            let slot = CGPath(roundedRect: CGRect(x: 18, y: 78, width: 40, height: 9), cornerWidth: 3, cornerHeight: 3, transform: nil), tray = CGPath(roundedRect: CGRect(x: 20, y: 81, width: 36, height: 7.5), cornerWidth: 2.4, cornerHeight: 2.4, transform: nil)
            c.setFillColor(rgb(0x5C4730)); c.addPath(slot); c.fillPath(); c.setFillColor(rgb(0xEFDDB8)); c.addPath(tray); c.fillPath(); self.rim(c, tray, rgb(0x6B4E2A, 0.5), -0.3, -0.8, 2)
            let knob = CGPath(ellipseIn: CGRect(x: 69, y: 75.5, width: 15, height: 15), transform: nil), seat = CGPath(ellipseIn: CGRect(x: 67.6, y: 74.4, width: 17.8, height: 17.8), transform: nil)
            c.setFillColor(rgb(0x6B5638, 0.55)); c.addPath(seat); c.fillPath(); c.setFillColor(rgb(0x8C8F3E)); c.addPath(knob); c.fillPath()
            self.rim(c, knob, rgb(0x33360F, 0.7), -0.6, -1.2, 3); self.rim(c, knob, rgb(0xF2F4B0, 0.7), 0.5, 0.7, 1.6)
        }
        func tint(_ colors: [CGColor], stars: Bool = false) -> CALayer {
            picture(100, 100) { c in
                c.addPath(frame); c.clip(); c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!, start: CGPoint(x: 0, y: 12), end: CGPoint(x: 0, y: 68), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                guard stars else { return }
                c.setFillColor(rgb(0xFFFFFF, 0.9)); for i in 0..<26 { let r = 0.3 + CGFloat(i % 3) * 0.3; c.fillEllipse(in: CGRect(x: 10 + CGFloat((i * 37) % 80), y: 12 + CGFloat((i * 23) % 40), width: r * 2, height: r * 2)) }
                c.setFillColor(rgb(0xFFF3C4)); c.fillEllipse(in: CGRect(x: 18, y: 16, width: 13, height: 13)); c.setFillColor(rgb(0x141B45)); c.fillEllipse(in: CGRect(x: 22, y: 14, width: 12, height: 12))
            }
        }
        let night = tint([rgb(0x0B1136), rgb(0x2B2A6B), rgb(0x6B4A8E)], stars: true), pink = tint([rgb(0xF55C9A), rgb(0x8E3FC4)]), teal = tint([rgb(0x2FC4C9), rgb(0x2B5FC4)]), dark = picture(100, 100) { c in c.addPath(frame); c.setFillColor(rgb(0x05070C, 0.86)); c.fillPath() }
        let sea = picture(100, 100) { c in
            c.addPath(frame); c.clip(); c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0x57BDF0), rgb(0xC9EEF8)] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: 12), end: CGPoint(x: 0, y: 46), options: [])
            c.setFillColor(rgb(0xFFE27A)); c.fillEllipse(in: CGRect(x: 66, y: 15, width: 13, height: 13)); c.setFillColor(rgb(0x2A94C4)); c.fill(CGRect(x: 0, y: 43, width: 100, height: 30)); c.setFillColor(rgb(0xF3DDA6)); c.fill(CGRect(x: 0, y: 57, width: 100, height: 20))
            c.setStrokeColor(rgb(0xFFFFFF, 0.7)); c.setLineWidth(0.9); for (x, y) in [(20, 47), (52, 50), (74, 46)] as [(CGFloat, CGFloat)] { c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + 11, y: y)) }; c.strokePath()
        }
        dress(Creature(self, scale: 0.84, skin: .felt, happy: false, armInFront: true), 0.84); c.pose.position = p(0, -29.5); let under = shadow(0, -0.5, 58, 7); c.pose.insertSublayer(under, at: 0)
        card = picture(26, 20, 1) { c in
            let r = CGPath(roundedRect: CGRect(x: 1, y: 1, width: 24, height: 18), cornerWidth: 1.6, cornerHeight: 1.6, transform: nil)
            c.setShadow(offset: CGSize(width: 0, height: -1), blur: 5, color: rgb(0x3A0F06, 0.5)); c.setFillColor(rgb(0xF8EED8)); c.addPath(r); c.fillPath()
        }
        card.position = p(18, 22); card.opacity = 0; c.torso.insertSublayer(card, below: c.arms[1])
        fog.type = .radial; fog.startPoint = CGPoint(x: 0.5, y: 0.5); fog.endPoint = CGPoint(x: 1, y: 1); fog.colors = [rgb(0xFFFFFF, 0.6), rgb(0xFFFFFF, 0.35), rgb(0xFFFFFF, 0)]
        fog.bounds = CGRect(x: 0, y: 0, width: 26 * u, height: 15 * u); fog.position = p(0, -46); fog.opacity = 0
        for l in [back, night, sea, pink, teal, dark, front] { l.position = p(0, -46) }
        for l in [night, sea, pink, teal, dark] { l.opacity = 0 }
        let hinge = CALayer(); hinge.position = p(41.5, -46); door.position = p(-41.5, 0); hinge.addSublayer(door)   // the door opens on the right
        [back, night, sea, pink, teal, c.pose, fog, dark, front, hinge].forEach(pose.addSublayer); hinge.zPosition = 1
        if let hat = hat(outfit.hat, 1) { hat.position.y -= 46.5 * u; hat.zPosition = 2; pose.addSublayer(hat); part("hat", [hat], "transform.translation.y") }
        for (name, l) in [("night", night), ("sea", sea), ("pink", pink), ("teal", teal), ("dark", dark)] { part(name, [l], "opacity") }
        part("fog", [fog], "opacity"); part("door", [hinge], "transform.scale.x", 1); part("doory", [door], "transform.scale.y", 1); part("cardy", [card], "transform.translation.y"); part("cardz", [card], "transform.rotation.z"); part("cardo", [card], "opacity")
    }
    /// There is less room for waving inside the case.
    override func arm(_ s: Score, _ side: String, _ from: Double, _ to: Double, _ up: CGFloat, _ ease: Score.Ease = .smooth) { super.arm(s, side, from, to, s.now("cz") > 0 ? up : min(up, 0.8), ease) }
    override var sky: CGFloat { max(5, super.sky) }
    private func door(_ s: Score, _ t: Double, open: Bool) { s.m("door", t, t + 0.5, open ? -0.34 : 1, open ? .over : .smooth); s.m("doory", t, t + 0.25, 1.07); s.m("doory", t + 0.25, t + 0.5, open ? 1.04 : 1) }
    private func press(_ s: Score, _ t: Double, _ stay: Double) -> Double {   // nose to the glass
        s.m("csx", t, t + 0.25, 0.94); s.m("csx", t + 0.25, t + 0.5, 1.27, .snap); s.m("csy", t, t + 0.25, 0.94); s.m("csy", t + 0.25, t + 0.5, 1.12, .snap); s.m("cy", t + 0.25, t + 0.5, 3); s.eye(t + 0.35, .happy)
        s.m("aL", t + 0.3, t + 0.5, 0.6); s.m("aR", t + 0.3, t + 0.5, -0.2); s.m("aRx", t + 0.3, t + 0.5, 10); s.m("aRy", t + 0.3, t + 0.5, 16); s.m("fog", t + 0.7, t + 1.2, 0.75); s.wag("tilt", t + 0.7, t + 0.7 + stay, 0.05, 0.3)
        let e = t + 0.7 + stay; s.m("fog", e, e + 1, 0); s.m("csx", e, e + 0.35, 1, .over); s.m("csy", e, e + 0.35, 1, .over); s.m("cy", e, e + 0.35, 0); for a in ["aL", "aR", "aRx", "aRy"] { s.m(a, e, e + 0.3, 0) }; s.eye(e, .open); return e + 0.35
    }
    private func jump(_ s: Score, _ t: Double, _ high: CGFloat = 8) -> Double {   // the creature alone, inside
        s.m("csy", t, t + 0.12, 0.84); s.m("csy", t + 0.12, t + 0.25, 1.1); s.m("cy", t + 0.12, t + 0.28, -high, .rise); s.m("cy", t + 0.28, t + 0.44, 0, .fall); airborne(s, t + 0.2, t + 0.44); s.m("csy", t + 0.44, t + 0.52, 0.84); s.m("csy", t + 0.52, t + 0.72, 1, .over); return t + 0.82
    }
    override func perform(_ move: String, _ s: Score) {
        if beat(move, s) { return }
        switch move {
        case "enter":   // the machine rises, its light warms up, and someone is in
            snow(s); s.set("y", below); s.set("dark", 1); s.set("cy", 29); s.set("csy", 0.5); s.m("y", 0, 0.65, -5, .snap); s.m("y", 0.65, 0.85, 0, .fall); land(s, 0.85, 0.45); puffs(s, 0.85, x: 0, spread: 48)
            s.m("dark", 1.2, 1.4, 0.45); s.m("dark", 1.4, 1.65, 0.75); s.m("dark", 1.65, 2.2, 0); s.eye(0, .open)
            s.m("csy", 1.9, 2.2, 0.78); s.m("cy", 1.9, 2.2, 23, .over); s.m("fx", 2.25, 2.4, -6); s.m("fx", 2.6, 2.8, 6); s.m("fx", 2.95, 3.05, 0)   // eyes first
            s.m("cy", 3.05, 3.3, -9, .rise); s.m("csy", 3.05, 3.2, 1.12); arms(s, 3.05, 3.2, 1.1, .over); s.eye(3.05, .happy); s.m("cy", 3.3, 3.45, 0, .fall); s.m("csy", 3.45, 3.53, 0.82); s.m("csy", 3.53, 3.75, 1, .over); arms(s, 3.45, 3.75, 0)
            hearts(s, 3.2, 4, y: -96); let t = press(s, 3.8, 0.9); wave(s, "L", t, 2)
        case "pop": s.set("cy", 29); s.set("csy", 0.5); s.eye(0, .wide); s.m("csy", 0.1, 0.3, 1.12); s.m("cy", 0.1, 0.35, -9, .rise); s.m("cy", 0.35, 0.5, 0, .fall); s.m("csy", 0.5, 0.58, 0.82); s.m("csy", 0.58, 0.8, 1, .over); s.eye(0.5, .happy); s.eye(1.1, .rest)
        case "exit":
            s.eye(0, .happy); let t = wave(s, "L", 0, 1); s.m("cy", t, t + 0.12, -4); s.m("cy", t + 0.12, t + 0.4, 29); s.m("csy", t + 0.12, t + 0.4, 0.5); s.m("dark", t + 0.35, t + 0.7, 1); s.m("sy", t + 0.6, t + 0.8, 0.9); s.m("sy", t + 0.8, t + 0.95, 1.05); s.m("y", t + 0.75, t + 0.9, -5, .rise); s.m("y", t + 0.9, t + 1.35, below, .fall); s.stays = true
        case "outing":   // opens up, climbs out, leaves on the left, comes back from the right, and shuts the door
            let ground: CGFloat = 29.5, big: CGFloat = 1.2, rightIn: CGFloat = min(24, max(8, edge(1) - 44)); s.eye(0, .open); s.m("fx", 0.1, 0.3, -7); s.m("fx", 0.6, 0.8, 7); s.m("fx", 1, 1.15, 0); s.eye(1, .happy)
            s.m("aL", 1, 1.15, 0.5); door(s, 1.2, open: true); s.m("aL", 1.4, 1.6, 0); var t = vault(s, 1.75, x: -16, y: ground, peak: -4, air: 0.6, size: big, front: true); s.eye(t - 0.4, .open); puffs(s, t - 0.4, x: -16, spread: 28)
            t = wave(s, "L", t, 1); t = walk(s, t, off(-1) + 14, by: "cx", "cy", base: ground, speed: 76)
            s.jump("cx", t + 0.45, off(1) - 14); s.eye(t + 0.4, .happy); t = walk(s, t + 0.5, rightIn, by: "cx", "cy", base: ground, speed: 72); s.eye(t, .open); t = wave(s, "L", t + 0.1, 2)
            s.eye(t, .happy); t = vault(s, t, x: 0, y: 0, peak: -6, air: 0.6, front: false); door(s, t, open: false); s.wag("tilt", t + 0.45, t + 1.05, 0.12, 0.12, fades: true); hearts(s, t + 0.4, 3, y: -94); s.eye(t + 1.3, .rest); s.length = t + 1.4
        case "press": s.eye(0, .open); _ = press(s, 0, 1.8)
        case "peek":   // sinks into the box, then looks over the edge
            func duck(_ a: Double, _ b: Double) { s.m("cy", a, b, 27); s.m("csy", a, b, 0.44) }
            func rise(_ a: Double, _ b: Double) { s.m("cy", a, b, 21, .over); s.m("csy", a, b, 1) }
            s.eye(0, .open); s.m("cy", 0, 0.2, -4); arms(s, 0, 0.2, 0.8); arms(s, 0.25, 0.5, 0); duck(0.25, 0.75); s.m("aLx", 0.6, 0.75, -7); s.m("aRx", 0.6, 0.75, 10); s.m("cx", 0.8, 1.1, -10); rise(1.3, 1.6); s.m("fx", 1.7, 1.9, -5); s.m("fx", 2.15, 2.4, 5); s.eye(2.6, .shut); s.eye(2.75, .open)
            duck(2.9, 3.1); s.m("cx", 3.1, 3.4, 10); rise(3.6, 3.85); s.eye(3.5, .wide); s.m("fx", 3.6, 3.7, 0); s.eye(4.3, .wink); duck(4.8, 5); s.m("cx", 5, 5.15, 0); s.eye(5, .happy); s.m("csy", 5.25, 5.4, 1.1); s.m("cy", 5.25, 5.5, -9, .rise); arms(s, 5.25, 5.4, 1.1); s.m("cy", 5.5, 5.65, 0, .fall); s.m("csy", 5.65, 5.73, 0.82); s.m("csy", 5.73, 6, 1, .over); arms(s, 5.7, 5.95, 0)
        case "jack":   // out of the top
            s.eye(0, .open); s.m("cy", 0.1, 0.4, 16); s.m("csy", 0.1, 0.4, 0.7); s.m("sy", 0.1, 0.6, 0.76); s.m("sx", 0.1, 0.6, 1.06); s.wag("lean", 0.6, 1.1, 0.03, 0.1); s.eye(0.9, .wide)
            s.m("sy", 0.9, 1.05, 0.56); s.m("sx", 0.9, 1.05, 1.12); s.m("csy", 1.1, 1.25, 1.75, .snap); s.m("cy", 1.1, 1.35, -56, .over); s.m("sy", 1.1, 1.3, 0.64, .over); arms(s, 1.15, 1.35, 1, .over); s.m("csy", 1.25, 1.55, 1.45); if parts["hat"] != nil { s.m("hat", 1.05, 1.24, -86, .snap); s.m("hat", 1.25, 1.55, -64); s.m("hat", 2.9, 3.15, 0, .fall) }   // its head goes right into the hat
            s.eye(1.45, .happy); s.wag("clean", 1.35, 2.75, 0.13, 0.2, fades: true); hearts(s, 1.4, 4, y: -78); s.m("fx", 2.2, 2.4, 6); s.m("fx", 2.7, 2.9, 0)
            s.m("cy", 2.9, 3.15, 0, .fall); s.m("csy", 2.95, 3.1, 1); arms(s, 2.95, 3.15, 0); s.m("csy", 3.12, 3.22, 0.8); s.m("csy", 3.22, 3.45, 1, .over); s.m("sy", 3.1, 3.2, 0.7); s.m("sy", 3.2, 3.55, 1, .over); s.m("sx", 3.15, 3.45, 1); s.eye(3.6, .rest)
        case "card":
            s.set("cardo", 1); s.m("cardy", 0.4, 1.1, -30); s.m("cardy", 1.1, 1.35, -27); s.wag("cardz", 1.3, 3.1, 0.09, 0.3); s.m("cardy", 3.4, 4.1, 0); s.m("aR", 0, 0.45, -1.1); s.m("aR", 0.45, 1.1, -0.35); s.wag2("aR", 1.3, 3.1, -0.35, 0.12, 0.3); s.m("aR", 3.4, 4, -1); s.m("aR", 4, 4.4, 0); s.m("aRx", 0, 0.45, 6); s.m("aRx", 3.4, 4.2, 0)
            s.eye(1.1, .happy); s.wag("tilt", 1.3, 3.1, 0.07, 0.3); s.eye(3.2, .rest); s.jump("cardo", 4.2, 0)
        case "channels":   // changes the view behind it: night, then the seaside
            s.eye(0, .open); s.wag("lean", 0, 0.24, 0.03, 0.08); s.m("night", 0.2, 0.7, 1); s.eye(0.6, .wide); s.m("fy", 0.7, 1, -5); s.m("fx", 0.7, 1, -6); s.m("fx", 1.5, 1.9, 6); s.m("fx", 2.1, 2.3, 0); s.m("fy", 2.1, 2.3, 0); for i in 0..<3 { bit(s, .spark, 0.9 + Double(i) * 0.4, 0.8, from: (CGFloat(i - 1) * 26, -76), to: (CGFloat(i - 1) * 26 - 6, -70), size: 8) }
            s.eye(2.3, .shut); s.m("tsy", 2.3, 2.7, 1.08); s.m("tsy", 2.7, 3, 1); s.wag("lean", 3, 3.24, 0.03, 0.08); s.m("sea", 3.2, 3.7, 1); s.eye(3.6, .happy); var t = jump(s, 3.7); t = jump(s, t); t = groove(s, t, 6, 5, by: "cx", "cy"); s.m("night", 4, 4.1, 0); s.m("sea", t, t + 0.6, 0); s.eye(t + 0.5, .rest)
        case "shake":   // the machine tips and it slides about inside
            s.eye(0, .open); for (i, q) in ([1, -1, 1, 0] as [CGFloat]).enumerated() { let t = 0.2 + Double(i) * 0.75; s.m("lean", t, t + 0.4, 0.13 * q, .over); s.m("cx", t + 0.12, t + 0.5, 8 * q, .fall); s.m("clean", t + 0.12, t + 0.5, 0.13 * q); s.m("clean", t + 0.5, t + 0.62, -0.05 * q); arm(s, "L", t, t + 0.3, q > 0 ? 1.1 : 0.2); if i == 3 { arm(s, "L", t + 0.45, t + 0.6, 0) } }
            s.eye(0.4, .wide); s.eye(2.6, .happy); s.wag("clean", 3.2, 4, 0.12, 0.13, fades: true)
        case "waddle":   // the whole machine goes for a walk
            let far = reach(1), near = reach(-1); var t = 0.0; s.eye(0, .open)
            func go(_ x: CGFloat) { let n = max(2, Int(abs(x - s.now("x")) / 9)), from = s.now("x"); for i in 0..<n { let b = t + 0.24, q: CGFloat = i % 2 == 0 ? 1 : -1; s.m("x", t, b, from + (x - from) * CGFloat(i + 1) / CGFloat(n)); s.m("lean", t, b, i == n - 1 ? 0 : 0.1 * q, .over); s.m("cx", t, b, i == n - 1 ? 0 : -6 * q); s.m("y", t, t + 0.12, -3, .rise); s.m("y", t + 0.12, b, 0, .fall); t = b } }
            go(-min(near, 40)); s.eye(t, .happy); go(min(far, 26)); s.eye(t, .wide); go(0); s.eye(t, .happy); land(s, t, 0.5); s.length = t + 0.8
        case "twirl": arms(s, 0, 0.2, 0.9); var t = twirl(s, 0.1, 3, 0.09); arms(s, t, t + 0.3, 0); s.eye(t, .wide); s.wag("tilt", t, t + 1, 0.13, 0.25, fades: true); t = jump(s, t + 1); s.eye(t - 0.5, .happy)
        case "disco", "music":
            let n = move == "music" ? 18 : 12, end = Double(n) * 0.27; s.eye(0, .happy); var t = 0.0, on = true; while t < end - 0.5 { s.m(on ? "pink" : "teal", t, t + 0.6, 0.9); s.m(on ? "teal" : "pink", t, t + 0.6, 0); t += 1.1; on.toggle() }; s.m("pink", max(t, end), max(t, end) + 0.5, 0); s.m("teal", max(t, end), max(t, end) + 0.5, 0)
            let e = groove(s, 0, n, 6, by: "cx", "cy", notes: -92); s.wag("lean", 0, e, 0.045, 0.27); _ = jump(s, e + 0.1)
        case "nap": s.eye(0.2, .shut); s.eye(0.5, .open); s.eye(0.9, .shut); s.m("dark", 0.7, 1.7, 0.62); s.m("csy", 0.8, 1.5, 0.88); s.m("tilt", 0.9, 1.5, 0.12); let t = snore(s, 1.6, 3); s.eye(t, .wide); s.m("dark", t, t + 0.3, 0); s.m("tilt", t, t + 0.1, 0); _ = jump(s, t + 0.02, 11)
        case "love": s.eye(0.1, .heart); s.m("pink", 0, 0.5, 0.7); for i in 0..<4 { let t = 0.4 + Double(i) * 0.42; s.m("csy", t, t + 0.14, 1.09); s.m("csx", t, t + 0.14, 1.08); s.m("csy", t + 0.14, t + 0.42, 1); s.m("csx", t + 0.14, t + 0.42, 1) }; hearts(s, 0.4, 6, y: -92); hearts(s, 1.4, 4, y: -92); s.m("pink", 2.4, 3, 0); s.eye(2.7, .happy); s.length = 3
        case "knock": for i in 0..<3 { let t = Double(i) * 0.22; s.m("aL", t, t + 0.11, 0.9); s.m("aL", t + 0.11, t + 0.22, 0.4) }; s.wag("lean", 0.05, 0.71, 0.02, 0.11); s.m("aL", 0.7, 0.9, 0); s.m("csy", 0, 0.2, 1.05); s.m("csy", 0.7, 0.9, 1)
        case "hello": s.eye(0, .open); s.m("tilt", 0, 0.25, -0.1); let t = wave(s, "L", 0, 4); s.eye(0.5, .happy); s.m("tilt", t - 0.2, t, 0); _ = jump(s, t); hearts(s, 0.6, 3, y: -94)
        case "goodbye": let t = wave(s, "L", 0, 4); s.eye(0.1, .happy); s.eye(t, .shut); s.m("dark", t, t + 0.8, 0.6)
        case "message": s.eye(0, .wide); _ = jump(s, 0, 11); s.m("fx", 0.9, 1.1, 6); s.m("fy", 0.9, 1.1, -5); s.wag("lean", 0.1, 0.58, 0.03, 0.08); s.m("fx", 2, 2.2, 0); s.m("fy", 2, 2.2, 0)
        default: s.eye(0, .happy); s.wag("lean", 0, 0.8, 0.05, 0.1, fades: true); s.wag("tilt", 0.05, 1, 0.13, 0.1, fades: true); _ = jump(s, 0.3); hearts(s, 0.1, 2, y: -94)
        }
    }
}

/// D. The creature, in smooth toy plastic, too big for its tiny car.
final class LittleDriver: BlockFigure {
    private var wheels: [CALayer] = [], wheel: CALayer!
    override var floor: CGFloat { 91 }
    override var middle: CGFloat { 28 }
    /// The door would hide what it wears round its neck, so then it sits on a cushion.
    private var cushion: CGFloat { outfit.neck == .none ? 0 : 5 }
    private var low: CGFloat { 0.32 - cushion / 50 }   // squeezed this far, only a hat shows over the door
    override var tall: CGFloat { 64 + cushion }
    override var hatSize: CGFloat { 0.87 }
    override var shows: [String] { ["trip", "wheelie", "bunny", "lowrider", "uturn", "eject", "burnout", "duck", "nap", "lap"] }
    override var beats: [String] { ["blink", "look", "wink", "shimmy", "rev"] }
    override func build() {
        let car = CALayer(); car.position = p(0, -10); car.sublayerTransform = CATransform3DMakeTranslation(0, 10 * u, 0)   // turns around the axles; children are measured from the road
        let seat = CALayer(); seat.position = car.position; seat.sublayerTransform = car.sublayerTransform   // moves with the car, but can step out in front of it
        dress(Creature(self, scale: 0.87, skin: .vinyl, happy: false), 0.87); c.pose.position = p(-12, -13 - cushion)
        let shell = picture(96, 60) { c in
            let b = CGMutablePath()   // low tub: tail on the left, bonnet on the right
            b.move(to: CGPoint(x: 10, y: 22)); b.addLine(to: CGPoint(x: 64, y: 22)); b.addCurve(to: CGPoint(x: 90, y: 34), control1: CGPoint(x: 76, y: 22), control2: CGPoint(x: 89, y: 24))
            b.addLine(to: CGPoint(x: 91, y: 44)); b.addQuadCurve(to: CGPoint(x: 85, y: 50), control: CGPoint(x: 91, y: 50)); b.addLine(to: CGPoint(x: 11, y: 50))
            b.addQuadCurve(to: CGPoint(x: 5, y: 43), control: CGPoint(x: 5, y: 50)); b.addLine(to: CGPoint(x: 5, y: 28)); b.addQuadCurve(to: CGPoint(x: 10, y: 22), control: CGPoint(x: 5, y: 22)); b.closeSubpath()
            let glass = CGMutablePath(); glass.move(to: CGPoint(x: 76, y: 25)); glass.addLine(to: CGPoint(x: 80, y: 26)); glass.addLine(to: CGPoint(x: 75, y: 6)); glass.addLine(to: CGPoint(x: 72, y: 6)); glass.closeSubpath()
            c.setLineJoin(.round); c.addPath(glass); c.setFillColor(rgb(0xBFE6F2, 0.75)); c.setStrokeColor(rgb(0xE8F6FA)); c.setLineWidth(1.4); c.drawPath(using: .fillStroke)
            c.saveGState(); c.addPath(b); c.clip()
            c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0x5CC0DC), rgb(0x2B86A8)] as CFArray, locations: [0, 1])!, start: CGPoint(x: 0, y: 22), end: CGPoint(x: 0, y: 50), options: [])
            c.setFillColor(rgb(0xF6EAD0)); c.fill(CGRect(x: 0, y: 37, width: 96, height: 3.4)); c.restoreGState()
            self.rim(c, b, rgb(0x08324A, 0.6), -0.8, -1.6, 6); self.rim(c, b, rgb(0xFFFFFF, 0.8), 0.6, 1, 2)
            c.setStrokeColor(rgb(0x1B6482, 0.8)); c.setLineWidth(0.9); c.addPath(CGPath(roundedRect: CGRect(x: 30, y: 26, width: 27, height: 20), cornerWidth: 4, cornerHeight: 4, transform: nil)); c.strokePath()
            c.setLineCap(.round); c.setLineWidth(1.8); c.setStrokeColor(rgb(0xF6EAD0)); c.move(to: CGPoint(x: 34, y: 31)); c.addLine(to: CGPoint(x: 39, y: 31)); c.strokePath()
            c.setFillColor(rgb(0xFFE9A8)); c.fillEllipse(in: CGRect(x: 83.5, y: 29.5, width: 6, height: 7.5)); c.setFillColor(rgb(0xF55C5C)); c.addPath(CGPath(roundedRect: CGRect(x: 4.6, y: 29, width: 3, height: 6), cornerWidth: 1.4, cornerHeight: 1.4, transform: nil)); c.fillPath()
            for x in [24, 73] as [CGFloat] { c.setFillColor(rgb(0x0D2A38)); c.fillEllipse(in: CGRect(x: x - 11, y: 37, width: 22, height: 22)) }
            c.setBlendMode(.clear); c.fill(CGRect(x: 0, y: 50.4, width: 96, height: 10))
        }
        shell.position = p(0, -25)   // the picture's row 50 is 5 units above the road
        wheels = [24, 73].map { x in
            let w = picture(20, 20) { c in
                let tyre = CGPath(ellipseIn: CGRect(x: 0.5, y: 0.5, width: 19, height: 19), transform: nil)
                c.setFillColor(rgb(0x39414D)); c.addPath(tyre); c.fillPath(); self.rim(c, tyre, rgb(0x9AA7B8, 0.8), 0, 0, 1.6)
                c.setFillColor(rgb(0xF6EAD0)); c.fillEllipse(in: CGRect(x: 5, y: 5, width: 10, height: 10)); c.setFillColor(rgb(0xC9A878))
                for i in 0..<4 { let a = CGFloat(i) * .pi / 2; c.fillEllipse(in: CGRect(x: 10 + cos(a) * 2.9 - 0.9, y: 10 + sin(a) * 2.9 - 0.9, width: 1.8, height: 1.8)) }
            }
            w.position = p(x - 48, -9.5); return w
        }
        wheel = picture(18, 18) { c in   // steering wheel, drawn face on and squeezed by its holder
            c.setStrokeColor(rgb(0x2A313B)); c.setLineWidth(2.6); c.strokeEllipse(in: CGRect(x: 2, y: 2, width: 14, height: 14)); c.setLineWidth(1.8)
            for a in [0, 2.1, 4.2] as [CGFloat] { c.move(to: CGPoint(x: 9, y: 9)); c.addLine(to: CGPoint(x: 9 + cos(a) * 7, y: 9 + sin(a) * 7)) }; c.strokePath()
            c.setFillColor(rgb(0xF6EAD0)); c.fillEllipse(in: CGRect(x: 6.6, y: 6.6, width: 4.8, height: 4.8))
        }
        let holder = CALayer(); holder.position = p(20, -38); holder.transform = CATransform3DConcat(CATransform3DMakeScale(0.6, 1, 1), CATransform3DMakeRotation(0.28, 0, 0, 1)); holder.addSublayer(wheel)
        seat.addSublayer(c.pose); [holder, shell].forEach(car.addSublayer); pose.addSublayer(seat); pose.addSublayer(car); wheels.forEach(pose.addSublayer); shell.zPosition = 1; car.zPosition = 0.1; part("cz", [seat], "zPosition"); wheels.forEach { $0.zPosition = 0.2 }
        part("w", wheels, "transform.rotation.z"); part("wy", wheels, "transform.translation.y"); part("dive", [car, seat], "transform.rotation.z"); part("by", [car, seat], "transform.translation.y"); part("bsy", [car, seat], "transform.scale.y", 1); part("steer", [wheel], "transform.rotation.z")
    }
    override func airborne(_ s: Score, _ from: Double, _ to: Double) {
        if s.now("cz") > 0 || s.tracks["cz"] != nil { super.airborne(s, from, to); return }
        s.m("wy", from, from + 0.12, 5, .over); s.m("wy", to - 0.05, to, 0); arm(s, "L", from, from + 0.14, 1.1, .snap); arm(s, "L", to, to + 0.25, 0); s.m("cy", from, (from + to) / 2, -6); s.m("cy", (from + to) / 2, to + 0.1, 3); s.m("cy", to + 0.1, to + 0.35, 0, .over)
    }
    /// Rolls to `x`; the wheels turn as far as the road goes by.
    private func drive(_ s: Score, _ from: Double, _ to: Double, _ x: CGFloat, _ ease: Score.Ease = .smooth) {
        let gap = x - s.now("x"), quarter = CGFloat.pi / 2; s.m("w", from, to, s.now("w") + (gap / 9.5 / quarter).rounded() * quarter, ease); s.m("x", from, to, x, ease)
    }
    private func appear(_ s: Score, _ t: Double, _ side: CGFloat) { s.jump("x", t, off(side)) }
    private func parked(_ s: Score, _ t: Double) { s.jump("w", t, 0) }   // looks the same after every quarter turn
    private func brake(_ s: Score, _ t: Double) { s.m("dive", t - 0.15, t + 0.05, 0.09, .snap); s.m("by", t - 0.15, t + 0.05, 2); s.m("tilt", t - 0.1, t + 0.08, 0.2, .snap); s.m("dive", t + 0.05, t + 0.3, -0.05); s.m("tilt", t + 0.08, t + 0.35, -0.08); s.m("dive", t + 0.3, t + 0.5, 0); s.m("by", t + 0.05, t + 0.4, 0, .over); s.m("tilt", t + 0.35, t + 0.55, 0); let x = s.now("x"); for i in 0..<2 { bit(s, .puff, t - 0.1 + Double(i) * 0.08, 0.7, from: (x + 34, -3), to: (x + 54 + CGFloat(i) * 6, -8 - CGFloat(i) * 5), size: 14, grow: 1.5) } }
    private func smoke(_ s: Score, _ t: Double, _ x: CGFloat, _ n: Int = 3) { for i in 0..<n { bit(s, .puff, t + Double(i) * 0.12, 0.8, from: (x - 48, -9), to: (x - 66 - CGFloat(i) * 3, -14 - CGFloat(i) * 5), size: 12 + CGFloat(i) * 2, grow: 1.6) } }
    private func rev(_ s: Score, _ t: Double) { s.wag("bsy", t, t + 0.5, 0.035, 0.0625); smoke(s, t, s.now("x")) }
    /// Tips the car up around one axle.
    private func tip(_ s: Score, _ from: Double, _ to: Double, _ a: CGFloat, front: Bool, _ ease: Score.Ease = .smooth) {
        let x: CGFloat = front ? -24 : 25, y: CGFloat = -9.5; s.m("lean", from, to, a, ease); s.m("px", from, to, x - (x * cos(a) - y * sin(a)), ease); s.m("py", from, to, y - (x * sin(a) + y * cos(a)), ease)
    }
    private var beside: CGFloat { min(0, max(-24, edge(-1) + 52)) }   // where it stands next to the car
    private func out(_ s: Score, _ t: Double) -> Double { s.m("by", t + 0.18, t + 0.3, 3); s.m("by", t + 0.3, t + 0.6, 0, .over); return vault(s, t, x: beside, y: 13 + cushion, peak: -18, air: 0.6, size: 1.08, front: true) }
    private func getIn(_ s: Score, _ t: Double) -> Double { let e = vault(s, t, x: 0, y: 0, peak: -20, air: 0.6, front: false); s.m("by", e - 0.4, e - 0.3, 5, .rise); s.m("by", e - 0.3, e, 0, .over); return e }
    override func perform(_ move: String, _ s: Score) {
        if beat(move, s) { if move == "look" { s.wag("steer", 0, 2.4, 0.7, 0.8) }; return }
        switch move {
        case "enter":   // a car with nobody in it, until it stops
            snow(s); s.set("x", off(-1)); s.set("csy", low); s.eye(0, .open); drive(s, 0.1, 1.25, 7, .rise); brake(s, 1.15); smoke(s, 0.55, -30); drive(s, 1.3, 1.6, 0); parked(s, 1.62)
            s.m("csy", 1.75, 1.95, 0.72, .over); s.m("fx", 2, 2.15, -7); s.m("fx", 2.35, 2.55, 7); s.m("fx", 2.7, 2.8, 0); s.m("csy", 2.8, 2.95, 1.25, .snap); s.m("cy", 2.8, 2.98, -14, .rise); s.eye(2.8, .happy); s.m("cy", 2.98, 3.15, 0, .fall); s.m("csy", 3.05, 3.2, 0.82); s.m("csy", 3.2, 3.4, 1, .over); s.m("by", 3.15, 3.25, 4); s.m("by", 3.25, 3.5, 0, .over)
            let t = wave(s, "L", 3.35, 3); hearts(s, 3.6, 4, x: -12, y: -64); s.eye(t, .rest)
        case "pop": s.set("csy", low); s.eye(0, .wide); s.m("csy", 0.1, 0.28, 1.2, .snap); s.m("cy", 0.1, 0.28, -10, .rise); s.m("cy", 0.28, 0.44, 0, .fall); s.m("csy", 0.44, 0.7, 1, .over); s.m("by", 0.42, 0.5, 4); s.m("by", 0.5, 0.8, 0, .over); s.eye(0.5, .happy); s.eye(1, .rest)
        case "exit": s.eye(0, .happy); let t = wave(s, "L", 0, 1); s.m("dive", t - 0.2, t, -0.05); drive(s, t - 0.1, t + 0.15, -5); smoke(s, t, -5, 4); s.m("tilt", t + 0.1, t + 0.4, -0.12); drive(s, t + 0.15, t + 1.1, off(1), .fall); s.stays = true
        case "trip":   // out and about on foot, into the car, away on the right, home from the left, and out to say hello
            s.eye(0, .happy); var t = out(s, 0.1); s.eye(t, .open); t = walk(s, t, max(beside - 26, edge(-1) + 40), by: "cx", "cy", base: 13 + cushion); s.eye(t, .wide); t += 0.35; s.eye(t, .happy); t = walk(s, t, beside, by: "cx", "cy", base: 13 + cushion, speed: 80)
            t = getIn(s, t); t = wave(s, "L", t, 2); rev(s, t); s.eye(t, .open); s.m("dive", t + 0.3, t + 0.5, -0.05); drive(s, t + 0.3, t + 0.55, -5); s.m("tilt", t + 0.5, t + 0.8, -0.12); drive(s, t + 0.55, t + 1.75, off(1), .fall); smoke(s, t + 0.6, 6, 4); t += 1.8
            appear(s, t + 0.5, -1); s.eye(t + 0.5, .happy); s.m("tilt", t + 0.5, t + 0.55, 0); s.m("dive", t + 0.5, t + 0.55, 0); drive(s, t + 0.6, t + 1.9, 6, .rise); brake(s, t + 1.8); drive(s, t + 1.95, t + 2.25, 0); parked(s, t + 2.27)
            t = out(s, t + 2.4); s.eye(t, .open); s.m("tilt", t, t + 0.2, 0.1); t = wave(s, "L", t, 3); s.eye(t - 0.8, .happy); hearts(s, t - 0.9, 4, x: -12 + beside, y: -56); s.m("tilt", t - 0.2, t, 0); t = getIn(s, t + 0.2); s.eye(t, .rest); s.length = t
        case "lap", "burnout":
            s.eye(0, .open); var t = 0.2; if move == "burnout" { s.m("w", 0.2, 1.7, 8 * .pi); s.wag("bsy", 0.2, 1.7, 0.04, 0.0625); for i in 0..<9 { bit(s, .puff, 0.3 + Double(i) * 0.16, 0.9, from: (-28, -3), to: (-54 - CGFloat(i % 3) * 9, -8 - CGFloat(i % 4) * 7), size: 13 + CGFloat(i % 3) * 4, grow: 1.7) }; s.eye(0.6, .wide); s.m("dive", 0.2, 0.6, 0.06); t = 1.7 }
            s.eye(t, .happy); s.m("dive", t, t + 0.2, -0.07); s.m("tilt", t, t + 0.3, -0.16); drive(s, t, t + 0.9, off(1), .fall); smoke(s, t, 0, 4); appear(s, t + 1.4, -1); drive(s, t + 1.5, t + 2.7, 8, .rise); s.m("tilt", t + 1.4, t + 1.5, 0); s.m("dive", t + 1.4, t + 1.5, 0); brake(s, t + 2.6); drive(s, t + 2.75, t + 3.05, 0); parked(s, t + 3.1); wave(s, "L", t + 3.1, 2)
        case "wheelie":
            s.eye(0, .open); rev(s, 0); s.eye(0.5, .happy); let a: CGFloat = -min(0.42, 0.2 + sky / 100); tip(s, 0.5, 0.85, a, front: true, .over); drive(s, 0.5, 1.5, min(reach(1), 24)); arm(s, "L", 0.55, 0.75, 1.2, .over); for i in 0..<2 { let t = 0.9 + Double(i) * 0.4; tip(s, t, t + 0.2, a * 0.8, front: true); tip(s, t + 0.2, t + 0.4, a, front: true) }
            tip(s, 1.75, 1.95, 0, front: true, .fall); land(s, 1.95, 0.6); s.m("by", 1.95, 2.03, 5); s.m("by", 2.03, 2.35, 0, .over); arm(s, "L", 1.95, 2.2, 0); bit(s, .puff, 1.95, 0.6, from: (56, -3), to: (72, -9), size: 15, grow: 1.5); drive(s, 2.4, 3.2, 0); parked(s, 3.25)
        case "bunny": s.eye(0, .open); var t = hop(s, 0, min(sky, 10), 0.34); t = hop(s, t, min(sky, 18), 0.44); s.eye(t, .wide); t = hop(s, t + 0.05, max(20, sky - 8), 0.62); s.eye(t - 0.4, .happy); puffs(s, t - 0.38, x: 0, spread: 44); s.length = t + 0.3
        case "lowrider", "music":
            s.eye(0, .happy); let n = move == "music" ? 18 : 12
            for i in 0..<n { let t = Double(i) * 0.27, front = i % 2 == 0, last = i == n - 1, a: CGFloat = front ? -0.15 : 0.13; tip(s, t, t + 0.12, last ? 0 : a, front: front, .snap); tip(s, t + 0.12, t + 0.26, 0, front: front, .fall); s.m("tilt", t, t + 0.27, last ? 0 : front ? 0.16 : -0.16); s.m("cy", t, t + 0.13, -5, .rise); s.m("cy", t + 0.13, t + 0.27, 0, .fall); arm(s, "L", t, t + 0.27, last ? 0 : front ? 1.2 : 0.2); if front { let q: CGFloat = i % 4 == 0 ? 1 : -1; bit(s, .note, t, 1.4, from: (q * 32 - 8, -62), to: (q * 46 - 8, -88), size: 15, spin: 0.4) } }
        case "uturn":   // off to the left, facing left, and back
            let left = max(reach(-1), min(100, -edge(-1) - 50)); func flip(_ t: Double, _ to: CGFloat) { s.m("turn", t, t + 0.1, -to * 0.3, .fall); s.jump("turn", t + 0.1, to * 0.3); s.m("turn", t + 0.11, t + 0.24, to, .rise) }
            s.eye(0, .open); s.m("y", 0, 0.12, -9, .rise); s.m("y", 0.12, 0.26, 0, .fall); flip(0, -1); bit(s, .puff, 0.25, 0.6, from: (40, -3), to: (56, -9), size: 14, grow: 1.5); drive(s, 0.4, 1.7, -left); s.m("tilt", 0.4, 0.7, -0.1); s.m("tilt", 1.5, 1.8, 0); s.eye(1.7, .happy); wave(s, "R", 1.75, 1); s.m("y", 2.6, 2.72, -9, .rise); s.m("y", 2.72, 2.86, 0, .fall); flip(2.6, 1); drive(s, 3, 4.2, 7); brake(s, 4.1); drive(s, 4.3, 4.6, 0); parked(s, 4.65)
        case "eject":   // jumps out of its seat, does a somersault, and lands back in it
            s.eye(0, .open); s.m("csy", 0, 0.4, 0.62); s.m("by", 0, 0.4, 3); s.wag("dive", 0.1, 0.4, 0.02, 0.05); s.eye(0.4, .wide); let high = min(sky - 2, 48); s.m("csy", 0.4, 0.52, 1.2, .snap); s.m("cy", 0.4, 0.85, -high, .rise); s.m("by", 0.4, 0.55, -2); s.m("by", 0.55, 0.8, 0); arms(s, 0.42, 0.6, 1.2, .snap); s.m("csy", 0.6, 0.8, 1); s.m("clean", 0.6, 1.2, 2 * .pi); s.eye(0.9, .happy); s.m("cy", 0.95, 1.35, 0, .fall); s.jump("clean", 1.36, 0)
            s.m("csy", 1.35, 1.43, 0.7); s.m("csy", 1.43, 1.75, 1, .over); s.m("by", 1.35, 1.43, 6); s.m("by", 1.43, 1.8, 0, .over); arms(s, 1.35, 1.7, 0); puffs(s, 1.4, x: 0, spread: 44); s.wag("tilt", 1.8, 2.6, 0.1, 0.13, fades: true); hearts(s, 1.6, 3, x: -12, y: -62)
        case "duck":   // nobody here
            s.eye(0, .open); s.m("cy", 0, 0.12, -4); s.m("cy", 0.12, 0.35, 0); s.m("csy", 0.12, 0.35, low); s.m("csy", 1, 1.25, 0.72, .over); s.m("fx", 1.3, 1.45, -7); s.m("fx", 1.75, 1.95, 7); s.eye(2.1, .wide); s.m("csy", 2.25, 2.4, low); s.m("fx", 2.4, 2.45, 0); s.eye(2.5, .happy); s.m("csy", 3, 3.15, 1.25, .snap); s.m("cy", 3, 3.2, -15, .rise); arm(s, "L", 3, 3.15, 1.2, .over); s.m("cy", 3.2, 3.38, 0, .fall); s.m("csy", 3.3, 3.42, 0.8); s.m("csy", 3.42, 3.7, 1, .over); s.m("by", 3.38, 3.46, 5); s.m("by", 3.46, 3.8, 0, .over); arm(s, "L", 3.6, 3.85, 0); hearts(s, 3.1, 4, x: -12, y: -62)
        case "nap": s.eye(0.2, .shut); s.eye(0.5, .open); s.eye(0.9, .shut); s.m("tilt", 0.9, 1.5, 0.14); s.m("cy", 0.9, 1.5, 3); let t = snore(s, 1.5, 3); s.eye(t, .wide); s.m("tilt", t, t + 0.1, 0); s.m("cy", t, t + 0.18, -13, .rise); s.m("cy", t + 0.18, t + 0.36, 0, .fall); s.m("by", t + 0.36, t + 0.44, 5); s.m("by", t + 0.44, t + 0.8, 0, .over); s.m("fx", t + 0.6, t + 0.75, -7); s.m("fx", t + 1.1, t + 1.3, 7); s.m("fx", t + 1.6, t + 1.75, 0)
        case "rev": s.eye(0, .happy); rev(s, 0); s.m("csy", 0, 0.25, 1.06); s.m("csy", 0.5, 0.7, 1); s.eye(0.9, .rest)
        case "hello": s.eye(0, .open); s.m("tilt", 0, 0.2, 0.12); let t = wave(s, "L", 0, 4); s.eye(0.5, .happy); s.m("tilt", t - 0.2, t, 0); hop(s, t, 11, 0.36); hearts(s, 0.6, 3, x: -12, y: -62)
        case "goodbye": s.eye(0, .happy); s.m("tilt", 0, 0.2, 0.12); let t = wave(s, "L", 0, 4); s.m("tilt", t - 0.2, t, 0); rev(s, t)
        case "message": s.eye(0, .wide); s.m("csy", 0, 0.12, 0.8); s.m("csy", 0.12, 0.3, 1.15, .over); s.m("cy", 0.12, 0.3, -12, .rise); s.m("cy", 0.3, 0.46, 0, .fall); s.m("csy", 0.46, 0.8, 1); s.m("by", 0.46, 0.54, 4); s.m("by", 0.54, 0.9, 0, .over); s.m("fx", 0.6, 0.8, 7); s.m("fy", 0.6, 0.8, -4); arm(s, "L", 0.6, 0.8, 1.1, .over); s.m("fx", 1.8, 2, 0); s.m("fy", 1.8, 2, 0); arm(s, "L", 1.8, 2.05, 0)
        default: s.eye(0, .happy); s.wag("tilt", 0, 1, 0.13, 0.1, fades: true); s.wag("dive", 0, 0.8, 0.04, 0.1, fades: true); arm(s, "L", 0, 0.2, 1); arm(s, "L", 0.7, 0.95, 0); hearts(s, 0.1, 2, x: -12, y: -62); hop(s, 0.3, 7, 0.26, soft: 0.5)
        }
    }
}

/// The plush one with headphones on, for the now-playing view: it leans in over an edge of the glass to listen.
/// It rests up and showing, so every move ends there; `in` starts below the edge and `out` ends there.
/// Nothing here uses the timer: the bobbing is a repeating animation, so between changes the app does no work for it.
final class Listener: BlockFigure {
    override var bare: Bool { true }   // the headphones are there already
    static let edge: CGFloat = 22   // how high above its feet the glass ends: just under the eyes
    var playing = false
    var angle: CGFloat = 0   // how far its holder has turned it from upright, so that notes can still rise straight up
    private let hide: CGFloat = 62
    private var look: Creature.Eyes { playing ? .happy : .open }   // eyes squeezed with pleasure while it plays, open when it stops
    override func build() {
        dress(Creature(self, scale: 1, skin: .felt, legs: false, happy: true), 1); pose.addSublayer(c.pose); shade.isHidden = true   // no floor here to throw a shadow on
        let phones = picture(84, 48) { c in
            c.translateBy(x: 42, y: 56)   // now measured like the body: from the middle of its lower edge
            let band = CGMutablePath(); band.move(to: CGPoint(x: -33, y: -27))
            band.addArc(tangent1End: CGPoint(x: -33, y: -51.5), tangent2End: CGPoint(x: 0, y: -51.5), radius: 12); band.addArc(tangent1End: CGPoint(x: 33, y: -51.5), tangent2End: CGPoint(x: 33, y: -27), radius: 12); band.addLine(to: CGPoint(x: 33, y: -27))
            c.setLineCap(.round); c.addPath(band); c.setStrokeColor(rgb(0x23252E)); c.setLineWidth(4.2); c.strokePath()
            c.addPath(band); c.setStrokeColor(rgb(0x7A7F92, 0.8)); c.setLineWidth(0.9); c.strokePath()
            c.move(to: CGPoint(x: -11, y: -51.5)); c.addLine(to: CGPoint(x: 11, y: -51.5)); c.setStrokeColor(rgb(0x3B3E4C)); c.setLineWidth(6.4); c.strokePath()   // the pad on top
            for side in [-1, 1] as [CGFloat] {
                let pad = CGRect(x: side * 29.2 - 1.9, y: -40, width: 3.8, height: 22), cup = CGPath(roundedRect: CGRect(x: side * 35 - 5, y: -41.5, width: 10, height: 25), cornerWidth: 4.6, cornerHeight: 4.6, transform: nil)
                c.setFillColor(rgb(0x23252E)); c.addPath(CGPath(roundedRect: pad, cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)); c.fillPath()
                c.setFillColor(rgb(0xF4EFE8)); c.addPath(cup); c.fillPath(); self.rim(c, cup, rgb(0x4A3A34, 0.6), -0.6, -1, 2.6)
                c.setFillColor(rgb(0x7FD6F0)); c.fillEllipse(in: CGRect(x: side * 35 - 1.6, y: -30.6, width: 3.2, height: 3.2))
            }
        }
        phones.position = p(0, -32); c.torso.addSublayer(phones)   // on the torso, so they tilt and breathe with the head
    }
    override func perform(_ move: String, _ s: Score) {
        switch move {
        case "in": c.eyes.path = c.path(look); s.set("y", hide); s.eye(0, .wide); s.m("y", 0, 0.42, -5, .snap); s.m("y", 0.42, 0.62, 0, .fall); s.eye(0.62, .open); s.m("tilt", 0.55, 0.8, 0.12, .over); s.m("tilt", 1.15, 1.4, 0); s.eye(1.2, look)
        case "out": s.eye(0, .wide); s.m("y", 0, 0.1, -3); s.m("y", 0.1, 0.34, hide, .fall); s.stays = true
        default: break   // "still": only the glide back to rest that any move started by surprise gets
        }
    }
    /// Bobs its head from side to side for as long as the music plays, with notes floating up out of the headphones. Paused, it glides back to rest and opens its eyes.
    func listen(_ on: Bool) {
        guard ready else { return }
        playing = on; play("still")   // also clears the last bobbing and its notes
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        c.eyes.path = c.path(look)
        guard on else { return }
        let long = 2.4, far: CGFloat = 0.2; loop("tilt", [0, far, -far, 0], long); loop("x", [0, 3, -3, 0], long); loop("y", [0, 2.4, 0], long / 2)   // lowest at each side, so the tilt never lifts it higher
        world.setAffineTransform(CGAffineTransform(rotationAngle: -angle))   // the notes' own space stays upright however it leans
        let sideways = abs(sin(angle)) > 0.7, s = Score { _ in 0 }
        for q in [-1, 1] as [CGFloat] {   // each time an ear is tipped up, a note leaves it; from the side always the upper ear, as the lower one's would cross the face
            let ear = sideways ? (angle > 0 ? -1 : 1) : q, at = CGPoint(x: ear * 35, y: -36).applying(CGAffineTransform(rotationAngle: -q * far)).applying(CGAffineTransform(translationX: -q * 3, y: -10)).applying(CGAffineTransform(rotationAngle: angle))
            let out = sideways ? sin(angle) * 9 : q * 5; bit(s, .note, q < 0 ? long / 4 : long * 3 / 4, 1.7, from: (at.x, at.y), to: (at.x + out, at.y - 30), size: sideways ? 16 : 13, spin: q * 0.35)
        }
        for (l, a, t) in s.bits {   // a turn of the loop is the whole life of a note, wherever in it the note starts
            let g = CAAnimationGroup(); g.animations = [a]; g.duration = long; g.repeatCount = .infinity; g.beginTime = CACurrentMediaTime() + t; g.preferredFrameRateRange = .init(minimum: 15, maximum: 30, preferred: 30); l.add(g, forKey: "bit")
        }
    }
    private func loop(_ name: String, _ v: [CGFloat], _ long: Double) {
        guard let part = parts[name] else { return }
        let a = CAKeyframeAnimation(keyPath: part.path); a.values = v.map { $0 * scale(part) }; a.duration = long; a.repeatCount = .infinity
        if v.count == 4 { a.keyTimes = [0, 0.25, 0.75, 1]; a.timingFunctions = [.easeOut, .easeInEaseOut, .easeIn].map { CAMediaTimingFunction(name: $0) } }   // side to side without a stop in the middle
        else { a.timingFunctions = v.dropFirst().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) } }
        a.preferredFrameRateRange = .init(minimum: 15, maximum: 30, preferred: 30)   // a small nod needs no more
        part.layers.forEach { $0.add(a, forKey: "loop " + name) }
    }
}
