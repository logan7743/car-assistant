import Foundation
import QuartzCore

/// A. The plush toy on its own. Rests with squeezed eyes and opens them to look around.
final class PlushBlock: BuddyFigure {
    private var c: Creature!
    override var surprises: [String] { ["wave", "hop", "wiggle"] }
    override func build() {
        c = Creature(self, scale: 1.16, skin: .felt, happy: true); c.pose.position = p(50, 86)
        root.addSublayer(shadow(50, 86, 84, 14)); root.addSublayer(c.pose)
    }
    override func breathe() { forever(c.torso, "transform.scale.y", 1, mood == .calm ? 1.018 : 1.035, mood == .calm ? 3.2 : 2.2) }
    override func perform(_ move: String) {
        switch move {
        case "blink": c.blink()
        case "look": c.look(Bool.random() ? 1 : -1)
        case "wave":
            c.wave(1); go([c.torso], "transform.rotation.z", 3.4, [(0, 0), (0.6, -0.06), (2.7, -0.06), (3.4, 0)])
        case "hop":
            go([c.pose], "transform.translation.y", 2, [(0, 0), (0.45, 0), (0.85, -13), (1.25, 0), (2, 0)])
            go([c.torso], "transform.scale.y", 2, [(0, 1), (0.45, 0.88), (0.8, 1.05), (1.2, 1.02), (1.42, 0.9), (2, 1)])
            go([c.torso], "transform.scale.x", 2, [(0, 1), (0.45, 1.05), (0.8, 0.98), (1.2, 1), (1.42, 1.05), (2, 1)])
            for (i, s) in zip([0, 1], [-1, 1] as [CGFloat]) { go([c.arms[i]], "transform.rotation.z", 2, [(0, 0), (0.45, 0.25 * s), (0.85, -0.6 * s), (1.3, 0.1 * s), (2, 0)]) }
            for (i, leg) in c.legs.enumerated() { let s: CGFloat = i < 2 ? 1 : -1; go([leg], "transform.rotation.z", 2, [(0, 0), (0.5, 0), (0.85, 0.22 * s), (1.2, 0), (2, 0)]) }
        default:   // a little dance on the spot
            func steps(_ odd: CGFloat, _ even: CGFloat) -> [(Double, CGFloat)] {
                [(0, 0), (0.4, odd), (0.76, even), (1.12, odd), (1.48, even), (1.84, odd), (2.2, even), (2.56, odd), (2.95, 0), (3.2, 0)]
            }
            for (i, leg) in c.legs.enumerated() { go([leg], "transform.translation.y", 3.2, i % 2 == 0 ? steps(-4.5, 0) : steps(0, -4.5)) }
            go([c.torso], "transform.rotation.z", 3.2, steps(0.05, -0.05))
            go([c.arms[0]], "transform.rotation.z", 3.2, steps(0.5, -0.1)); go([c.arms[1]], "transform.rotation.z", 3.2, steps(0.1, -0.5))
        }
    }
}

/// B. A game sprite: small pictures, 30 pixels square, swapped a few times a second at most.
final class PixelBlock: BuddyFigure {
    private enum Eyes { case open, squeezed, asleep }
    private struct Frame: Hashable { var sink = 0, hop = 0, left = 0, right = 0, legs = [0, 0, 0, 0], eyes = Eyes.open, look = 0, lean = 0, heart = 0, bubble = 0 }
    private let sprite = CALayer(), act = CALayer()   // resting, and whatever it is doing now
    private var drawn: [Frame: CGImage] = [:]
    override var surprises: [String] { ["wave", "dance", "nap"] }

    override func build() {
        let cell = max(1, (100 * u * px / 30).rounded(.down)) / px, corner = ((100 * u - 30 * cell) / 2 * px).rounded() / px   // whole screen pixels, so edges stay sharp
        for l in [sprite, act] { l.frame = CGRect(x: corner, y: corner, width: 30 * cell, height: 30 * cell); l.magnificationFilter = .nearest; l.contents = image(Frame()); root.addSublayer(l) }
        act.opacity = 0
    }
    private func image(_ f: Frame) -> CGImage {
        if let done = drawn[f] { return done }
        let c = CGContext(data: nil, width: 30, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: 30); c.scaleBy(x: 1, y: -1)
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt) { c.setFillColor(rgb(color)); c.fill(CGRect(x: x, y: y, width: w, height: h)) }
        let base: UInt = 0xEB6A45, light: UInt = 0xFF9670, dark: UInt = 0xBF4528, ink: UInt = 0x1C1210
        let floor = 28 - f.hop, x = 5 + f.lean, y = 10 + f.sink - f.hop, h = 14, mid = y + 6
        for i in 0..<4 { let lx = 6 + i * 5, top = y + h, long = floor - top - f.legs[i]; if long > 0 { box(lx, top, 3, long, base); box(lx + 2, top, 1, long, dark); box(lx, top + long - 1, 3, 1, dark) } }
        for (ax, up, inner) in [(x - 3, f.left, x - 1), (x + 20, f.right, x + 20)] {   // a raised arm keeps its inner column against the body
            let ay = mid - up; box(ax, ay, 3, 5, base); box(ax, ay, 3, 1, light); box(ax, ay + 4, 3, 1, dark); box(inner, ay + 1, 1, 3, dark)
        }
        box(x + 1, y, 18, h, base); box(x, y + 1, 20, h - 2, base)
        box(x + 1, y, 18, 1, light); box(x, y + 1, 1, h - 3, light); box(x + 2, y + 2, 3, 1, light); box(x + 2, y + 3, 1, 1, light)
        box(x + 1, y + h - 1, 18, 1, dark); box(x + 19, y + 2, 1, h - 3, dark); box(x + 18, y + h - 2, 1, 1, dark)
        let e = f.look, ey = y + 4
        switch f.eyes {
        case .open: box(x + 4 + e, ey, 2, 4, ink); box(x + 14 + e, ey, 2, 4, ink)
        case .squeezed: for (row, d) in [0, 1, 2, 1, 0].enumerated() { box(x + 3 + d, ey + row - 0, 2, 1, ink); box(x + 15 - d, ey + row, 2, 1, ink) }
        case .asleep: box(x + 3, ey + 3, 4, 1, ink); box(x + 13, ey + 3, 4, 1, ink)
        }
        if f.heart > 0 {
            let hx = 24, hy = 7 - f.heart
            for (row, line) in ["11011", "11111", "01110", "00100"].enumerated() { for (col, on) in line.enumerated() where on == "1" { box(hx + col, hy + row, 1, 1, col == 1 && row == 0 ? 0xFFC0CC : 0xF55C7A) } }
        }
        if f.bubble > 0 { let r = f.bubble, bx = x + 9, by = ey + 7 - r; if r < 3 { box(bx, by, r + 1, r + 1, 0x9ADBF0) } else { box(bx + 1, by, 2, 4, 0x9ADBF0); box(bx, by + 1, 4, 2, 0x9ADBF0) }; if r > 1 { box(bx + 1, by + 1, 1, 1, 0xFFFFFF) } }
        let done = c.makeImage()!; drawn[f] = done; return done
    }
    private func show(_ frames: [(Double, Frame)]) {
        let a = film(frames); add(a, act); go([act], "opacity", a.duration, [(0, 1), (a.duration, 1)]); go([sprite], "opacity", a.duration, [(0, 0), (a.duration, 0)])
    }
    private func film(_ frames: [(Double, Frame)]) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: "contents"), total = frames.reduce(0) { $0 + $1.0 }; var t = 0.0
        a.calculationMode = .discrete; a.duration = total; a.values = frames.map { image($0.1) }
        a.keyTimes = frames.map { step in defer { t += step.0 }; return NSNumber(value: t / total) } + [1]; return a
    }
    override func breathe() {
        let half = mood == .calm ? 2.4 : 1.2, a = film([(half, Frame()), (half, Frame(sink: 1))]); a.repeatCount = .infinity; sprite.add(a, forKey: "breathe")
    }
    override func perform(_ move: String) {
        switch move {
        case "blink": show([(0.35, Frame(eyes: .squeezed))])
        case "look":
            let s = Bool.random() ? 1 : -1
            show([(0.2, Frame(look: s)), (1.4, Frame(look: 2 * s)), (0.3, Frame(eyes: .squeezed)), (0.2, Frame(look: -s)), (1.4, Frame(look: -2 * s)), (0.2, Frame(look: -s))])
        case "wave":
            let up = Frame(right: 5, eyes: .squeezed), down = Frame(right: 2, eyes: .squeezed)
            show([(0.25, Frame(right: 2)), (0.35, up), (0.35, down), (0.35, up), (0.35, down), (0.35, up), (0.35, down), (0.25, Frame(right: 1))])
        case "dance":
            var steps: [(Double, Frame)] = [(0.25, Frame(sink: 1, eyes: .squeezed))]
            for i in 0..<6 { let odd = i % 2; steps.append((0.36, Frame(left: odd * 3, right: 3 - odd * 3, legs: odd == 0 ? [1, 0, 1, 0] : [0, 1, 0, 1], eyes: .squeezed, lean: odd * 2 - 1, heart: min(i, 4)))) }
            show(steps + [(0.3, Frame(sink: 1, heart: 5)), (0.3, Frame(heart: 6))])
        default:
            let low = Frame(sink: 2, left: -1, right: -1, eyes: .asleep); var b = [low, low, low, low, low]; for i in 0..<5 { b[i].bubble = [0, 1, 2, 3, 2][i] }
            let puff: [(Double, Frame)] = [(0.5, b[0]), (0.35, b[1]), (0.35, b[2]), (0.8, b[3]), (0.35, b[4])]
            show([(0.4, Frame(sink: 1, eyes: .asleep))] + puff + puff + [(0.3, Frame(sink: 1, eyes: .squeezed)), (0.4, Frame(hop: 1))])
        }
    }
}

/// C. The plush toy living in a small cream machine. The case is a picture with a hole, so it hides whatever slips below the window.
final class ToyWindow: BuddyFigure {
    private var c: Creature!, card: CALayer!, fog = CAGradientLayer()
    override var surprises: [String] { ["press", "card", "peek"] }

    /// A rounded box, a little narrower at the top.
    private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ lean: CGFloat, _ r: CGFloat) -> CGPath {
        let q = [CGPoint(x: x + lean, y: y), CGPoint(x: x + w - lean, y: y), CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h)], path = CGMutablePath()
        path.move(to: CGPoint(x: x + w / 2, y: y)); for i in 1...4 { path.addArc(tangent1End: q[i % 4], tangent2End: q[(i + 1) % 4], radius: r) }; path.closeSubpath(); return path
    }
    override func build() {
        let hole = box(12.5, 14, 75, 53, 2.6, 9), frame = box(8.5, 10, 83, 61, 2.8, 12.5), shell = box(2.5, 3, 95, 93, 4.5, 16)
        let back = picture(100, 100) { c in
            c.addPath(frame); c.clip(); c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0x7F6B53), rgb(0xB79D7A), rgb(0xE3CDA6)] as CFArray, locations: [0, 0.72, 1])!, start: CGPoint(x: 0, y: 10), end: CGPoint(x: 0, y: 68), options: [])
        }
        let front = picture(100, 100) { c in
            let ring = CGMutablePath(); ring.addPath(shell); ring.addPath(hole); c.saveGState(); c.addPath(ring); c.clip(using: .evenOdd)
            c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0xF7EBCF), rgb(0xE2CDA4)] as CFArray, locations: [0, 1])!, start: CGPoint(x: 20, y: 0), end: CGPoint(x: 45, y: 100), options: [.drawsAfterEndLocation])
            self.rim(c, shell, rgb(0x6B4E2A, 0.55), -1.5, -2.5, 8); self.rim(c, shell, rgb(0xFFFFFF, 0.8), 0.8, 1, 3)
            c.addPath(frame); c.setFillColor(rgb(0x34507A)); c.fillPath()
            self.rim(c, frame, rgb(0x8FB2DC, 0.7), 0.4, 0.6, 1.2); self.rim(c, frame, rgb(0x0E1B30, 0.7), -0.5, -0.8, 1.6); c.restoreGState()
            c.saveGState(); c.addPath(hole); c.clip()   // glass: a dark lip and two soft streaks
            self.rim(c, hole, rgb(0x2A1C10, 0.6), 0, 1.6, 5)
            for (x, w, a) in [(64, 9, 0.17), (76, 3, 0.13)] as [(CGFloat, CGFloat, CGFloat)] {
                c.setFillColor(rgb(0xFFFFFF, a)); c.move(to: CGPoint(x: x + 14, y: 12)); c.addLine(to: CGPoint(x: x + 14 + w, y: 12)); c.addLine(to: CGPoint(x: x - 4 + w, y: 42)); c.addLine(to: CGPoint(x: x - 4, y: 42)); c.fillPath()
            }
            c.restoreGState()
            let slot = CGPath(roundedRect: CGRect(x: 18, y: 78, width: 40, height: 9), cornerWidth: 3, cornerHeight: 3, transform: nil), tray = CGPath(roundedRect: CGRect(x: 20, y: 81, width: 36, height: 7.5), cornerWidth: 2.4, cornerHeight: 2.4, transform: nil)
            c.setFillColor(rgb(0x5C4730)); c.addPath(slot); c.fillPath(); c.setFillColor(rgb(0xEFDDB8)); c.addPath(tray); c.fillPath(); self.rim(c, tray, rgb(0x6B4E2A, 0.5), -0.3, -0.8, 2)
            let knob = CGPath(ellipseIn: CGRect(x: 69, y: 75.5, width: 15, height: 15), transform: nil), seat = CGPath(ellipseIn: CGRect(x: 67.6, y: 74.4, width: 17.8, height: 17.8), transform: nil)
            c.setFillColor(rgb(0x6B5638, 0.55)); c.addPath(seat); c.fillPath(); c.setFillColor(rgb(0x8C8F3E)); c.addPath(knob); c.fillPath()
            self.rim(c, knob, rgb(0x33360F, 0.7), -0.6, -1.2, 3); self.rim(c, knob, rgb(0xF2F4B0, 0.7), 0.5, 0.7, 1.6)
        }
        c = Creature(self, scale: 0.84, skin: .felt, happy: false, armInFront: true); c.pose.position = p(50, 66.5)
        card = picture(26, 20, 1) { c in
            let r = CGPath(roundedRect: CGRect(x: 1, y: 1, width: 24, height: 18), cornerWidth: 1.6, cornerHeight: 1.6, transform: nil)
            c.setShadow(offset: CGSize(width: 0, height: -1), blur: 5, color: rgb(0x3A0F06, 0.5)); c.setFillColor(rgb(0xF8EED8)); c.addPath(r); c.fillPath()
        }
        card.position = p(18, 22); card.opacity = 0; c.torso.insertSublayer(card, below: c.arms[1])
        fog.type = .radial; fog.startPoint = CGPoint(x: 0.5, y: 0.5); fog.endPoint = CGPoint(x: 1, y: 1); fog.colors = [rgb(0xFFFFFF, 0.6), rgb(0xFFFFFF, 0.35), rgb(0xFFFFFF, 0)]
        fog.bounds = CGRect(x: 0, y: 0, width: 26 * u, height: 15 * u); fog.position = p(50, 50); fog.opacity = 0
        for l in [back, front] { l.position = p(50, 50) }
        [back, shadow(50, 65.5, 66, 8), c.pose, fog, front].forEach(root.addSublayer)
    }
    override func breathe() { forever(c.torso, "transform.scale.y", 1, mood == .calm ? 1.018 : 1.035, mood == .calm ? 3.2 : 2.2) }
    override func perform(_ move: String) {
        switch move {
        case "blink": c.blink()
        case "look": c.look(Bool.random() ? 1 : -1, 3)
        case "press":   // nose to the glass
            c.flip(4, 0.75, 2.9)
            go([c.pose], "transform.scale.x", 4, [(0, 1), (0.35, 0.96), (0.9, 1.26), (1.2, 1.22), (2.9, 1.22), (3.6, 1), (4, 1)])
            go([c.pose], "transform.scale.y", 4, [(0, 1), (0.35, 0.96), (0.9, 1.08), (1.2, 1.12), (2.9, 1.12), (3.6, 1), (4, 1)])
            go([c.pose], "transform.translation.y", 4, [(0, 0), (0.35, 0), (0.9, 3), (2.9, 3), (3.6, 0), (4, 0)])
            go([fog], "opacity", 4, [(0, 0), (1.1, 0), (1.7, 0.75), (2.8, 0.55), (3.8, 0), (4, 0)])
            go([c.arms[0]], "transform.rotation.z", 4, [(0, 0), (0.9, 0.55), (2.9, 0.55), (3.6, 0), (4, 0)])
            go([c.arms[1]], "transform.rotation.z", 4, [(0, 0), (0.9, 0.2), (2.9, 0.2), (3.6, 0), (4, 0)]); go([c.arms[1]], "transform.translation.y", 4, [(0, 0), (0.9, 6), (2.9, 6), (3.6, 0), (4, 0)])
            go([c.arms[1]], "transform.translation.x", 4, [(0, 0), (0.9, -5), (2.9, -5), (3.6, 0), (4, 0)])
        case "card":
            go([card], "transform.translation.y", 4.6, [(0, 0), (0.4, 0), (1.1, -30), (1.35, -27), (3.4, -27), (4.1, 0), (4.6, 0)])
            go([card], "opacity", 4.6, [(0, 1), (4.15, 1), (4.16, 0), (4.6, 0)])
            go([card], "transform.rotation.z", 4.6, [(0, 0), (1.1, -0.08), (1.6, 0.05), (2.1, -0.05), (2.6, 0.04), (3.4, 0), (4.6, 0)])
            go([c.arms[1]], "transform.rotation.z", 4.6, [(0, 0), (0.45, 1.1), (1.1, 0.35), (3.4, 0.35), (4.1, 1.0), (4.6, 0)])
            go([c.arms[1]], "transform.translation.x", 4.6, [(0, 0), (0.45, -3), (3.4, -3), (4.6, 0)])
            c.flip(4.6, 1.2, 3.2)
        default:   // hide, then look over the edge
            go([c.pose], "transform.translation.y", 5.4, [(0, 0), (0.25, -2), (0.9, 24), (4.1, 24), (4.6, -3), (4.95, 0), (5.4, 0)])
            go([c.face], "transform.translation.x", 5.4, [(0, 0), (1.3, 0), (1.7, -4), (2.4, -4), (2.9, 3), (3.6, 3), (4.1, 0), (5.4, 0)])
            c.flip(5.4, 4.3, 5.1)
        }
    }
}

/// D. The creature, in smooth toy plastic, too big for its tiny car.
final class LittleDriver: BuddyFigure {
    private var c: Creature!, car = CALayer(), wheels: [CALayer] = [], wheel: CALayer!, puff = CAShapeLayer()
    override var surprises: [String] { ["wave", "bump", "zoom"] }
    override func build() {
        car = CALayer(); car.position = p(50, 91)   // on the road, under the middle; children are measured from here
        c = Creature(self, scale: 0.87, skin: .vinyl, legs: false, happy: false); c.pose.position = p(-12, -13)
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
        puff.path = { let q = CGMutablePath(); for (x, y, r) in [(0, 0, 3.4), (-4, -1.4, 2.6), (-2, -4, 2.4)] as [(CGFloat, CGFloat, CGFloat)] { q.addEllipse(in: CGRect(x: (x - r) * u, y: (y - r) * u, width: 2 * r * u, height: 2 * r * u)) }; return q }()
        puff.fillColor = rgb(0xDCE6EE, 0.8); puff.position = p(-46, -8); puff.opacity = 0; puff.contentsScale = px
        root.addSublayer(shadow(50, 91, 96, 10)); root.addSublayer(car); ([puff, c.pose, holder, shell] + wheels).forEach(car.addSublayer)
    }
    override func breathe() {
        forever(c.torso, "transform.scale.y", 1, mood == .calm ? 1.018 : 1.03, mood == .calm ? 3.2 : 2.2)
        if mood == .playful { forever(c.pose, "transform.translation.y", 0, -1.1, 1.5) }
    }
    override func perform(_ move: String) {
        switch move {
        case "blink": c.blink()
        case "look":
            let s: CGFloat = Bool.random() ? 1 : -1; c.look(s, 5.5)
            go([wheel], "transform.rotation.z", 5, [(0, 0), (0.8, 0.7 * s), (2.1, 0.7 * s), (3.1, -0.7 * s), (4.2, -0.7 * s), (5, 0)])
        case "wave":
            c.wave(0); c.flip(3.4, 0.6, 2.8)
            go([c.torso], "transform.rotation.z", 3.4, [(0, 0), (0.6, 0.06), (2.7, 0.06), (3.4, 0)])
        case "bump":   // front wheels over it, then the back ones
            go([car], "transform.rotation.z", 2.6, [(0, 0), (0.3, 0), (0.65, -0.09), (1.05, 0), (1.4, 0.07), (1.8, 0), (2.6, 0)])
            go([car], "transform.translation.y", 2.6, [(0, 0), (0.3, 0), (0.65, -4), (1.05, -1), (1.4, -4), (1.8, 0), (2.6, 0)])
            go([c.torso], "transform.translation.y", 2.6, [(0, 0), (0.45, 0), (0.85, -5), (1.2, 0), (1.55, -4), (2, 0), (2.6, 0)])
            c.flip(2.6, 0.5, 2)
        default:
            go([car], "transform.translation.x", 4.4, [(0, 0), (0.6, -3), (1.5, 5), (2.3, 5), (3.8, 0), (4.4, 0)])
            go([car], "transform.rotation.z", 4.4, [(0, 0), (0.6, 0), (1, -0.04), (1.6, 0.02), (2, 0), (4.4, 0)])
            go(wheels, "transform.rotation.z", 4.4, [(0, 0), (0.6, -0.3), (1.5, 0.55), (2.3, 0.55), (3.8, 0), (4.4, 0)])
            go([puff], "opacity", 4.4, [(0, 0), (0.7, 0), (1, 0.8), (1.9, 0), (4.4, 0)]); go([puff], "transform.scale", 4.4, [(0, 0.4), (0.7, 0.4), (1.9, 1.3), (4.4, 1.3)])
            c.flip(4.4, 0.7, 2.2)
        }
    }
}
