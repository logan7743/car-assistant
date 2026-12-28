import AVFoundation
import SwiftUI

/// Calls, new texts and music on the main phone, reported by the brain the moment they change.
final class MainPhone: ObservableObject {
    struct Call: Decodable, Equatable {
        var state = "no call", name: String?, number: String?, seconds: Int?, other: String?, other_state: String?
        var ringing: Bool { state == "incoming" || state == "waiting" }
        var who: String { [name, number].compactMap { $0 }.first { !$0.isEmpty } ?? "Unknown caller" }
        var on: Bool { state != "no call" }
    }
    struct NewText: Decodable, Equatable { let handle: String, from: String; var app: String? = nil }
    private struct Everything: Decodable { let version: Int, call: Call, texts: [NewText], names: [String], music: NowPlaying.Remote? }

    @Published private(set) var call = Call()
    @Published private(set) var began: Date?      // when the call was picked up
    @Published private(set) var working = false   // a button was pressed and the main phone hasn't reacted yet
    var heard: (NowPlaying.Remote?) -> Void = { _ in }, arrived: (NewText) -> Void = { _ in }
    var names: ([String]) -> Void = { _ in }
    var pretending = false   // a test is faking a call
    private var seen = 0, known = Set<String>(), first = true, started = false

    func start() {
        guard !started else { return }
        started = true
        Task { @MainActor in
            while true {
                guard let data = await Brain.post("/state", ["seen": seen], wait: 40), let now = try? JSONDecoder().decode(Everything.self, from: data) else {
                    seen = 0; heard(nil); if call.on { show(Call()) }
                    try? await Task.sleep(nanoseconds: 2_000_000_000); continue
                }
                seen = now.version; heard(now.music); if !pretending { show(now.call) }
                names(now.names)
                for t in now.texts where known.insert(t.handle).inserted && !first { arrived(t) }
                first = false
            }
        }
    }
    func show(_ new: Call) {
        if new.number != call.number { began = nil }
        if let s = new.seconds { if began == nil { began = Date().addingTimeInterval(-Double(s)) } } else { began = nil }
        var plain = new; plain.seconds = nil
        if !new.on { plain.name = call.name; plain.number = call.number }   // the screen fades out with the right name on it
        if plain != call { call = plain; working = false }
    }
    func answer() { press("answer") }
    func hangUp() { press("hangup") }
    func swap() { press("swap") }
    private func press(_ what: String) {
        working = true
        Task { @MainActor in _ = await Brain.post("/phone", ["do": what], wait: 10); working = false }
    }
}

enum Brain {
    static func post(_ path: String, _ body: [String: Any], wait: Double) async -> Data? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let url = URL(string: (info["BrainURL"] as? String ?? "") + path) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: wait); r.httpMethod = "POST"
        r.setValue("Bearer \(info["BrainToken"] as? String ?? "")", forHTTPHeaderField: "Authorization")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: r), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

/// Fills the screen while a call rings. Once you're talking and following directions it shrinks to a bar, so the next turn stays visible.
struct CallScreen: View {
    @EnvironmentObject var phone: MainPhone
    @EnvironmentObject var car: Assistant
    let upright: Bool
    var body: some View {
        let layout = upright ? AnyLayout(VStackLayout(spacing: 44)) : AnyLayout(HStackLayout(spacing: 50))
        ZStack {
            Color.night.ignoresSafeArea()
            RadialGradient(colors: [(phone.call.ringing ? Color.rose : .tide).opacity(0.38), .clear], center: upright ? .top : .leading, startRadius: 0, endRadius: 520).ignoresSafeArea()
            layout {
                VStack(spacing: 14) {
                    Face(name: phone.call.who, size: upright ? 132 : 104, ringing: phone.call.state != "in a call" && phone.call.state != "on hold")
                    Text(phone.call.who).font(.system(size: 42, weight: .bold, design: .rounded)).lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.center)
                    CallTime().font(.system(size: 23, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.75))
                    if phone.call.ringing { Text("Say “answer” or “decline”").font(.system(size: 17, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.55)) }
                }.frame(maxWidth: .infinity)
                VStack(spacing: 22) { HStack(spacing: 40) {
                    CallButton(icon: "phone.down.fill", label: phone.call.ringing ? "Decline" : "Hang up", color: .red, size: 104, tap: phone.hangUp)
                    if phone.call.ringing { CallButton(icon: "phone.fill", label: "Answer", color: .green, size: 104, tap: phone.answer) }
                    else if phone.call.other != nil { CallButton(icon: "arrow.left.arrow.right", label: "Switch", color: .panel, size: 104, tap: phone.swap) }
                }
                    if let other = phone.call.other {
                        Text(phone.call.ringing ? "Answering puts \(other) on hold" : "\(other) is on hold").font(.system(size: 17, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7)).multilineTextAlignment(.center)
                    }
                    Waiting()
                }.frame(maxWidth: upright ? .infinity : 290).opacity(phone.working ? 0.5 : 1)
            }.padding(24)
        }
    }
}
struct CallBar: View {
    @EnvironmentObject var phone: MainPhone
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(phone.call.who).font(.system(size: 19, weight: .semibold, design: .rounded)).lineLimit(1)
                CallTime().font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.75))
            }
            Spacer(minLength: 0)
            CallButton(icon: "phone.down.fill", label: "", color: .red, size: 58, tap: phone.hangUp).opacity(phone.working ? 0.5 : 1)
        }.card()
    }
}
private struct CallTime: View {
    @EnvironmentObject var phone: MainPhone
    var body: some View {
        if let began = phone.began, phone.call.state == "in a call" { Text(timerInterval: began...began.addingTimeInterval(86400), countsDown: false).monospacedDigit() }
        else { Text(["dialing": "Calling", "ringing": "Ringing", "incoming": "Incoming call", "waiting": "Second call waiting", "on hold": "On hold", "no call": "Call ended"][phone.call.state] ?? "On the call") }
    }
}
private struct CallButton: View {
    let icon: String, label: String, color: Color, size: CGFloat, tap: () -> Void
    var body: some View {
        Button(action: tap) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: size * 0.38, weight: .semibold)).frame(width: size, height: size).background(color, in: Circle())
                if !label.isEmpty { Text(label).font(.system(size: 18, weight: .semibold, design: .rounded)) }
            }
        }.buttonStyle(Press()).accessibilityLabel(label.isEmpty ? "Hang up" : label)
    }
}
private struct Face: View {
    let name: String, size: CGFloat, ringing: Bool
    @State private var wide = false
    private var letters: String { String(name.split(separator: " ").filter { $0.first?.isLetter == true }.prefix(2).compactMap(\.first)).uppercased() }
    var body: some View {
        ZStack {
            if ringing {
                Circle().stroke(Color.ember.opacity(wide ? 0 : 0.7), lineWidth: 3).scaleEffect(wide ? 1.5 : 1)
                    .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false), value: wide).onAppear { wide = true }
            }
            Circle().fill(LinearGradient(colors: [.ember, .rose], startPoint: .topLeading, endPoint: .bottomTrailing))
            if letters.isEmpty { Image(systemName: "person.fill").font(.system(size: size * 0.46)) }
            else { Text(letters).font(.system(size: size * 0.4, weight: .bold, design: .rounded)) }
        }.frame(width: size, height: size)
    }
}

/// One quiet line for things that wait their turn: a question Claude is still working on, a finished answer, unread messages.
struct Waiting: View {
    @EnvironmentObject var car: Assistant
    @EnvironmentObject var phone: MainPhone
    var body: some View {
        VStack(spacing: 8) {
            if let ask = car.working { pill("Working on: \(ask.question)") { ProgressView().tint(.white) } }
            if !car.ready.isEmpty { pill("Claude has your answer") { Image(systemName: "sparkles").foregroundColor(.ember) } }
            if phone.call.on, !car.unread.isEmpty { pill(car.unread.count == 1 ? "New message from \(car.unread[0].from)" : "\(car.unread.count) new messages") { Image(systemName: "message.fill").foregroundColor(.green) } }
        }
    }
    private func pill<I: View>(_ text: String, @ViewBuilder icon: () -> I) -> some View {
        HStack(spacing: 9) { icon(); Text(text).font(.system(size: 16, weight: .semibold, design: .rounded)).lineLimit(1) }
            .padding(.horizontal, 16).frame(height: 42).background(Color.panel, in: Capsule()).frame(maxWidth: 300)
    }
}

/// Who new messages are from. The words stay off the screen while driving; Claude reads them aloud.
struct TextBanner: View {
    let texts: [MainPhone.NewText], read: () -> Void, close: () -> Void
    private var people: String { var n = [String](); for t in texts where !n.contains(t.from) { n.append(t.from) }; return n.joined(separator: ", ") }
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "message.fill").font(.system(size: 24)).foregroundColor(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text(texts.count > 1 ? "\(texts.count) new messages" : texts.first?.app.map { "New \($0) message" } ?? "New text").font(.system(size: 15, weight: .medium, design: .rounded)).foregroundColor(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
                Text(people).font(.system(size: 20, weight: .semibold, design: .rounded)).lineLimit(2).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
            Button(action: read) { Text("Read").lineLimit(1).fixedSize().font(.system(size: 18, weight: .bold, design: .rounded)).padding(.horizontal, 18).frame(height: 52).background(Color.ember, in: Capsule()) }.buttonStyle(Press())
            Button(action: close) { Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).frame(width: 48, height: 52) }.buttonStyle(Press()).accessibilityLabel("Dismiss")
        }.card().background(Color.night, in: RoundedRectangle(cornerRadius: 26, style: .continuous)).frame(maxWidth: 480)
    }
}
