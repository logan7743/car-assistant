import AVFoundation
import CoreLocation
import MapKit
import os
import Speech
import UIKit

enum CarState { case starting, waiting, listening, thinking, speaking, blocked }

/// Listens for "Hey Claude", streams the question to the brain, and plays the answer as it arrives.
final class Assistant: NSObject, ObservableObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published var state = CarState.starting { didSet { feed.metering = state == .listening; if state != oldValue { log.notice("state \(String(describing: self.state), privacy: .public)") } } }
    @Published var heardText = ""
    @Published var answer = ""
    let directions = Navigator()
    @Published var location: CLLocation?
    @Published var heading = 0.0
    let meter = Meter()
    private let feed = Feed(), log = Logger(subsystem: "local.car.assistant", category: "car")

    private var engine: AVAudioEngine?, player: AVAudioPlayer?
    private let voice = AVSpeechSynthesizer(), places = CLLocationManager()
    private var recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?, task: SFSpeechRecognitionTask?
    private var pause: Timer?, refresh: Timer?
    private var command = "", session = 0, armed = false, started = false, replyOnly = false, missed = "", lastHeard = Date.distantPast
    private let geocoder = CLGeocoder()
    private var area = "", areaAt: CLLocation?
    private var stream: Task<Void, Never>?, line = [(text: String, audio: Data?)](), streamDone = true, turn = 0
    private lazy var builtIn: AVSpeechSynthesisVoice? = AVSpeechSynthesisVoice.speechVoices()
        .filter { $0.language == "en-US" }.max { $0.quality.rawValue < $1.quality.rawValue }
    private let wake = try! NSRegularExpression(
        pattern: "\\b(?:(?:hey|hay|hi)[ ,]+(?:claude|claud|clod|cloud|clouds|clyde|clawed|claw|klaus|quad)|(?:okay|ok)[ ,]+claude)\\b[ ,.?!]*", options: .caseInsensitive)
    private let almost = try! NSRegularExpression(pattern: "\\b(?:hey|hay)[ ,]+(\\w+)", options: .caseInsensitive)

    func start() {
        guard !started else { return }
        started = true
        voice.delegate = self; places.delegate = self
        directions.busy = { [weak self] in [.listening, .thinking, .speaking].contains(self?.state ?? .waiting) }
        directions.log = { [weak self] in self?.log.notice("state nav \($0, privacy: .public)") }
        places.desiredAccuracy = kCLLocationAccuracyBestForNavigation; places.activityType = .automotiveNavigation
        places.allowsBackgroundLocationUpdates = true; places.pausesLocationUpdatesAutomatically = false; places.headingFilter = 5
        places.requestWhenInUseAuthorization(); places.startUpdatingLocation(); places.startUpdatingHeading()
        let note = NotificationCenter.default
        note.addObserver(self, selector: #selector(audioChanged), name: .AVAudioEngineConfigurationChange, object: nil)
        note.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
        meter.source = { [weak self] in
            guard let self, self.state == .speaking, let p = self.player, p.isPlaying else { return nil }
            p.updateMeters(); return CGFloat(pow(10, p.averagePower(forChannel: 0) / 28))
        }
        SFSpeechRecognizer.requestAuthorization { speech in
            AVAudioSession.sharedInstance().requestRecordPermission { mic in
                DispatchQueue.main.async {
                    if speech == .authorized && mic { self.idle() }
                    else { self.state = .blocked; self.answer = "Turn on the microphone and speech recognition for Car in Settings." }
                }
            }
        }
    }

    func tapTalk() {
        switch state {
        case .waiting, .blocked, .starting: beginCommand(6)
        default: stopAnswer(); idle()
        }
    }

    @objc private func audioChanged(_ note: Notification) {
        let changed = note.object as? AVAudioEngine
        DispatchQueue.main.async {
            guard let changed, changed === self.engine, !changed.isRunning else { return }
            if self.state == .waiting || self.state == .listening { self.retry() }
        }
    }
    @objc private func interrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
        DispatchQueue.main.async { self.stopAnswer(); self.stopMicrophone(); self.idle() }
    }

    // MARK: Listening

    private func idle() { armed = false; replyOnly = false; command = ""; state = .waiting; meter.target = 0; listen() }
    private func beginCommand(_ patience: Double, replyOnly only: Bool = false) {
        armed = true; replyOnly = only; command = ""; heardText = ""; answer = ""; state = .listening; listen(); waitForSilence(patience)
    }
    private func stopListening() {
        session += 1; pause?.invalidate(); refresh?.invalidate()
        feed.request = nil; request?.endAudio(); task?.cancel(); request = nil; task = nil
    }
    private func stopMicrophone() {
        if let old = engine { old.inputNode.removeTap(onBus: 0); old.stop() }
        engine = nil
    }
    /// The microphone stays on between questions. iOS won't let an app start recording while another app is on screen,
    /// so stopping it here would make "Hey Claude" go deaf behind Maps.
    private func startMicrophone() throws {
        if let engine, engine.isRunning { return }
        stopMicrophone()
        let audio = AVAudioSession.sharedInstance()
        // A2DP keeps car music in full quality; the phone's own microphone does the listening.
        try audio.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothA2DP, .mixWithOthers, .defaultToSpeaker])
        try audio.setActive(true)
        // A new engine after the session is active always matches the current microphone format.
        let fresh = AVAudioEngine(), input = fresh.inputNode, feed = self.feed, meter = self.meter
        guard audio.isInputAvailable, input.inputFormat(forBus: 0).sampleRate > 0 else { throw URLError(.unknown) }
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in
            guard let request = feed.request else { return }
            request.append(buffer)
            if feed.metering { let level = buffer.loudness; DispatchQueue.main.async { meter.target = level } }
        }
        fresh.prepare(); try fresh.start(); engine = fresh
    }
    private func listen() {
        stopListening()
        // Only ever recognise speech on the phone. Otherwise iOS streams everything the microphone hears to Apple,
        // and refuses to while another app is on screen.
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            log.error("offline speech model is not ready"); heardText = ""; answer = "Getting ready to listen."; state = .blocked
            self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            return retry(after: 5)
        }
        do { try startMicrophone() } catch { log.error("microphone: \(error.localizedDescription, privacy: .public)"); return retry() }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true; r.contextualStrings = ["Hey Claude", "Claude"]
        r.requiresOnDeviceRecognition = true
        request = r; let mine = session
        task = recognizer.recognitionTask(with: r) { result, error in
            DispatchQueue.main.async {
                guard mine == self.session else { return }
                if let result { self.heard(result.bestTranscription.formattedString) }
                if mine == self.session, error != nil || result?.isFinal == true {
                    if let e = error as NSError? { self.log.notice("recognition ended: \(e.domain, privacy: .public) \(e.code)") }
                    if self.armed && !self.command.isEmpty { self.finishCommand() } else { self.retry() }
                }
            }
        }
        feed.request = r
        renew(after: 50)
    }
    /// Recognition requests go stale after about a minute. Never swap one in the middle of someone's sentence.
    private func renew(after wait: Double) {
        refresh = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { _ in
            guard !self.armed else { return }
            if Date().timeIntervalSince(self.lastHeard) < 1.5 { self.renew(after: 1) } else { self.listen() }
        }
    }
    private func retry(after wait: Double = 0.6) {
        stopListening(); let mine = session
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            if mine == self.session && [.waiting, .listening, .blocked].contains(self.state) { self.idle() }
        }
    }
    private func heard(_ text: String) {
        lastHeard = Date()
        let all = NSRange(text.startIndex..., in: text)
        if state == .waiting {
            guard wake.firstMatch(in: text, range: all) != nil else {
                // Which word "Claude" was mistaken for, to tune the pattern above. Nothing else said is kept.
                if let hit = almost.matches(in: text, range: all).last, let r = Range(hit.range(at: 1), in: text), missed != String(text[r]) {
                    missed = String(text[r]); log.notice("not a wake: hey \(self.missed, privacy: .public)")
                }
                return
            }
            armed = true; heardText = ""; answer = ""; state = .listening; waitForSilence(6)
            AudioServicesPlaySystemSound(1113)   // a chime, since Maps may be covering this app
        }
        guard state == .listening else { return }
        var spoken = text
        if let hit = wake.matches(in: text, range: all).last, let range = Range(hit.range, in: text) {
            spoken = String(text[range.upperBound...]); replyOnly = false
        }
        guard !spoken.isEmpty, spoken != command else { return }
        command = spoken; heardText = spoken
        // Wait longer when the sentence clearly isn't finished, so a pause for thought doesn't cut the question off.
        let last = spoken.lowercased().split(separator: " ").last.map(String.init) ?? ""
        let open: Set = ["the", "a", "an", "to", "for", "and", "or", "in", "on", "at", "of", "with", "me", "my", "is", "are", "find", "near", "um", "uh", "like", "so", "can", "you"]
        waitForSilence(open.contains(last) ? 2.8 : 1.6)
    }
    private func waitForSilence(_ seconds: Double) {
        pause?.invalidate()
        pause = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            self.finishCommand()
        }
    }

    /// After Claude asks something, only a short reply counts without the wake word. Longer talk is meant for someone else.
    private func finishCommand() {
        let words = command.split(separator: " ").count
        if let message = offered {   // "Want me to read it?" is answered here, so Claude gets a whole request
            offered = nil
            if replyOnly {
                if command.range(of: "\\b(yes|yeah|yep|yup|sure|ok|okay|read|please|go ahead)\\b", options: [.regularExpression, .caseInsensitive]) != nil, words < 8 { return readText(from: message.from, app: message.app) }
                return idle()
            }
        }
        if words == 0 || replyOnly && words > 7 { idle() } else { send(command, reply: replyOnly) }
    }

    // MARK: Texts

    private var offered: (from: String, app: String?)?
    func announceText(from who: String, app: String? = nil) {
        guard state == .waiting else { return AudioServicesPlaySystemSound(1007) }   // mid-conversation: only a sound and the banner
        AudioServicesPlaySystemSound(1007)
        let words = "New \(app.map { $0 + " message" } ?? "text") from \(who.rangeOfCharacter(from: .letters) == nil ? "a number I don't know" : who). Want me to read it?"
        Task { @MainActor in
            let audio = await Brain.post("/speak", ["text": words], wait: 4)
            guard let audio, self.state == .waiting else { return }   // no good voice, no interruption: the banner is enough
            self.offered = (who, app); self.announce(words, audio)
        }
    }
    /// Someone is calling: stop talking and listening for a reply, so the ringing screen has the driver's attention.
    func quiet() { if [.listening, .thinking, .speaking].contains(state) { stopAnswer(); offered = nil; idle() } }
    func readText(from who: String, app: String? = nil) {
        send(app.map { "Read me the newest \($0) message, from \(who)." } ?? "Read me the newest text in my inbox, from \(who), then ask if I want to reply.")
    }

    // MARK: Asking and answering

    var asked: () -> Void = {}   // a question is on its way to Claude
    func send(_ text: String, reply: Bool = false) {
        stopListening(); stopAnswer(); offered = nil; asked()
        armed = false; heardText = text; answer = ""; state = .thinking; streamDone = false
        let mine = turn, info = Bundle.main.infoDictionary ?? [:]
        guard let url = URL(string: (info["BrainURL"] as? String ?? "") + "/ask") else { return }
        var r = URLRequest(url: url, timeoutInterval: 100); r.httpMethod = "POST"
        r.setValue("Bearer \(info["BrainToken"] as? String ?? "")", forHTTPHeaderField: "Authorization")
        var body = ["text": text]
        if let c = location?.coordinate { body["location"] = String(format: "%.4f,%.4f", c.latitude, c.longitude) }
        if !area.isEmpty { body["area"] = area }
        if reply { body["reply"] = "1" }
        if directions.route != nil {
            body["trip"] = "to \(directions.name), \(Navigator.short(directions.left)) and \(Int(directions.secondsLeft / 60)) minutes left, next: \(directions.instruction) in \(Navigator.short(directions.toTurn)), spoken directions \(directions.muted ? "off" : "on")"
        }
        stream = Task { @MainActor in
            do {
                if let list = await self.nearby(text) { body["nearby"] = list }
                r.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (bytes, response) = try await URLSession.shared.bytes(for: r)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                for try await raw in bytes.lines {
                    guard mine == self.turn, let event = try? JSONDecoder().decode(Event.self, from: Data(raw.utf8)) else { continue }
                    switch event.t {
                    case "say": self.enqueue(event.v, event.audio.flatMap { Data(base64Encoded: $0) })
                    case "navigate": self.navigate(event.v, sorry: event.audio.flatMap { Data(base64Encoded: $0) })
                    case "ignore": self.answer = ""; self.heardText = ""
                    case "end": self.directions.end()
                    case "mute": self.directions.muted = true
                    case "unmute": self.directions.muted = false
                    case "home": Phone.open(app: "local.car.assistant")
                    case "error": throw URLError(.badServerResponse)
                    default: break
                    }
                }
            } catch {
                guard mine == self.turn else { return }
                self.enqueue("I can't reach Claude right now.", nil)
            }
            guard mine == self.turn else { return }
            self.streamDone = true
            if self.state != .speaking || self.line.isEmpty && !self.isTalking { self.next() }
        }
    }
    private var isTalking: Bool { player?.isPlaying == true || voice.isSpeaking }
    private func stopAnswer() {
        turn += 1; stream?.cancel(); stream = nil; line = []; streamDone = true
        player?.delegate = nil; player?.stop(); player = nil; voice.stopSpeaking(at: .immediate)
    }
    private func enqueue(_ text: String, _ audio: Data?) { line.append((text, audio)); if !isTalking { next() } }
    private func next() {
        guard state == .thinking || state == .speaking else { return }
        guard !line.isEmpty else {
            // Listen without the wake word only when Claude just asked something. Otherwise it answers talk meant for others.
            guard streamDone else { state = .thinking; return }
            player = nil; let last = answer
            if last.hasSuffix("?") { beginCommand(7, replyOnly: true); answer = last } else { idle() }
            return
        }
        let item = line.removeFirst()
        state = .speaking; answer = item.text
        if let audio = item.audio, let p = try? AVAudioPlayer(data: audio) {
            player = p; p.delegate = self; p.isMeteringEnabled = true
            if p.play() { return }
        }
        let words = AVSpeechUtterance(string: item.text); words.voice = builtIn; voice.speak(words)
    }
    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { if p === self.player { self.next() } }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { DispatchQueue.main.async { self.next() } }

    // MARK: Driving

    /// Real places from the phone's own map, so "find gas" needs no web search.
    @MainActor private func nearby(_ text: String) async -> String? {
        let kinds = ["gas": "gas station", "fuel": "gas station", "charg": "EV charger", "coffee": "coffee", "parking": "parking", "pharmacy": "pharmacy",
                     "grocer": "grocery store", "restaurant": "restaurant", "food": "restaurant", "hotel": "hotel", "hospital": "hospital", "car wash": "car wash"]
        guard let here = location, let kind = kinds.first(where: { text.lowercased().contains($0.key) })?.value else { return nil }
        let request = MKLocalSearch.Request(); request.naturalLanguageQuery = kind; request.resultTypes = .pointOfInterest
        request.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 12000, longitudinalMeters: 12000)
        let search = MKLocalSearch(request: request)
        let limit = Task { try await Task.sleep(nanoseconds: 2_500_000_000); search.cancel() }
        defer { limit.cancel() }
        guard let found = try? await search.start() else { log.error("nearby search failed"); return nil }
        let places = found.mapItems.compactMap { item in item.placemark.location.map { (item, $0.distance(from: here)) } }.sorted { $0.1 < $1.1 }.prefix(6)
        log.notice("nearby search found \(places.count)")
        return places.isEmpty ? nil : places.map { String(format: "%@, %@ (%.1f miles)", $0.0.name ?? kind, $0.0.placemark.title ?? "", $0.1 / 1609) }.joined(separator: "\n")
    }
    /// Finds the place and starts directions on this screen.
    private func navigate(_ place: String, sorry: Data?) {
        let search = MKLocalSearch.Request(); search.naturalLanguageQuery = place
        if let here = location { search.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 50000, longitudinalMeters: 50000) }
        MKLocalSearch(request: search).start { found, error in
            guard let item = found?.mapItems.first else {
                self.log.error("no place found: \(error?.localizedDescription ?? "empty", privacy: .public)")
                return self.announce("Sorry, I couldn't find that on the map.", sorry)
            }
            self.directions.go(to: item, name: item.name ?? place, from: self.location) { why in
                self.log.error("no route: \(why, privacy: .public)"); self.announce("Sorry, I couldn't get directions there.", nil)
            }
        }
    }
    private func announce(_ text: String, _ audio: Data?) {
        DispatchQueue.main.async {
            if self.state != .thinking && self.state != .speaking { self.stopListening(); self.state = .thinking }
            self.enqueue(text, audio)
        }
    }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let new = l.last else { return }
        #if DEVTOOLS
        if DevTools.pretending && m === places { return }
        #endif
        directions.update(new)
        // Skip GPS jitter while parked: every published change redraws the screen.
        if let old = location, new.distance(from: old) < 3, abs(max(0, new.speed) - max(0, old.speed)) < 0.4 { return }
        location = new
        if areaAt.map({ new.distance(from: $0) > 1500 }) ?? true, !geocoder.isGeocoding {
            geocoder.reverseGeocodeLocation(new) { found, _ in   // web searches need a town, not coordinates
                guard let p = found?.first else { return }
                self.areaAt = new; self.area = [p.locality, p.administrativeArea, p.postalCode].compactMap { $0 }.joined(separator: ", ")
            }
        }
        if new.speed > 2, new.course >= 0 { heading = new.course }
    }
    func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        if (location?.speed ?? 0) <= 2, h.headingAccuracy >= 0, abs(h.trueHeading - heading) > 4 { heading = h.trueHeading }
    }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}

    private struct Event: Decodable { let t: String; let v: String; let audio: String? }
}

/// Hands microphone sound to whichever recognition request is current, from the audio thread.
private final class Feed {
    private let lock = NSLock()
    private var current: SFSpeechAudioBufferRecognitionRequest?, meters = false
    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return current }
        set { lock.lock(); current = newValue; lock.unlock() }
    }
    var metering: Bool {
        get { lock.lock(); defer { lock.unlock() }; return meters }
        set { lock.lock(); meters = newValue; lock.unlock() }
    }
}

/// Smoothed loudness for the glow, read only while the glow is moving.
final class Meter {
    var target: CGFloat = 0, source: (() -> CGFloat?)?
    private var level: CGFloat = 0
    func next() -> CGFloat {
        let v = min(1, max(0, source?() ?? target)); level += (v - level) * (v > level ? 0.45 : 0.12); return level
    }
}

/// Opens apps even when this one is in the background, which needs the jailbreak and the entitlements in car.entitlements.
enum Phone {
    /// iOS's own kiosk mode: no home gesture, no Control Center, no notifications. Works once tools/dockmode has allowed this app.
    static func dock(_ on: Bool, then next: @escaping () -> Void = {}) {
        let log = Logger(subsystem: "local.car.assistant", category: "car"), enabled = UIAccessibility.isGuidedAccessEnabled
        log.notice("state dock wanted \(on), was \(enabled)")
        if on && enabled { return next() }
        var finished = false
        let finish = { (how: String) in DispatchQueue.main.async {
            guard !finished else { return }
            finished = true; log.notice("state dock \(on): \(how, privacy: .public), now \(UIAccessibility.isGuidedAccessEnabled)"); next()
        } }
        UIAccessibility.requestGuidedAccessSession(enabled: on) { finish($0 ? "done" : "refused") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish("no reply") }   // never leave directions waiting
    }
    private static var workspace: NSObject? {
        (NSClassFromString("LSApplicationWorkspace") as? NSObject.Type)?.perform(NSSelectorFromString("defaultWorkspace"))?.takeUnretainedValue() as? NSObject
    }
    static func open(app id: String) { _ = workspace?.perform(NSSelectorFromString("openApplicationWithBundleID:"), with: id) }
    static func open(url: String) {
        guard let url = URL(string: url) else { return }
        _ = workspace?.perform(NSSelectorFromString("openSensitiveURL:withOptions:"), with: url, with: nil)
    }
}

private extension AVAudioPCMBuffer {
    var loudness: CGFloat {
        guard let data = floatChannelData?[0], frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(frameLength) { sum += data[i] * data[i] }
        return CGFloat(min(1, sqrt(sum / Float(frameLength)) * 9))
    }
}
