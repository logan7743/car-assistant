import SwiftUI

/// Dressing the character: a live mirror, one tab for each kind of thing, and big pictures to tap.
struct Wardrobe: View {
    var close: () -> Void
    private enum Slot: String, CaseIterable { case hat = "Hat", glasses = "Glasses", neck = "Neck", color = "Color", kind = "Buddy"
        var icon: String { switch self { case .hat: return "crown.fill"; case .glasses: return "eyeglasses"; case .neck: return "tshirt.fill"; case .color: return "paintpalette.fill"; case .kind: return "person.2.fill" } }
    }
    @ObservedObject private var closet = Closet.shared
    @ObservedObject private var turn = Buddy.Turn.shared
    @State private var slot = Slot.hat

    var body: some View {
        GeometryReader { g in
            let upright = g.size.height > g.size.width, mirror = upright ? min(g.size.width - 60, g.size.height * 0.4) : min(g.size.height - 84, g.size.width * 0.42)
            Group {
                if upright {
                    VStack(spacing: 14) { title.frame(maxWidth: .infinity, alignment: .leading); look(mirror); shuffle; tabs; choices(100, 104) }.padding(.horizontal, 18)
                } else {
                    HStack(spacing: 22) {
                        VStack(spacing: 8) { look(mirror); shuffle }.frame(width: g.size.width * 0.42)
                        VStack(spacing: 12) { title.frame(maxWidth: .infinity, alignment: .leading); tabs; choices(84, 95) }   // two rows fit without scrolling
                    }.padding(.horizontal, 10)
                }
            }.padding(.top, 14).frame(width: g.size.width, height: g.size.height)
        }
        .background { LinearGradient(colors: [.ember.opacity(0.28), .night, .night], startPoint: .topLeading, endPoint: .bottomTrailing).background(Color.night).ignoresSafeArea() }
        .overlay(alignment: .topTrailing) {
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 20, weight: .bold)).frame(width: 52, height: 52).background(Color.panel, in: Circle()) }
                .buttonStyle(Press()).padding(.top, 14).padding(.trailing, 18).accessibilityLabel("Close wardrobe")
        }
        .foregroundColor(.white)
        // The one on the main screen steps out meanwhile: two of them would draw every change twice. It comes back with a full entrance in its new clothes.
        .onAppear { turn.hidden = true }.onDisappear { turn.arrive(); turn.hidden = false }
    }
    private var title: some View { Text("Wardrobe").font(.system(size: 32, weight: .bold, design: .rounded)).frame(height: 52) }
    private func look(_ size: CGFloat) -> some View {
        Buddy.Fitting(size: size).background { Ellipse().fill(RadialGradient(colors: [.ember.opacity(0.32), .clear], center: .center, startRadius: 0, endRadius: size * 0.62)).frame(width: size * 1.24, height: size * 1.24) }
    }
    private var shuffle: some View {
        Button { closet.outfit = .random(not: closet.outfit) } label: {
            Label("Surprise me", systemImage: "shuffle").font(.system(size: 19, weight: .bold, design: .rounded)).padding(.horizontal, 26).frame(height: 56).background(bright, in: Capsule())
        }.buttonStyle(Press())
    }
    private var tabs: some View {
        HStack(spacing: 8) {
            ForEach(Slot.allCases, id: \.self) { s in
                Button { slot = s } label: {
                    VStack(spacing: 3) { Image(systemName: s.icon).font(.system(size: 19, weight: .semibold)).frame(height: 23); Text(s.rawValue).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7) }
                        .frame(maxWidth: .infinity).frame(height: 58).background(s == slot ? AnyShapeStyle(Color.white.opacity(0.2)) : AnyShapeStyle(Color.panel), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(Press()).accessibilityAddTraits(s == slot ? .isSelected : [])
            }
        }
    }
    private func choices(_ wide: CGFloat, _ high: CGFloat) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: wide), spacing: 10)], spacing: 10) {
                switch slot {
                case .hat: ForEach(Outfit.Hat.allCases, id: \.self) { v in tile(high, name(v), closet.outfit.hat == v, { closet.outfit.hat = v }) { thing(.hat(v)) } }
                case .glasses: ForEach(Outfit.Glasses.allCases, id: \.self) { v in tile(high, name(v), closet.outfit.glasses == v, { closet.outfit.glasses = v }) { thing(.glasses(v)) } }
                case .neck: ForEach(Outfit.Neck.allCases, id: \.self) { v in tile(high, name(v), closet.outfit.neck == v, { closet.outfit.neck = v }) { thing(.neck(v)) } }
                case .color: ForEach(Outfit.Color.allCases, id: \.self) { v in tile(high, v.rawValue.capitalized, closet.outfit.color == v, { closet.outfit.color = v }) { thing(.color(v)) } }
                case .kind:
                    tile(high, "Take turns", turn.pinned == nil, { turn.pinned = nil }) { Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 34, weight: .semibold)) }
                    ForEach(Buddy.Kind.allCases, id: \.self) { v in tile(high, name(v), turn.pinned == v, { turn.pinned = v }) { thing(.kind(v, closet.outfit)) } }
                }
            }.padding(.bottom, 20)
        }.id(slot)   // each tab starts at the top
    }
    private func tile<V: View>(_ high: CGFloat, _ name: String, _ on: Bool, _ choose: @escaping () -> Void, @ViewBuilder _ picture: () -> V) -> some View {
        Button(action: choose) {
            VStack(spacing: 4) { picture().frame(maxWidth: .infinity).frame(height: high - 41); Text(name).font(.system(size: 15, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7) }
                .padding(.horizontal, 6).padding(.vertical, 9).frame(height: high).background(on ? bright : AnyShapeStyle(Color.white.opacity(0.13)), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }.buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func thing(_ what: Rack.Thing) -> some View {
        if let image = Rack.picture(what) { Image(uiImage: image).resizable().scaledToFit() } else { Image(systemName: "nosign").font(.system(size: 32, weight: .semibold)).opacity(0.5) }
    }
    private var bright: AnyShapeStyle { AnyShapeStyle(LinearGradient(colors: [.ember, .rose], startPoint: .topLeading, endPoint: .bottomTrailing)) }
    private func name(_ v: Outfit.Hat) -> String { v == .none ? "None" : v.rawValue.capitalized }
    private func name(_ v: Outfit.Glasses) -> String { switch v { case .none: return "None"; case .pixels: return "Pixel shades"; default: return v.rawValue.capitalized } }
    private func name(_ v: Outfit.Neck) -> String { switch v { case .none: return "None"; case .chain: return "Gold chain"; case .bowtie: return "Bow tie"; default: return v.rawValue.capitalized } }
    private func name(_ v: Buddy.Kind) -> String { switch v { case .plush: return "Plush"; case .pixel: return "Pixel"; case .window: return "Window"; case .driver: return "Driver" } }
}

/// Small pictures of everything on offer, drawn with the same code that dresses the character, each once.
enum Rack {
    enum Thing { case hat(Outfit.Hat), glasses(Outfit.Glasses), neck(Outfit.Neck), color(Outfit.Color), kind(Buddy.Kind, Outfit) }
    private static let done = NSCache<NSString, UIImage>()
    static func picture(_ what: Thing) -> UIImage? {
        let name = "\(what)" as NSString; if let old = done.object(forKey: name) { return old }
        let model: BuddyFigure, size: CGFloat = 120
        switch what {
        case .hat(.none), .glasses(.none), .neck(.none): return nil
        case .kind(let kind, let outfit): model = Buddy.figure(kind); model.wear(outfit)
        default: model = Mannequin(what)
        }
        let scale = UIScreen.main.scale, small = size * (model.crown > 0 ? min(1, (model.floor - 3) / (model.tall + model.crown)) : 1)
        model.lay(out: CGRect(x: 0, y: 0, width: size, height: size), size: small, home: CGPoint(x: size / 2, y: size / 2 + (model.floor - 50) / 100 * (size - small)), scale: scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = scale
        let whole = CALayer(); whole.frame = CGRect(x: 0, y: 0, width: size, height: size); whole.addSublayer(model.root)
        let area = (model as? Mannequin)?.area ?? whole.bounds
        let image = UIGraphicsImageRenderer(size: area.size, format: format).image { c in c.cgContext.translateBy(x: -area.minX, y: -area.minY); whole.render(in: c.cgContext) }
        done.setObject(image, forKey: name); return image
    }
    /// Nobody, holding up one thing.
    private final class Mannequin: BuddyFigure {
        let what: Thing
        private(set) var area = CGRect.zero
        init(_ what: Thing) { self.what = what; super.init(); wear(Outfit()) }
        override func build() {
            shade.isHidden = true; var all: [CALayer] = []
            switch what {
            case .hat(let v): all = [hat(v, 1)].compactMap { $0 }
            case .glasses(let v): all = [glasses(v, 1)].compactMap { $0 }
            case .neck(let v): let n = neck(v, 1); all = [n.around, n.front].compactMap { $0 }
            case .color(let v): var o = Outfit(); o.color = v; wear(o); let c = Creature(self, scale: 0.9, skin: .felt, legs: false, happy: false); all = [c.body, c.face]; c.face.position.y = c.body.position.y
            case .kind: break
            }
            all.forEach(pose.addSublayer)
            area = all.dropFirst().reduce(all.first?.frame ?? .zero) { $0.union($1.frame) }.offsetBy(dx: 50 * u, dy: floor * u)
        }
    }
}
