import QuartzCore
import SwiftUI

/// What the character is wearing. Everything is drawn here in code; the figures only say where a head, a face or a neck is.
struct Outfit: Equatable {
    enum Hat: String, CaseIterable { case none, cowboy, beanie, cap, crown, sprout
        /// How far it sticks out above the head, so that jumps and hiding places leave room for it.
        var height: CGFloat { switch self { case .none: return 0; case .cowboy: return 25; case .beanie: return 27; case .cap: return 18; case .crown: return 21; case .sprout: return 17 } }
        var loose: Bool { self == .cowboy || self == .crown }   // hops a little when its owner lands
    }
    enum Glasses: String, CaseIterable { case none, aviators, pixels, round, hearts
        var clear: Bool { self == .round || self == .hearts }
    }
    enum Neck: String, CaseIterable { case none, scarf, chain, bowtie, hoodie }
    enum Color: String, CaseIterable { case clay, honey, mint, sky, lilac, pink, oat }
    var hat = Hat.none, glasses = Glasses.none, neck = Neck.none, color = Color.clay

    static func random(not old: Outfit) -> Outfit {
        var new = old
        while new.hat == old.hat || new.color == old.color || (new.glasses == .none && new.neck == .none) {
            new = Outfit(hat: Hat.allCases.dropFirst().randomElement()!, glasses: Glasses.allCases.randomElement()!, neck: Neck.allCases.randomElement()!, color: Color.allCases.randomElement()!)
        }
        return new
    }
}

/// The outfit, remembered from drive to drive.
final class Closet: ObservableObject {
    static let shared = Closet()
    @Published var outfit: Outfit {
        didSet {   // only what changed, so the scarf that comes by itself in December also goes by itself
            let d = UserDefaults.standard
            if outfit.hat != oldValue.hat { d.set(outfit.hat.rawValue, forKey: "buddyHat") }
            if outfit.glasses != oldValue.glasses { d.set(outfit.glasses.rawValue, forKey: "buddyGlasses") }
            if outfit.neck != oldValue.neck { d.set(outfit.neck.rawValue, forKey: "buddyNeck") }
            if outfit.color != oldValue.color { d.set(outfit.color.rawValue, forKey: "buddyColor") }
        }
    }
    private init() {
        func saved(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }
        outfit = Outfit(hat: .init(rawValue: saved("buddyHat")) ?? .none, glasses: .init(rawValue: saved("buddyGlasses")) ?? .none,
                        neck: .init(rawValue: saved("buddyNeck")) ?? (BuddyFigure.winter ? .scarf : .none), color: .init(rawValue: saved("buddyColor")) ?? .clay)
    }
}

/// The colours one body needs: lit and shaded for the felt and the plastic, threads, and three flat ones for the pixels.
struct Dye {
    let felt: [UInt], vinyl: [UInt], fuzz, pale, deep, shade, glow, limb, seam: UInt, pixel: [UInt]
    static func of(_ color: Outfit.Color) -> Dye {
        switch color {
        case .clay: return Dye(felt: [0xF57A55, 0xE65A38], vinyl: [0xFF8E66, 0xE9603F], fuzz: 0xEE6A47, pale: 0xFFC2A0, deep: 0x9C2A14, shade: 0x7A1C0C, glow: 0xFFD9C0, limb: 0x8A2410, seam: 0xA8351B, pixel: [0xEB6A45, 0xFF9670, 0xBF4528])
        case .honey: return Dye(0xFFC94D, 0xEFA62B, pale: 0xFFF0B8, deep: 0x8A4E08)
        case .mint: return Dye(0x7FD9B0, 0x4DB88D, pale: 0xDDFBEA, deep: 0x125842)
        case .sky: return Dye(0x7DC4F2, 0x4A9BDB, pale: 0xDDF2FF, deep: 0x123F75)
        case .lilac: return Dye(0xBBA0F2, 0x9377DB, pale: 0xEEE4FF, deep: 0x41298A)
        case .pink: return Dye(0xFF9DBE, 0xEE749F, pale: 0xFFE3EC, deep: 0x8E1E4E)
        case .oat: return Dye(0xF5E6CB, 0xDDC49C, pale: 0xFFFBF0, deep: 0x7A5A30)
        }
    }
    private init(felt: [UInt], vinyl: [UInt], fuzz: UInt, pale: UInt, deep: UInt, shade: UInt, glow: UInt, limb: UInt, seam: UInt, pixel: [UInt]) {
        (self.felt, self.vinyl, self.fuzz, self.pale, self.deep, self.shade, self.glow, self.limb, self.seam, self.pixel) = (felt, vinyl, fuzz, pale, deep, shade, glow, limb, seam, pixel)
    }
    private init(_ top: UInt, _ low: UInt, pale: UInt, deep: UInt) {
        self.init(felt: [top, low], vinyl: [Dye.mix(top, pale, 0.2), low], fuzz: top, pale: pale, deep: deep, shade: deep, glow: pale, limb: deep, seam: Dye.mix(low, deep, 0.6),
                  pixel: [Dye.mix(top, low, 0.5), Dye.mix(top, pale, 0.5), Dye.mix(low, deep, 0.35)])
    }
    static func mix(_ a: UInt, _ b: UInt, _ t: Double) -> UInt {
        [16, 8, 0].reduce(0) { sum, bit in let p = Double(a >> UInt(bit) & 255), q = Double(b >> UInt(bit) & 255); return sum | UInt((p + (q - p) * t).rounded()) << UInt(bit) }
    }
}

/// The clothes for the block creature. Distances are measured on its body: from the middle of the lower edge, 58 wide, with the top of the head at -46.
/// Glasses are measured from between the eyes.
extension BuddyFigure {
    private func sew(_ box: CGRect, _ k: CGFloat, _ draw: (CGContext) -> Void) -> CALayer {
        let l = picture(box.width, box.height, k) { c in c.translateBy(x: -box.minX, y: -box.minY); c.setLineCap(.round); c.setLineJoin(.round); draw(c) }
        l.position = p(box.midX * k, box.midY * k); return l
    }
    /// A soft, round-looking piece of cloth: lit from above, dark along the lower right edge.
    private func cloth(_ c: CGContext, _ path: CGPath, _ top: UInt, _ low: UInt, _ dark: UInt, _ k: CGFloat, light: CGFloat = 0.5, round: CGFloat = 4) {
        let b = path.boundingBox; c.saveGState(); c.addPath(path); c.clip()
        c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(top), rgb(low)] as CFArray, locations: nil)!, start: CGPoint(x: b.midX, y: b.minY), end: CGPoint(x: b.midX + b.width * 0.1, y: b.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]); c.restoreGState()
        rim(c, path, rgb(dark, 0.65), -0.6, -1, round, k); rim(c, path, rgb(0xFFFFFF, light), 0.5, 0.7, round * 0.45, k)
    }
    private func line(_ c: CGContext, _ color: CGColor, _ width: CGFloat, _ points: [(CGFloat, CGFloat)], bend: (CGFloat, CGFloat)? = nil) {
        c.setStrokeColor(color); c.setLineWidth(width); c.move(to: CGPoint(x: points[0].0, y: points[0].1))
        if let bend { c.addQuadCurve(to: CGPoint(x: points[1].0, y: points[1].1), control: CGPoint(x: bend.0, y: bend.1)) } else { points.dropFirst().forEach { c.addLine(to: CGPoint(x: $0.0, y: $0.1)) } }
        c.strokePath()
    }
    private func pill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil) }
    /// A shape that is the same on both sides, from its left half.
    private func mirrored(_ from: (CGFloat, CGFloat), _ curves: [((CGFloat, CGFloat), (CGFloat, CGFloat), (CGFloat, CGFloat))]) -> CGPath {
        func q(_ v: (CGFloat, CGFloat), _ s: CGFloat = 1) -> CGPoint { CGPoint(x: v.0 * s, y: v.1) }
        let path = CGMutablePath(); path.move(to: q(from)); curves.forEach { path.addCurve(to: q($0.2), control1: q($0.0), control2: q($0.1)) }
        for i in curves.indices.reversed() { path.addCurve(to: q(i == 0 ? from : curves[i - 1].2, -1), control1: q(curves[i].1, -1), control2: q(curves[i].0, -1)) }
        path.closeSubpath(); return path
    }

    func hat(_ kind: Outfit.Hat, _ k: CGFloat) -> CALayer? {
        switch kind {
        case .none: return nil
        case .cowboy: return sew(CGRect(x: -46, y: -74, width: 92, height: 40), k) { c in
            let crown = self.mirrored((-22, -42), [((-21, -52), (-21, -60), (-18, -66)), ((-16, -72.5), (-8, -72.5), (0, -67.5))])
            self.cloth(c, crown, 0xC98A4E, 0x9A5F2C, 0x4A2509, k, light: 0.4, round: 6)
            c.saveGState(); c.addPath(crown); c.clip()   // the dents that fingers leave, and the band
            self.line(c, rgb(0x5E3311, 0.35), 2.6, [(-9, -68), (-11, -54)], bend: (-7, -60)); self.line(c, rgb(0x5E3311, 0.35), 2.6, [(9, -68), (11, -54)], bend: (7, -60))
            self.line(c, rgb(0x3F2316), 5.4, [(-26, -49.5), (26, -49.5)], bend: (0, -44)); self.line(c, rgb(0x8A5A3A), 0.6, [(-26, -51.4), (26, -51.4)], bend: (0, -45.9)); c.restoreGState()
            let path = CGMutablePath(); path.move(to: CGPoint(x: -44, y: -57)); path.addCurve(to: CGPoint(x: 0, y: -37.6), control1: CGPoint(x: -40, y: -44), control2: CGPoint(x: -22, y: -37.6)); path.addCurve(to: CGPoint(x: 44, y: -57), control1: CGPoint(x: 22, y: -37.6), control2: CGPoint(x: 40, y: -44))
            path.addCurve(to: CGPoint(x: 0, y: -45), control1: CGPoint(x: 33, y: -49), control2: CGPoint(x: 18, y: -45)); path.addCurve(to: CGPoint(x: -44, y: -57), control1: CGPoint(x: -18, y: -45), control2: CGPoint(x: -33, y: -49)); path.closeSubpath()
            c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -1.2 * k * self.u * self.px), blur: 2.5 * k * self.u * self.px, color: rgb(0x2A1204, 0.5)); c.addPath(path); c.setFillColor(rgb(0xB87A40)); c.fillPath(); c.restoreGState()
            self.cloth(c, path, 0xDCA062, 0xA96C34, 0x4A2509, k, light: 0.6, round: 3)
            c.setLineDash(phase: 0, lengths: [1.5, 1.6]); self.line(c, rgb(0xFFE3B8, 0.7), 0.55, [(-36, -48.4), (0, -39.4)], bend: (-20, -39.6)); self.line(c, rgb(0xFFE3B8, 0.7), 0.55, [(36, -48.4), (0, -39.4)], bend: (20, -39.6)); c.setLineDash(phase: 0, lengths: [])
            c.addPath(self.star(0, -48.6, 4.2)); c.setFillColor(rgb(0xFFD76A)); c.setStrokeColor(rgb(0x7A4A10)); c.setLineWidth(0.6); c.drawPath(using: .fillStroke)
        }
        case .beanie: return sew(CGRect(x: -34, y: -76, width: 68, height: 44), k) { c in
            let dome = self.mirrored((-30.4, -38), [((-31, -44), (-31, -48), (-29, -52)), ((-24, -62.5), (-12, -65), (0, -65))])
            self.cloth(c, dome, 0x5B84C9, 0x3C5FA3, 0x142853, k, light: 0.35, round: 7)
            c.saveGState(); c.addPath(dome); c.clip()   // ribs that meet at the top
            for i in -5...5 { let x = CGFloat(i) * 6; self.line(c, rgb(0x1D3568, 0.4), 1, [(x, -38), (x * 0.16, -65)], bend: (x * 1.12, -56)); self.line(c, rgb(0xB9D2FF, 0.25), 0.7, [(x + 1.3, -38), (x * 0.16 + 0.5, -65)], bend: (x * 1.12 + 1.3, -56)) }
            c.restoreGState()
            var seed: UInt64 = 5; func roll() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
            c.setFillColor(rgb(0xE9DCC2)); c.fillEllipse(in: CGRect(x: -6, y: -73.4, width: 12, height: 12))
            for _ in 0..<420 { let a = roll() * 2 * .pi, r = 6.6 * sqrt(roll()), l = 1 + roll() * 0.9, x = cos(a) * r, y = -67.4 + sin(a) * r; self.line(c, roll() < (sin(a) * r / 6.6 + 1) * 0.42 ? rgb(0xB39C74, 0.7) : rgb(0xFFF9EC, 0.85), 0.42, [(x, y), (x + cos(a) * l, y + sin(a) * l)]) }
            let cuff = self.pill(-32, -45.5, 64, 10.5, 4.6); self.cloth(c, cuff, 0xF5EBD6, 0xDCCBA6, 0x6B5327, k, light: 0.7, round: 3)
            c.saveGState(); c.addPath(cuff); c.clip(); for i in -9...9 { let x = CGFloat(i) * 3.4; self.line(c, rgb(0x9C8351, 0.45), 0.8, [(x, -44.4), (x, -36.2)]) }; c.restoreGState()
        }
        case .cap: return sew(CGRect(x: -34, y: -68, width: 86, height: 34), k) { c in
            let dome = CGMutablePath(); dome.move(to: CGPoint(x: -30.2, y: -39)); dome.addCurve(to: CGPoint(x: 0, y: -63), control1: CGPoint(x: -32, y: -55), control2: CGPoint(x: -18, y: -63)); dome.addCurve(to: CGPoint(x: 30, y: -41), control1: CGPoint(x: 18, y: -63), control2: CGPoint(x: 30, y: -56))
            dome.addQuadCurve(to: CGPoint(x: -30.2, y: -39), control: CGPoint(x: 0, y: -39.5)); dome.closeSubpath()
            self.cloth(c, dome, 0xF4EEE2, 0xD6CBB6, 0x5F5138, k, light: 0.8, round: 6)
            c.saveGState(); c.addPath(dome); c.clip()
            let front = CGMutablePath(); front.move(to: CGPoint(x: 0, y: -64)); front.addQuadCurve(to: CGPoint(x: -9, y: -38), control: CGPoint(x: -10, y: -54)); front.addLine(to: CGPoint(x: 34, y: -38)); front.addLine(to: CGPoint(x: 34, y: -64)); front.closeSubpath()
            self.cloth(c, front, 0x3FA79A, 0x237569, 0x0B3A33, k, light: 0.35, round: 5); c.setLineDash(phase: 0, lengths: [1.3, 1.4]); self.line(c, rgb(0xC8F5EC, 0.7), 0.5, [(1.6, -63), (-7.4, -40)], bend: (-8, -54)); c.setLineDash(phase: 0, lengths: [])
            self.line(c, rgb(0x5F5138, 0.4), 0.7, [(0, -63), (-24, -39)], bend: (-20, -56)); c.restoreGState()
            let button = self.pill(-3, -65, 6, 3.4, 1.7); self.cloth(c, button, 0x3FA79A, 0x237569, 0x0B3A33, k, round: 1)
            let brim = CGMutablePath(); brim.move(to: CGPoint(x: -8, y: -42.4)); brim.addCurve(to: CGPoint(x: 49, y: -39.6), control1: CGPoint(x: 12, y: -47), control2: CGPoint(x: 42, y: -49)); brim.addQuadCurve(to: CGPoint(x: 46.4, y: -37.6), control: CGPoint(x: 50, y: -37)); brim.addCurve(to: CGPoint(x: -8, y: -38.4), control1: CGPoint(x: 34, y: -42), control2: CGPoint(x: 12, y: -41)); brim.addQuadCurve(to: CGPoint(x: -8, y: -42.4), control: CGPoint(x: -10.6, y: -40.4)); brim.closeSubpath()
            self.cloth(c, brim, 0x4DBBAD, 0x1F6B60, 0x0B3A33, k, light: 0.55, round: 2.4)
            c.addPath(self.star(11, -52.6, 5.6)); c.setFillColor(rgb(0xFFF3D6)); c.fillPath()
        }
        case .crown: return sew(CGRect(x: -26, y: -72, width: 58, height: 36), k) { c in
            c.translateBy(x: 3, y: -43); c.rotate(by: 0.09)   // a little crooked, as if it had been put on in a hurry. Now measured from its own foot
            c.setFillColor(rgb(0x8A5410)); c.fillEllipse(in: CGRect(x: -18, y: -8.6, width: 36, height: 7))   // the inside of the back
            let gold = CGMutablePath(); gold.move(to: CGPoint(x: -18, y: -2)); gold.addLine(to: CGPoint(x: -21, y: -16.5)); gold.addLine(to: CGPoint(x: -12, y: -9.6)); gold.addLine(to: CGPoint(x: -9.6, y: -19.6)); gold.addLine(to: CGPoint(x: -4.4, y: -10.4)); gold.addLine(to: CGPoint(x: 0, y: -22))
            gold.addLine(to: CGPoint(x: 4.4, y: -10.4)); gold.addLine(to: CGPoint(x: 9.6, y: -19.6)); gold.addLine(to: CGPoint(x: 12, y: -9.6)); gold.addLine(to: CGPoint(x: 21, y: -16.5)); gold.addLine(to: CGPoint(x: 18, y: -2)); gold.addQuadCurve(to: CGPoint(x: -18, y: -2), control: CGPoint(x: 0, y: 5)); gold.closeSubpath()
            self.cloth(c, gold, 0xFFE27A, 0xE8A21E, 0x7A4300, k, light: 0.9, round: 3)
            self.line(c, rgb(0x9A5E08, 0.7), 0.7, [(-18.6, -5.6), (18.6, -5.6)], bend: (0, 1.4)); self.line(c, rgb(0xFFF6CC, 0.9), 0.5, [(-18.5, -4.9), (18.5, -4.9)], bend: (0, 2.1))
            for (x, y) in [(-21, -17), (-9.6, -20.2), (0, -22.6), (9.6, -20.2), (21, -17)] as [(CGFloat, CGFloat)] { self.cloth(c, CGPath(ellipseIn: CGRect(x: x - 2.1, y: y - 2.1, width: 4.2, height: 4.2), transform: nil), 0xFFF0A8, 0xF0B12C, 0x7A4300, k, light: 1, round: 1.4) }
            for (x, y, hex) in [(-12, -0.5, 0x58C7E8), (0, 0.5, 0xF0476B), (12, -0.5, 0x58C7E8)] as [(CGFloat, CGFloat, UInt)] {
                let gem = CGPath(ellipseIn: CGRect(x: x - 2.4, y: y - 3.4, width: 4.8, height: 3.8), transform: nil); c.addPath(gem); c.setFillColor(rgb(hex)); c.setStrokeColor(rgb(0x9A5E08)); c.setLineWidth(0.6); c.drawPath(using: .fillStroke); c.setFillColor(rgb(0xFFFFFF, 0.85)); c.fillEllipse(in: CGRect(x: x - 1.4, y: y - 2.7, width: 1.5, height: 1.1))
            }
        }
        case .sprout: return sew(CGRect(x: -20, y: -66, width: 40, height: 26), k) { c in
            self.line(c, rgb(0x3D7A2C), 2.4, [(0, -43.6), (0.6, -54)], bend: (-2.4, -49)); self.line(c, rgb(0xA6DB7E, 0.8), 0.7, [(-0.9, -45), (0, -53)], bend: (-3, -49))
            c.setFillColor(rgb(0x5A2A14, 0.45)); c.fillEllipse(in: CGRect(x: -4.4, y: -45.2, width: 8.8, height: 2.6))
            for (side, size, turn) in [(-1, 0.86, 0.12), (1, 1, -0.1)] as [(CGFloat, CGFloat, CGFloat)] {
                c.saveGState(); c.translateBy(x: 0.6, y: -53.6); c.scaleBy(x: side * size, y: size); c.rotate(by: turn * side)
                let leaf = CGMutablePath(); leaf.move(to: .zero); leaf.addCurve(to: CGPoint(x: 17, y: -8), control1: CGPoint(x: 2, y: -10), control2: CGPoint(x: 10, y: -12)); leaf.addCurve(to: .zero, control1: CGPoint(x: 15, y: 1), control2: CGPoint(x: 6, y: 3.4)); leaf.closeSubpath()
                self.cloth(c, leaf, 0xA4E07A, 0x55A83E, 0x1D5414, k, light: 0.7, round: 2.6); self.line(c, rgb(0x2F7424, 0.65), 0.7, [(1.4, -0.8), (13.6, -6.6)], bend: (7, -4)); c.restoreGState()
            }
        }
        }
    }
    private func star(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
        let s = CGMutablePath(); for i in 0..<10 { let a = CGFloat(i) * .pi / 5 - .pi / 2, d = i % 2 == 0 ? r : r * 0.48, q = CGPoint(x: x + cos(a) * d, y: y + sin(a) * d); i == 0 ? s.move(to: q) : s.addLine(to: q) }; s.closeSubpath(); return s
    }

    /// See-through where it can be, since the eyes do all the talking. Behind clear lenses the eyes are drawn on top, so they stay black.
    func glasses(_ kind: Outfit.Glasses, _ k: CGFloat) -> CALayer? {
        let box = CGRect(x: -31, y: -13, width: 62, height: 27)
        func glare(_ c: CGContext, _ lens: CGPath, _ x: CGFloat, _ a: CGFloat) {
            c.saveGState(); c.addPath(lens); c.clip(); self.line(c, rgb(0xFFFFFF, a), 2.6, [(x - 1, -12), (x - 9, 6)]); self.line(c, rgb(0xFFFFFF, a), 1, [(x + 3, -12), (x - 5, 6)]); c.restoreGState()
        }
        switch kind {
        case .none: return nil
        case .aviators: return sew(box, k) { c in
            for side in [-1, 1] as [CGFloat] {
                let l = CGMutablePath(); func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: side * x, y: y) }
                l.move(to: q(5, -7.6)); l.addCurve(to: q(26.4, -7.6), control1: q(11, -9.6), control2: q(21, -9.6)); l.addCurve(to: q(19.6, 11), control1: q(29.4, -1), control2: q(27, 11)); l.addCurve(to: q(5, -7.6), control1: q(9.6, 11), control2: q(3, 0)); l.closeSubpath()
                c.saveGState(); c.addPath(l); c.clip(); c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0x3A2114, 0.86), rgb(0x9A5A2A, 0.5), rgb(0xF2B45E, 0.4)] as CFArray, locations: [0, 0.5, 1])!, start: CGPoint(x: 0, y: -9), end: CGPoint(x: 0, y: 11), options: []); c.restoreGState()
                glare(c, l, side * 15.6 + 7, 0.3); c.addPath(l); c.setStrokeColor(rgb(0x8A5A12)); c.setLineWidth(1.9); c.strokePath(); c.addPath(l); c.setStrokeColor(rgb(0xFFDF8A)); c.setLineWidth(1.1); c.strokePath()
                self.line(c, rgb(0xE9B645), 1.5, [(side * 27, -6), (side * 30, -5)])
            }
            for y in [-7.8, -3] as [CGFloat] { self.line(c, rgb(0x8A5A12), 1.9, [(-5.2, y), (5.2, y)], bend: (0, y - 1.6)); self.line(c, rgb(0xFFDF8A), 1.1, [(-5.2, y), (5.2, y)], bend: (0, y - 1.6)) }
        }
        case .pixels: return sew(box, k) { c in
            let side: CGFloat = 3.4
            for (y, row) in ["11111111111111111", "01233311112333110", "01323311113233110", "01333311113333110", "00111110001111100"].enumerated() { for (x, d) in row.enumerated() where d != "0" {
                c.setFillColor(rgb([Character("1"): 0x11151C, "2": 0xFFFFFF, "3": 0x3A4860][d]!)); c.fill(CGRect(x: (CGFloat(x) - 8.5) * side, y: -7.6 + CGFloat(y) * side, width: side + 0.05, height: side + 0.05))
            } }
        }
        case .round: return sew(box, k) { c in
            for side in [-1, 1] as [CGFloat] {
                let l = CGPath(ellipseIn: CGRect(x: side * 16.5 - 10.6, y: -10.6, width: 21.2, height: 21.2), transform: nil)
                c.addPath(l); c.setFillColor(rgb(0xF2FBFF, 0.26)); c.fillPath(); glare(c, l, side * 16.5 + 5, 0.32)
                c.addPath(l); c.setStrokeColor(rgb(0x2B1B17)); c.setLineWidth(2.7); c.strokePath(); c.setStrokeColor(rgb(0xB07A5A, 0.9)); c.setLineWidth(0.7); c.addArc(center: CGPoint(x: side * 16.5, y: 0), radius: 11, startAngle: -.pi * 0.9, endAngle: -.pi * 0.35, clockwise: false); c.strokePath()
                self.line(c, rgb(0x2B1B17), 2.2, [(side * 27.2, -2), (side * 29.6, -3)])
            }
            self.line(c, rgb(0x2B1B17), 2.5, [(-6, -1.6), (6, -1.6)], bend: (0, -5.4))
        }
        case .hearts: return sew(box, k) { c in
            self.line(c, rgb(0xC81E5B), 2.6, [(-7, -3.4), (7, -3.4)], bend: (0, -6))
            for side in [-1, 1] as [CGFloat] {
                self.line(c, rgb(0xC81E5B), 2.4, [(side * 25, -4), (side * 29.6, -4)])
                let l = Creature.heart(CGPoint(x: side * 16.3, y: 0.8), 23); c.saveGState(); c.addPath(l); c.clip()
                c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0xF0447E, 0.72), rgb(0xFFB3CB, 0.55)] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: -10), end: CGPoint(x: 0, y: 12), options: []); c.restoreGState()
                glare(c, l, side * 16.3 + 3, 0.35); c.addPath(l); c.setStrokeColor(rgb(0xD8265F)); c.setLineWidth(2.3); c.strokePath(); c.addPath(l); c.setStrokeColor(rgb(0xFF9DBB, 0.8)); c.setLineWidth(0.6); c.strokePath()
            }
        }
        }
    }

    /// What goes all the way round, and what is only at the front and has to disappear when it turns its back.
    func neck(_ kind: Outfit.Neck, _ k: CGFloat) -> (around: CALayer?, front: CALayer?) {
        switch kind {
        case .none: return (nil, nil)
        case .scarf:
            func band(_ c: CGContext, _ box: CGRect, _ stripes: [CGFloat], _ across: Bool) {
                let path = CGPath(roundedRect: box, cornerWidth: 2.6, cornerHeight: 2.6, transform: nil); c.saveGState(); c.addPath(path); c.clip(); c.setFillColor(rgb(0x2E7D68)); c.fill(box); c.setFillColor(rgb(0xF6EAD0))
                for q in stripes { c.fill(across ? CGRect(x: q, y: box.minY, width: 2.6, height: box.height) : CGRect(x: box.minX, y: q, width: box.width, height: 2.2)) }
                c.restoreGState(); rim(c, path, rgb(0x0C2F26, 0.6), -0.4, -0.8, 2, k)
            }
            return (sew(CGRect(x: -32, y: -16, width: 64, height: 12), k) { c in band(c, CGRect(x: -30.5, y: -14.5, width: 61, height: 8), [-24, -14, -4, 6, 22], true) },
                    sew(CGRect(x: 7, y: -16, width: 14, height: 27), k) { c in   // the end that hangs down, with a fringe, and the knot over it
                        for i in 0..<5 { self.line(c, rgb(0xF6EAD0), 1.1, [(10.4 + CGFloat(i) * 1.8, 6), (10.2 + CGFloat(i) * 1.9, 9)]) }
                        band(c, CGRect(x: 9, y: -11, width: 10, height: 18), [1.5], false); band(c, CGRect(x: 8.4, y: -15, width: 11.2, height: 9.4), [], false)
                    })
        case .chain:
            func spot(_ t: CGFloat) -> CGPoint { let x = -28.6 + 57.2 * t, q = x / 28.6; return CGPoint(x: x, y: -5.4 - 9.4 * q * q) }
            return (sew(CGRect(x: -31, y: -18, width: 62, height: 17), k) { c in
                for i in 0..<23 {
                    let t = CGFloat(i) / 22, a = spot(max(0, t - 0.01)), b = spot(min(1, t + 0.01)), o = spot(t); c.saveGState(); c.translateBy(x: o.x, y: o.y); c.rotate(by: atan2(b.y - a.y, b.x - a.x))
                    let link = CGPath(ellipseIn: CGRect(x: -2.1, y: i % 2 == 0 ? -1.7 : -0.7, width: 4.2, height: i % 2 == 0 ? 3.4 : 1.4), transform: nil)
                    c.addPath(link); c.setStrokeColor(rgb(0x7A4A08)); c.setLineWidth(1.9); c.strokePath(); c.addPath(link); c.setStrokeColor(rgb(i % 2 == 0 ? 0xFFD655 : 0xF0B12C)); c.setLineWidth(1.15); c.strokePath(); c.restoreGState()
                    c.setFillColor(rgb(0xFFFBE0, 0.9)); if i % 2 == 0 { c.fillEllipse(in: CGRect(x: o.x - 0.9, y: o.y - 2.1, width: 1.2, height: 0.8)) }
                }
            }, sew(CGRect(x: -8, y: -7, width: 16, height: 16), k) { c in   // a golden steering wheel, what else
                let o = CGPoint(x: 0, y: 1), ring = CGRect(x: -5.2, y: -4.2, width: 10.4, height: 10.4)
                for (color, wide) in [(0x7A4A08, 3.3), (0xF7C23C, 2.2)] as [(UInt, CGFloat)] {
                    c.setStrokeColor(rgb(color)); c.setLineWidth(wide); c.strokeEllipse(in: ring); for a in [0, .pi, .pi / 2] as [CGFloat] { c.move(to: o); c.addLine(to: CGPoint(x: o.x + cos(a) * 5, y: o.y + sin(a) * 5)) }; c.strokePath()
                }
                c.setFillColor(rgb(0xFFE79A)); c.fillEllipse(in: CGRect(x: -1.8, y: -0.8, width: 3.6, height: 3.6)); c.setStrokeColor(rgb(0xFFFBE0)); c.setLineWidth(0.7); c.addArc(center: o, radius: 5.5, startAngle: -.pi * 0.95, endAngle: -.pi * 0.5, clockwise: false); c.strokePath()
            })
        case .bowtie:
            return (sew(CGRect(x: -31, y: -13, width: 62, height: 6), k) { c in self.cloth(c, self.pill(-29.6, -11.6, 59.2, 3.2, 1.4), 0x4A4458, 0x2B2636, 0x0B0910, k, light: 0.25, round: 1) },
                    sew(CGRect(x: -17, y: -19, width: 34, height: 19), k) { c in
                        for side in [-1, 1] as [CGFloat] {
                            let w = CGMutablePath(); func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: side * x, y: y - 9.8) }
                            w.move(to: q(1, -2)); w.addCurve(to: q(13.6, -7), control1: q(5, -3.6), control2: q(9, -8)); w.addCurve(to: q(13.6, 7), control1: q(16, -3), control2: q(16, 3)); w.addCurve(to: q(1, 2), control1: q(9, 8), control2: q(5, 3.6)); w.closeSubpath()
                            self.cloth(c, w, 0xE8425F, 0xB31E40, 0x4A0418, k, light: 0.6, round: 3); c.saveGState(); c.addPath(w); c.clip(); c.setFillColor(rgb(0xFFF1E0, 0.95))
                            for (x, y) in [(6, 0), (10.4, -4), (10.4, 4), (14.2, 0)] as [(CGFloat, CGFloat)] { c.fillEllipse(in: CGRect(x: side * x - 1.05, y: y - 10.85, width: 2.1, height: 2.1)) }
                            self.line(c, rgb(0x5A0A20, 0.55), 0.8, [(side * 2.6, -10.6), (side * 7.4, -13)]); self.line(c, rgb(0x5A0A20, 0.55), 0.8, [(side * 2.6, -9), (side * 7.4, -6.6)]); c.restoreGState()
                        }
                        self.cloth(c, self.pill(-2.8, -13.2, 5.6, 6.8, 2), 0xF0566F, 0xB31E40, 0x4A0418, k, light: 0.7, round: 1.8)
                    })
        case .hoodie:
            let top: UInt = 0x6C78A8, low: UInt = 0x4A5486, dark: UInt = 0x1B2148
            return (sew(CGRect(x: -34, y: -19, width: 68, height: 22), k) { c in
                let shirt = CGMutablePath(); shirt.move(to: CGPoint(x: -29.8, y: -13)); shirt.addLine(to: CGPoint(x: 29.8, y: -13)); shirt.addLine(to: CGPoint(x: 29.8, y: -6)); shirt.addQuadCurve(to: CGPoint(x: 22, y: 1), control: CGPoint(x: 29.8, y: 1)); shirt.addLine(to: CGPoint(x: -22, y: 1)); shirt.addQuadCurve(to: CGPoint(x: -29.8, y: -6), control: CGPoint(x: -29.8, y: 1)); shirt.closeSubpath()
                self.cloth(c, shirt, top, low, dark, k, light: 0.25); c.saveGState(); c.addPath(shirt); c.clip()
                for i in -13...13 { self.line(c, rgb(dark, 0.35), 0.6, [(CGFloat(i) * 2.2, -1.6), (CGFloat(i) * 2.2, 1)]) }; self.line(c, rgb(dark, 0.5), 0.6, [(-30, -2.2), (30, -2.2)]); c.restoreGState()
                let roll = CGMutablePath()   // the hood, lying round the neck
                roll.move(to: CGPoint(x: -29, y: -17.6)); roll.addQuadCurve(to: CGPoint(x: 29, y: -17.6), control: CGPoint(x: 0, y: -12.4)); roll.addCurve(to: CGPoint(x: 0, y: -6.4), control1: CGPoint(x: 36, y: -11), control2: CGPoint(x: 18, y: -6.4)); roll.addCurve(to: CGPoint(x: -29, y: -17.6), control1: CGPoint(x: -18, y: -6.4), control2: CGPoint(x: -36, y: -11)); roll.closeSubpath()
                self.cloth(c, roll, 0x8490C0, low, dark, k, light: 0.5, round: 3)
            }, sew(CGRect(x: -14, y: -13, width: 28, height: 15), k) { c in
                let pocket = CGMutablePath(); pocket.move(to: CGPoint(x: -7, y: -5)); pocket.addLine(to: CGPoint(x: 7, y: -5)); pocket.addLine(to: CGPoint(x: 11, y: -0.6)); pocket.addLine(to: CGPoint(x: -11, y: -0.6)); pocket.closeSubpath()
                c.addPath(pocket); c.setFillColor(rgb(top)); c.fillPath(); c.addPath(pocket); c.setStrokeColor(rgb(dark, 0.55)); c.setLineWidth(0.7); c.strokePath()
                for side in [-1, 1] as [CGFloat] { c.setFillColor(rgb(dark)); c.fillEllipse(in: CGRect(x: side * 5 - 1, y: -10.6, width: 2, height: 2)); self.line(c, rgb(0xF6EAD0), 1.3, [(side * 5, -9.4), (side * 5.4, -2.6)], bend: (side * 6.4, -6)); self.line(c, rgb(0xE8425F), 1.7, [(side * 5.4, -2.8), (side * 5.3, -1.4)]) }
            })
        }
    }
    /// The hoodie's sleeve, measured from the shoulder. The hand stays out.
    func sleeve(_ side: CGFloat, short: Bool, _ k: CGFloat) -> CALayer {
        sew(CGRect(x: -17, y: -9.5, width: 34, height: 19), k) { c in
            c.scaleBy(x: side, y: 1); let from: CGFloat = short ? -5.4 : -14.6
            self.cloth(c, self.pill(from, -8, 7 - from, 16, 5.4), 0x6C78A8, 0x4A5486, 0x1B2148, k, light: 0.35); self.cloth(c, self.pill(4.4, -7.6, 4, 15.2, 1.8), 0x8490C0, 0x5B669A, 0x1B2148, k, light: 0.5, round: 1.4)
        }
    }
}

/// The same clothes for the game sprite, pixel by pixel. They are painted into its pictures, so they hold still when it does.
/// `x` and `y` say how far the first pixel is from the top left corner of its body, which is 20 by 14.
struct PixelCloth {
    let x, y: Int, rows: [String], colors: [Character: UInt]
    static func hat(_ kind: Outfit.Hat) -> PixelCloth? {
        switch kind {
        case .none: return nil
        case .cowboy: return PixelCloth(x: -3, y: -7, rows: [
            "........lll....lll........",
            ".......laaallllaaad.......",
            ".......laaaaddaaaad.......",
            ".......laaaaaaaaaad.......",
            "ll.....bbbbbyybbbbb.....ll",
            "lal....bbbbbyybbbbb....lad",
            ".laallllllllllllllllllaad.",
            "..daaaaaaaaaaaaaaaaaaaad..",
            "....dddddddddddddddddd...."], colors: ["a": 0xB87A40, "l": 0xDCA062, "d": 0x7D4A1E, "b": 0x3F2316, "y": 0xFFD76A])
        case .beanie: return PixelCloth(x: -1, y: -8, rows: [
            ".........www..........",
            "........wwwwv.........",
            "........wwvvv.........",
            "......llllllllll......",
            "....llaadaadaadaad....",
            "...laadaadaadaadaad...",
            "..laadaadaadaadaadad..",
            ".laadaadaadaadaadaadd.",
            "wwvwwvwwvwwvwwvwwvwwvw",
            "wvvwvvwvvwvvwvvwvvwvvv"], colors: ["a": 0x4B70B8, "l": 0x7FA3E0, "d": 0x33528F, "w": 0xF5EBD6, "v": 0xD0BD94])
        case .cap: return PixelCloth(x: 0, y: -6, rows: [
            ".........gg.............",
            ".....wwwlllllll.........",
            "...wwwwlggggggggh.......",
            "..wwwwvlgggyyyggghh.....",
            ".wwwwwvlgggyyygggghh....",
            ".wwwwvvlgggyyygggghh....",
            "wwwwwvllllllllllllllllll",
            "wvvvvvhhhhhhhhhhhhhhhhhh"], colors: ["w": 0xF4EEE2, "v": 0xC9BCA2, "g": 0x2F9184, "l": 0x5CC7B9, "h": 0x1B6258, "y": 0xFFF3D6])
        case .crown: return PixelCloth(x: 3, y: -7, rows: [
            "l.....ll.....l",
            "a.....la.....a",
            "al...laad...ad",
            "aal.laaaad.aad",
            "aaalaaaaaadaad",
            "aaaaaaaaaaaaad",
            "aabbaarraabbad",
            "dddddddddddddd"], colors: ["a": 0xF7C23C, "l": 0xFFF0A8, "d": 0xB8780F, "r": 0xF0476B, "b": 0x58C7E8])
        case .sprout: return PixelCloth(x: 4, y: -6, rows: [
            ".......lll..",
            "lll...laaaa.",
            "laaa.laaad..",
            ".aaaasddd...",
            "..ddds......",
            "....ss......",
            "....s......."], colors: ["a": 0x6FC24F, "l": 0xB5EC8C, "d": 0x3F8A2E, "s": 0x3D7A2C])
        }
    }
    static func glasses(_ kind: Outfit.Glasses) -> PixelCloth? {
        switch kind {
        case .none: return nil
        case .aviators: return PixelCloth(x: 0, y: 3, rows: [
            "yyyyyyyyyyyyyyyyyyyy",
            ".gbwbbbg....gbwbbbg.",
            ".gbbbbbg....gbbbbbg.",
            ".gbbbbog....gbbbbog.",
            "..gooog......gooog.."], colors: ["y": 0xFFDF8A, "g": 0x9A6412, "b": 0x4A2A18, "w": 0xE9C9A8, "o": 0xB87434])
        case .pixels: return PixelCloth(x: 0, y: 4, rows: [
            "11111111111111111111",
            "..1211131..1211131..",
            "..1121331..1121331..",
            "...11111....11111..."], colors: ["1": 0x11151C, "2": 0xFFFFFF, "3": 0x3A4860])
        case .round: return PixelCloth(x: 0, y: 2, rows: [
            "...1111......1111...",
            "..1....1....1....1..",
            ".1......1..1......1.",
            "11......1111......11",
            ".1......1..1......1.",
            ".1......1..1......1.",
            "..1....1....1....1..",
            "...1111......1111..."], colors: ["1": 0x2B1B17])
        case .hearts: return PixelCloth(x: 0, y: 3, rows: [
            "..111.111..111.111..",
            "11121111111121111111",
            "..1211111..1211111..",
            "...11111....11111...",
            "....111......111....",
            ".....1........1....."], colors: ["1": 0xE8336E, "2": 0xFFD0DF])
        }
    }
    static func neck(_ kind: Outfit.Neck) -> (around: PixelCloth?, front: PixelCloth?) {
        switch kind {
        case .none: return (nil, nil)
        case .scarf: return (PixelCloth(x: 0, y: 9, rows: ["ggwwgggwwgggwwgggwwg", "ggwwgggwwgggwwgggwwg"], colors: ["g": 0x2E7D68, "w": 0xF6EAD0]), PixelCloth(x: 14, y: 11, rows: ["ggg", "ggg", "www"], colors: ["g": 0x2E7D68, "w": 0xF6EAD0]))
        case .chain: return (PixelCloth(x: 0, y: 9, rows: ["yd................yd", ".ydy............ydy.", "...ydydy....ydydy...", "........dyyd........"], colors: ["y": 0xFFD655, "d": 0xB8780F]), PixelCloth(x: 8, y: 12, rows: [".yy.", "yddy", "yyyy", ".yy."], colors: ["y": 0xFFD655, "d": 0xB8780F]))
        case .bowtie: return (PixelCloth(x: 0, y: 10, rows: ["kkkkkkkkkkkkkkkkkkkk"], colors: ["k": 0x2B2636]), PixelCloth(x: 5, y: 8, rows: ["rr......rr", "rwrr..rrwr", "rrrrddrrrr", "rwrd..drwr", "dd......dd"], colors: ["r": 0xE8425F, "w": 0xFFE3D6, "d": 0x9C1838]))
        case .hoodie: return (PixelCloth(x: 0, y: 9, rows: ["ll................ll", "llllllllllllllllllll", "aaaaaaaaaaaaaaaaaaaa", "aaaaaaaaaaaaaaaaaaad", "dddddddddddddddddddd"], colors: ["l": 0x8490C0, "a": 0x5A6596, "d": 0x363E6B]), PixelCloth(x: 7, y: 11, rows: ["w....w", "w....w", "r....r"], colors: ["w": 0xF6EAD0, "r": 0xE8425F]))
        }
    }
}
