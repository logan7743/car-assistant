import SwiftUI

/// Slides up over the player or the settings while Claude listens, looks something up or talks, because those pages cover the dashboard's own signs of it.
struct TalkPopup: View {
    let state: CarState, heard: String, answer: String
    var level: () -> CGFloat = { 0 }
    var stop: () -> Void = {}
    private var title: String { state == .listening ? "Listening" : state == .thinking ? "Looking into it" : "Claude" }
    private var words: String {
        if state == .listening { return heard.isEmpty ? "Go ahead, I'm all ears." : heard }
        if state == .speaking { return answer }
        return heard.isEmpty ? "One moment" : heard
    }
    var body: some View {
        HStack(spacing: 18) {
            Orb(state: state, level: level).frame(width: 74, height: 74)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundColor(.ember)
                Text(words).font(.system(size: 23, weight: .semibold, design: .rounded)).lineLimit(3).truncationMode(state == .listening ? .head : .tail).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: stop) { Image(systemName: "xmark").font(.system(size: 18, weight: .bold)).frame(width: 52, height: 52).background(.white.opacity(0.12), in: Circle()) }
                .buttonStyle(Press()).accessibilityLabel("Stop")
        }
        .padding(16).frame(maxWidth: 620)
        .background(Color(red: 0.07, green: 0.09, blue: 0.13), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(LinearGradient(colors: [.ember, .rose, .tide], startPoint: .leading, endPoint: .trailing), lineWidth: 2.5))
        .shadow(color: .black.opacity(0.6), radius: 28, y: 10).foregroundColor(.white)
    }
    /// Grows with the voice while listening, turns while thinking.
    private struct Orb: View {
        let state: CarState, level: () -> CGFloat
        var body: some View {
            TimelineView(.animation(minimumInterval: 1 / 24)) { t in
                let now = t.date.timeIntervalSinceReferenceDate, turn = Angle.degrees(now.truncatingRemainder(dividingBy: 3) * 120)
                let size = state == .thinking ? 0.78 + 0.05 * sin(now * 5) : 0.68 + 0.32 * min(1, level() * 1.6)
                ZStack {
                    Circle().fill(AngularGradient(colors: [.ember, .rose, .tide, .ember], center: .center)).blur(radius: 9).opacity(0.75)
                    Circle().fill(AngularGradient(colors: [.ember, .rose, .tide, .ember], center: .center)).padding(5)
                    Image(systemName: state == .listening ? "mic.fill" : state == .thinking ? "magnifyingglass" : "waveform").font(.system(size: 25, weight: .bold)).rotationEffect(-turn)
                }.rotationEffect(turn).scaleEffect(size)
            }
        }
    }
}
