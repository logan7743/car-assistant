import SwiftUI

/// The opening scene: a horizon that matches the time of day, a road running to it, and the greeting rising letter by letter.
struct Welcome: View {
    let name: String
    var date = Date()
    var still = false   // draw the finished frame, for previews
    @State private var shown = false

    private struct Sky { let colors: [Color], glow: Color, orb: [Color], orbY: CGFloat, stars: Double, hello: String, lines: [String] }
    private static func c(_ hex: UInt) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    private var sky: Sky {
        let c = Self.c
        switch Calendar.current.component(.hour, from: date) {
        case 5..<11: return Sky(colors: [c(0x25407F), c(0x8C6BB1), c(0xF79A7E), c(0xFFD59A)], glow: c(0xFFC27A), orb: [c(0xFFF6D6), c(0xFFC65C)], orbY: 0.60,
                                stars: 0, hello: "Good morning", lines: ["Coffee first, or straight there?", "Fresh day, open road.", "Let's go get it."])
        case 11..<17: return Sky(colors: [c(0x0E4FA8), c(0x2F86D6), c(0x7CC4EE), c(0xD8F0F6)], glow: c(0xFFF3C4), orb: [.white, c(0xFFE58A)], orbY: 0.55,
                                 stars: 0, hello: "Good afternoon", lines: ["Where to?", "Windows down?", "Good day for a drive."])
        case 17..<21: return Sky(colors: [c(0x1B1748), c(0x6A2C7A), c(0xE4577A), c(0xFF9A5A)], glow: c(0xFF7A59), orb: [c(0xFFE7A8), c(0xFF6F61)], orbY: 0.62,
                                 stars: 0.35, hello: "Good evening", lines: ["Golden hour looks good on you.", "Where to tonight?", "Take the long way home."])
        case 21...23: return Sky(colors: [c(0x050816), c(0x111A44), c(0x3A2A6E), c(0x8A4A86)], glow: c(0x9C6BD8), orb: [c(0xFFFDF2), c(0xCBD4F5)], orbY: 0.57,
                                 stars: 1, hello: "Good evening", lines: ["City lights and good music.", "Quiet roads tonight.", "Where to?"])
        default: return Sky(colors: [c(0x03050F), c(0x0B1533), c(0x1D2B5C), c(0x3F3A78)], glow: c(0x6F7BE0), orb: [c(0xFFFDF2), c(0xCBD4F5)], orbY: 0.55,
                            stars: 1, hello: "Up late", lines: ["Just us and the moon.", "Easy does it.", "The road's all yours."])
        }
    }

    var body: some View {
        let sky = self.sky, on = shown || still
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, horizon = h * 0.74, u = min(h, w * 0.75), orb = u * 0.34
            ZStack {
                LinearGradient(colors: sky.colors, startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.76))
                Stars().opacity(on ? sky.stars : 0).animation(.easeIn(duration: 1.2), value: on)
                // Sun or moon, sliding up into place
                Circle().fill(RadialGradient(colors: [sky.glow.opacity(0.75), sky.glow.opacity(0)], center: .center, startRadius: 0, endRadius: h * 0.75))
                    .frame(width: h * 1.5, height: h * 1.5).position(x: w * 0.8, y: h * sky.orbY + (on ? 0 : h * 0.3))
                Circle().fill(LinearGradient(colors: sky.orb, startPoint: .top, endPoint: .bottom))
                    .frame(width: orb, height: orb).position(x: w * 0.8, y: h * sky.orbY + (on ? 0 : h * 0.3))
                Hills(seed: 1.3, height: 0.17).fill(sky.colors[1].opacity(0.55)).frame(height: h * 0.3).position(x: w / 2, y: horizon - h * 0.07)
                Hills(seed: 4.1, height: 0.42).fill(Self.c(0x0C1026).opacity(0.72)).frame(height: h * 0.22).position(x: w / 2, y: horizon - h * 0.02)
                Rectangle().fill(LinearGradient(colors: [Self.c(0x0A0D1E), Self.c(0x05070F)], startPoint: .top, endPoint: .bottom))
                    .frame(height: h - horizon + 1).position(x: w / 2, y: horizon + (h - horizon) / 2)
                Dashes(top: horizon, phase: on ? 1 : 0).fill(sky.glow.opacity(0.9)).animation(.linear(duration: 3.4), value: on)
                VStack(alignment: .leading, spacing: -u * 0.03) {
                    Letters(text: name.isEmpty ? sky.hello : sky.hello + ",", size: u * 0.25, on: on, start: 0.15, still: still)
                    if !name.isEmpty { Letters(text: name, size: u * 0.36, on: on, start: 0.55, still: still) }
                    Text(sky.lines[Calendar.current.component(.minute, from: date) % sky.lines.count])
                        .font(.system(size: u * 0.062, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.92))
                        .lineLimit(1).minimumScaleFactor(0.4).padding(.top, u * 0.06)
                        .opacity(on ? 1 : 0).offset(y: on ? 0 : 12).animation(.easeOut(duration: 0.7).delay(1.25), value: on)
                }
                .shadow(color: .black.opacity(0.28), radius: 14, y: 4)
                .frame(width: w * 0.88, alignment: .leading).position(x: w / 2, y: h * 0.43)
            }
            .animation(.spring(response: 1.5, dampingFraction: 0.85), value: on)
        }
        .ignoresSafeArea()
        .onAppear { shown = true }
    }

    /// Letters spring up one after another. The whole line shrinks if the screen is narrow.
    private struct Letters: View {
        let text: String, size: CGFloat, on: Bool, start: Double, still: Bool
        var body: some View {
            HStack(spacing: 0) {
                ForEach(Array(text.enumerated()), id: \.offset) { i, letter in
                    Text(String(letter)).fixedSize()
                        .offset(y: on ? 0 : size * 0.7).opacity(on ? 1 : 0).rotationEffect(.degrees(on ? 0 : 14), anchor: .bottomLeading)
                        .animation(still ? nil : .spring(response: 0.55, dampingFraction: 0.62).delay(start + Double(i) * 0.045), value: on)
                }
            }
            .font(.system(size: size, weight: .heavy, design: .rounded)).foregroundColor(.white)
            .modifier(ShrinkToFit())
        }
    }
    private struct ShrinkToFit: ViewModifier {
        @State private var natural: CGSize = .zero
        func body(content: Content) -> some View {
            GeometryReader { room in
                let scale = natural.width > 0 ? min(1, room.size.width / natural.width) : 1
                content.fixedSize().background(GeometryReader { g in Color.clear.onAppear { natural = g.size }.onChange(of: g.size) { natural = $0 } })
                    .scaleEffect(scale, anchor: .leading).frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: natural.height > 0 ? natural.height : nil)
        }
    }
    private struct Stars: View {
        var body: some View {
            Canvas { context, size in
                var n: UInt64 = 7
                func next() -> CGFloat { n = n &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(n >> 40) / CGFloat(1 << 24) }
                for _ in 0..<130 {
                    let r = 0.5 + next() * 1.3, p = CGPoint(x: next() * size.width, y: next() * size.height * 0.62)
                    context.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.25 + next() * 0.7)))
                }
            }
        }
    }
    private struct Hills: Shape {
        let seed: CGFloat, height: CGFloat
        func path(in r: CGRect) -> Path {
            var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.maxY))
            for i in 0...80 {
                let t = CGFloat(i) / 80, y = sin(t * 5 + seed) * 0.5 + sin(t * 11 + seed * 2) * 0.24 + sin(t * 23 + seed) * 0.08
                p.addLine(to: CGPoint(x: r.minX + t * r.width, y: r.midY - y * r.height * height))
            }
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath(); return p
        }
    }
    /// Centre line of the road, coming toward you.
    private struct Dashes: Shape {
        let top: CGFloat; var phase: CGFloat
        var animatableData: CGFloat { get { phase } set { phase = newValue } }
        func path(in r: CGRect) -> Path {
            var p = Path(); let depth = r.maxY - top, middle = r.width * 0.5
            func at(_ t: CGFloat) -> (CGFloat, CGFloat) { let s = t * t; return (top + depth * s, 1 + 9 * s) }
            for i in 0..<7 {
                let a = (CGFloat(i) / 7 + phase * 5).truncatingRemainder(dividingBy: 1), (y0, w0) = at(a), (y1, w1) = at(min(1, a + 0.075))
                p.move(to: CGPoint(x: middle - w0, y: y0)); p.addLine(to: CGPoint(x: middle + w0, y: y0))
                p.addLine(to: CGPoint(x: middle + w1, y: y1)); p.addLine(to: CGPoint(x: middle - w1, y: y1)); p.closeSubpath()
            }
            return p
        }
    }
}
