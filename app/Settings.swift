import AVFoundation
import SwiftUI

/// What the driver can choose. The brain keeps the voice, because it makes the speech; how long to wait for the driver is this app's business.
struct SettingsPage: View {
    var close: () -> Void, dress: () -> Void
    private struct Choice: Decodable, Identifiable { let id, name: String }
    private struct Choices: Decodable { var voice, pace, humor: String, quips: Bool, voices: [Choice], paces, humors: [String] }
    private struct Awake: Decodable {
        var charging: Bool, wifi: String, bluetooth: [String], awake: Bool, reason: String
        var knownWifi: [String], pairedBluetooth: [String], bluetoothOn: Bool
        var policy: Policy
        struct Policy: Decodable { var charging: Bool, wifi: [String], bluetooth: [String] }
    }
    @State private var now: Choices?
    @State private var awake: Awake?
    @State private var showWifi = false
    @State private var showBluetooth = false
    @State private var failed = false
    @State private var trying: String?   // the voice being played
    @State private var player: AVAudioPlayer?
    @AppStorage("patient") private var patient = false
    private static let sample = "Hey, it's me. Traffic looks fine, the music is good, and I have opinions about your snack choices."

    var body: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: [.ember.opacity(0.28), .night, .night], startPoint: .topLeading, endPoint: .bottomTrailing).background(Color.night).ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    Text("Settings").font(.system(size: 36, weight: .bold, design: .rounded)).frame(height: 52)
                    Button(action: dress) {
                        HStack(spacing: 14) {
                            Image(systemName: "tshirt.fill").font(.system(size: 22, weight: .bold)).frame(width: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Wardrobe").font(.system(size: 20, weight: .semibold, design: .rounded))
                                Text("Hats, glasses, colors and which buddy rides along").font(.system(size: 15, weight: .medium, design: .rounded)).opacity(0.75).lineLimit(2)
                            }
                            Spacer(minLength: 0); Image(systemName: "chevron.right").font(.system(size: 17, weight: .bold)).opacity(0.6)
                        }.padding(.horizontal, 14).frame(minHeight: 72).background(fill(false), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }.buttonStyle(Press())
                    if let now {
                        part("Voice", "Tap one to hear it. It's used from the next answer on.") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], spacing: 10) { ForEach(now.voices) { row($0, chosen: $0.id == now.voice) } }
                        }
                        part("Talking speed") { pick(now.paces, now.pace, { $0.capitalized }) { change(["pace": $0]); hear(now.voice, $0) } }
                        part("Humor", now.humor == "r" ? "R swears and roasts you. Switch it off when kids or your boss ride along." : nil) {
                            pick(now.humors, now.humor, { ["pg": "PG", "pg13": "PG-13", "r": "R"][$0] ?? $0 }) { change(["humor": $0]) }
                        }
                        part("While it looks things up") { pick([true, false], now.quips, { $0 ? "Chat a little" : "Stay quiet" }) { change(["quips": $0]) } }
                    } else {
                        Text(failed ? "The assistant isn't answering. Close this page and try again in a moment." : "One moment").font(.system(size: 20, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7))
                    }
                    part("When you pause", "Choose Patient if it cuts you off while you think.") { pick([false, true], patient, { $0 ? "Patient" : "Quick" }) { patient = $0 } }
                    if let a = awake {
                        part("Staying awake", (a.awake ? "Awake now — " : "Will sleep soon — ") + a.reason + ". Keep the phone on, and its connection up, whenever any of these is on.") {
                            flag("On the charger", a.policy.charging) { setAwake(["charging": !a.policy.charging]) }
                        }
                        part("Wi-Fi networks", "Stay awake on these. Your home network keeps it up off the car's hotspot.") {
                            VStack(spacing: 10) {
                                ForEach(a.policy.wifi, id: \.self) { net in
                                    flag(net + (net == a.wifi ? "  · connected" : ""), true) { setAwake(["removeWifi": net]) }
                                }
                                let others = a.knownWifi.filter { !a.policy.wifi.contains($0) }
                                if !others.isEmpty {
                                    expander(showWifi ? "Done" : "Add a network", showWifi) { showWifi.toggle() }
                                    if showWifi {
                                        ForEach(others, id: \.self) { net in
                                            flag(net + (net == a.wifi ? "  · connected" : ""), false) { setAwake(["addWifi": net]) }
                                        }
                                    }
                                }
                            }
                        }
                        part("Bluetooth devices", a.bluetoothOn ? "Stay awake while connected to these, like your car." : "Turn Bluetooth on to pick a device. Ones you've chosen are kept.") {
                            VStack(spacing: 10) {
                                ForEach(a.policy.bluetooth, id: \.self) { dev in
                                    flag(dev + (a.bluetooth.contains(dev) ? "  · connected" : ""), true) { setAwake(["removeBluetooth": dev]) }
                                }
                                let others = uniq(a.bluetooth, a.pairedBluetooth).filter { !a.policy.bluetooth.contains($0) }
                                if !others.isEmpty {
                                    expander(showBluetooth ? "Done" : "Add a device", showBluetooth) { showBluetooth.toggle() }
                                    if showBluetooth {
                                        ForEach(others, id: \.self) { dev in
                                            flag(dev + (a.bluetooth.contains(dev) ? "  · connected" : ""), false) { setAwake(["addBluetooth": dev]) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: 760, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 20).frame(maxWidth: .infinity)
            }
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 20, weight: .bold)).frame(width: 52, height: 52).background(.ultraThinMaterial, in: Circle()) }
                .buttonStyle(Press()).padding(20).accessibilityLabel("Close settings")
        }
        .foregroundColor(.white).task { await load([:]); await loadAwake(); if now == nil { failed = true } }
        .onDisappear { player?.stop() }
    }
    /// A tappable on/off row for the stay-awake conditions. Tapping a lit one turns it off again.
    private func flag(_ title: String, _ on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20, weight: .bold)).frame(width: 26)
                Text(title).font(.system(size: 18, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 58).background(fill(on), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.buttonStyle(Press()).accessibilityAddTraits(on ? .isSelected : [])
    }
    /// Ordered, de-duplicated union of several name lists (current first, then remembered, then already chosen).
    private func uniq(_ lists: [String]...) -> [String] {
        var seen = Set<String>(), out = [String]()
        for list in lists { for s in list where !s.isEmpty && seen.insert(s).inserted { out.append(s) } }
        return out
    }
    /// A row that reveals or hides the list of networks to add.
    private func expander(_ title: String, _ open: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                Image(systemName: open ? "chevron.up" : "plus").font(.system(size: 18, weight: .bold)).frame(width: 26)
                Text(title).font(.system(size: 18, weight: .semibold, design: .rounded))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 54).background(fill(false), in: RoundedRectangle(cornerRadius: 18, style: .continuous)).opacity(0.85)
        }.buttonStyle(Press())
    }
    private func setAwake(_ change: [String: Any]) { Task { await loadAwake(change) } }
    @MainActor private func loadAwake(_ change: [String: Any] = [:]) async {
        guard let data = await Brain.post("/awake", change, wait: 6), let a = try? JSONDecoder().decode(Awake.self, from: data) else { return }
        awake = a
    }
    private func part<V: View>(_ title: String, _ note: String? = nil, @ViewBuilder _ what: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 22, weight: .semibold, design: .rounded))
            if let note { Text(note).font(.system(size: 16, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true) }
            what()
        }
    }
    private func row(_ v: Choice, chosen: Bool) -> some View {
        let words = v.name.components(separatedBy: ", ")
        return Button { change(["voice": v.id]); hear(v.id, now?.pace ?? "normal") } label: {
            HStack(spacing: 12) {
                Image(systemName: trying == v.id ? "speaker.wave.2.fill" : chosen ? "checkmark" : "play.fill").font(.system(size: 17, weight: .bold)).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(words[0]).font(.system(size: 20, weight: .semibold, design: .rounded))
                    if words.count > 1 { Text(words[1].prefix(1).capitalized + words[1].dropFirst()).font(.system(size: 15, weight: .medium, design: .rounded)).opacity(0.75) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 66).background(fill(chosen), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }.buttonStyle(Press()).accessibilityAddTraits(chosen ? .isSelected : [])
    }
    private func pick<T: Hashable>(_ all: [T], _ one: T, _ name: @escaping (T) -> String, _ choose: @escaping (T) -> Void) -> some View {
        HStack(spacing: 10) {
            ForEach(all, id: \.self) { v in
                Button { choose(v) } label: {
                    Text(name(v)).font(.system(size: 18, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 56)
                        .background(fill(v == one), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(Press()).accessibilityAddTraits(v == one ? .isSelected : [])
            }
        }
    }
    private func fill(_ on: Bool) -> AnyShapeStyle { on ? AnyShapeStyle(LinearGradient(colors: [.ember, .rose], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color.panel) }

    private func change(_ what: [String: Any]) { Task { await load(what) } }
    @MainActor private func load(_ what: [String: Any]) async {
        guard let data = await Brain.post("/settings", what, wait: 5), let new = try? JSONDecoder().decode(Choices.self, from: data) else { return }
        now = new
    }
    /// Says the sample in that voice. Only the last one tapped is heard.
    private func hear(_ voice: String, _ pace: String) {
        player?.stop(); trying = voice
        Task { @MainActor in
            let sound = await Brain.post("/speak", ["text": Self.sample, "voice": voice, "pace": pace], wait: 9)
            guard trying == voice else { return }
            guard let sound, let p = try? AVAudioPlayer(data: sound) else { trying = nil; return }
            player = p; p.play()
            try? await Task.sleep(nanoseconds: UInt64(p.duration * 1e9))
            if player === p { trying = nil }
        }
    }
}

struct Gear: View {
    var open: () -> Void
    var body: some View {
        Button(action: open) { Image(systemName: "gearshape.fill").font(.system(size: 21, weight: .semibold)).frame(width: 52, height: 52).background(Color.panel, in: Circle()) }
            .buttonStyle(Press()).accessibilityLabel("Settings")
    }
}
