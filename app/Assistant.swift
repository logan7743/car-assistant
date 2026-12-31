import AVFoundation
import CoreLocation
import MapKit
import os
import Speech
import UIKit

enum CarState { case starting, waiting, listening, thinking, speaking, blocked }

/// Listens for "Hey Claude", streams the question to the brain, and plays the answer as it arrives.
final class Assistant: NSObject, ObservableObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    @Published var state = CarState.starting { didSet { feed.metering = state == .listening; if state != oldValue { settle(from: oldValue); log.notice("state \(String(describing: self.state), privacy: .public)") } } }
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
    private var questions = [Bool](), asked = "", line = [Line](), playing: Line?, paused = false, current: Ask?, spoken = false
    fileprivate typealias Line = (text: String, audio: Data?, filler: Bool)
    /// One question to Claude. It keeps running when it has to give up the screen, and its answer waits for a good moment.
    final class Ask {
        let question: String
        var label: String?   // shown in place of the words, which are only for the ears
        var away = false, done = false, dropped = false, answered = false, stream: Task<Void, Never>?
        fileprivate var kept = [Line]()
        init(_ q: String) { question = q }
    }
    /// Claude is still busy with this in the background.
    @Published private(set) var working: Ask?
    /// Finished while the driver was busy; said as soon as nothing more important is going on.
    @Published private(set) var ready = [Ask]()
    @Published private(set) var unread = [MainPhone.NewText]()
    var call: () -> MainPhone.Call = { .init() }, answerCall: () -> Void = {}, declineCall: () -> Void = {}
    /// Names of people, so the speech recogniser can hear them.
    var names = [String]()
    private var checking = false, waitingSince: Date?
    private lazy var builtIn: AVSpeechSynthesisVoice? = AVSpeechSynthesisVoice.speechVoices()
        .filter { $0.language == "en-US" }.max { $0.quality.rawValue < $1.quality.rawValue }
    private let wake = try! NSRegularExpression(
        pattern: "(?:\\b(?:hey|hay|hi|ok|okay)[ ,.]+(?:claude|cl(?!yde)[aou]\\w*|quad|cod|lord)|^\\W*(?:pay|bay|a|they)[ ,.]+(?:claude?|clawd|clod|cloud))\\b[ ,.?!:]*", options: .caseInsensitive)
    private let almost = try! NSRegularExpression(pattern: "\\b(?:hey|hay)[ ,]+(\\w+)", options: .caseInsensitive)

    func start() {
        guard !started else { return }
        started = true
        voice.delegate = self; places.delegate = self
        directions.room = { [weak self] in self?.makeRoom($0) ?? true }; directions.onCall = { [weak self] in self?.call().on ?? false }
        directions.log = { [weak self] in self?.log.notice("state nav \($0, privacy: .public)") }
        places.desiredAccuracy = kCLLocationAccuracyBestForNavigation; places.activityType = .automotiveNavigation
        places.allowsBackgroundLocationUpdates = true; places.pausesLocationUpdatesAutomatically = false; places.headingFilter = 5
        places.requestWhenInUseAuthorization(); places.startUpdatingLocation(); places.startUpdatingHeading()
        let note = NotificationCenter.default
        note.addObserver(self, selector: #selector(audioChanged), name: .AVAudioEngineConfigurationChange, object: nil)
        UIDevice.current.isBatteryMonitoringEnabled = true
        note.addObserver(self, selector: #selector(powerChanged), name: UIDevice.batteryStateDidChangeNotification, object: nil); powerChanged()
        note.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
        meter.source = { [weak self] in
            guard let self, self.state == .speaking, let p = self.player, p.isPlaying else { return nil }
            p.updateMeters(); return CGFloat(pow(10, p.averagePower(forChannel: 0) / 28))
        }
        loadEars()
        SFSpeechRecognizer.requestAuthorization { speech in
            AVAudioSession.sharedInstance().requestRecordPermission { mic in
                DispatchQueue.main.async {
                    if speech == .authorized && mic { self.idle() }
                    else { self.state = .blocked; self.answer = "Turn on the microphone and speech recognition for Car in Settings." }
                }
            }
        }
    }

    // MARK: Parked
    /// The car is off: no microphone, no GPS, and the screen may sleep. A dock that stays awake empties the battery in a few hours,
    /// and an empty phone loses its jailbreak until someone connects it to a computer.
    @Published private(set) var parked = false
    private var parking: Timer?, parkedAt = Date.distantPast
    var pretendUnplugged: Bool?   // a test is faking the charger
    private var unplugged: Bool { pretendUnplugged ?? (UIDevice.current.batteryState == .unplugged) }

    /// Called when the charger comes or goes, and when someone wakes the screen by hand.
    @objc func powerChanged() {
        DispatchQueue.main.async {
            self.parking?.invalidate()
            if self.unplugged { self.parkSoon(self.pretendUnplugged == nil ? 180 : 5) }   // long enough to stop for fuel
            else { self.unpark() }
        }
    }
    /// Leaving the dock's kiosk mode makes the app active again for a moment, which isn't someone waking it.
    func wokenByHand() { if parked, Date().timeIntervalSince(parkedAt) > 10 { unpark() }; powerChanged() }
    private func parkSoon(_ wait: Double) {
        parking = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { _ in
            guard self.unplugged, !self.parked else { return }
            // A cable that slips out on the road, a call, or an answer still coming all keep the dock awake.
            let busy = self.call().on || (self.location?.speed ?? 0) > 2 || self.working != nil || ![.waiting, .blocked].contains(self.state)
            if busy { self.parkSoon(60) } else { self.park() }
        }
    }
    private func park() {
        log.notice("state parked"); parked = true; parkedAt = Date()
        stopListening(); stopMicrophone(); try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        places.stopUpdatingLocation(); places.stopUpdatingHeading()
        Phone.dock(false) { UIApplication.shared.isIdleTimerDisabled = false }
    }
    private func unpark() {
        guard parked else { return }
        log.notice("state awake again"); parked = false; UIApplication.shared.isIdleTimerDisabled = true
        if Date().timeIntervalSince(parkedAt) > 1800 { directions.end() }
        places.startUpdatingLocation(); places.startUpdatingHeading(); Phone.dock(true); idle()
    }

    func tapTalk() {
        switch state {
        case .waiting, .blocked, .starting: beginCommand(6)
        default: stopAnswer(); offered = []; idle()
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
        DispatchQueue.main.async { self.stepAside(); self.stopMicrophone(); self.idle() }
    }

    // MARK: Listening

    private func idle() { armed = false; carried = ""; replyOnly = false; command = ""; state = .waiting; meter.target = 0; listen() }
    private func beginCommand(_ patience: Double, replyOnly only: Bool = false) {
        armed = true; replyOnly = only; carried = ""; command = ""; heardText = ""; answer = ""; state = .listening; waitForSilence(patience)
        guard only else { return listen() }
        // Claude just asked something. Let its own voice die away first, or "Want me to send it?" is heard as "send it".
        stopListening(); waitForSilence(patience); let mine = session
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if mine == self.session, self.state == .listening { self.replyFrom = Date(); self.listen(); self.waitForSilence(patience) } }
    }
    private var replyFrom = Date.distantPast
    private static func plain(_ s: String) -> String { s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ") }
    /// The last words of Claude's own question, coming back through the microphone.
    private func isEcho(_ words: String) -> Bool {
        replyOnly && Date().timeIntervalSince(replyFrom) < 1.5 && (" " + Self.plain(asked) + " ").contains(" " + Self.plain(words) + " ")
    }
    private func stopListening() {
        session += 1; betterAsked = nil; better = nil; pause?.invalidate(); refresh?.invalidate()
        feed.ears = nil; ears?.stop(); feed.request = nil; request?.endAudio(); task?.cancel(); request = nil; task = nil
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
        var mode = AVAudioSession.Mode.default, cancel = false
        #if DEVTOOLS
        mode = DevTools.mic == "chat" ? .voiceChat : DevTools.mic == "video" ? .videoRecording : DevTools.mic == "raw" ? .measurement : .default; cancel = DevTools.mic == "cancel"
        #endif
        try audio.setCategory(.playAndRecord, mode: mode, options: [.allowBluetoothA2DP, .mixWithOthers, .defaultToSpeaker])
        try audio.setActive(true)
        // A new engine after the session is active always matches the current microphone format.
        let fresh = AVAudioEngine(), input = fresh.inputNode, feed = self.feed, meter = self.meter
        // The front microphone can favour what is in front of the screen, which is the driver. The bottom one, iOS's choice, hears the car's speakers just as well.
        var aim = ["front", "cardioid"]
        #if DEVTOOLS
        if DevTools.mic.contains("-") { aim = DevTools.mic.split(separator: "-").map(String.init) }
        #endif
        if let port = audio.availableInputs?.first(where: { $0.portType == .builtInMic }), let source = port.dataSources?.first(where: { $0.dataSourceName.lowercased() == aim[0] }) {
            if let shape = source.supportedPolarPatterns?.first(where: { $0.rawValue.lowercased().contains(aim[1]) }) { try? source.setPreferredPolarPattern(shape) }
            try? port.setPreferredDataSource(source); try? audio.setPreferredInput(port)
        }
        if cancel { try input.setVoiceProcessingEnabled(true) }
        log.notice("state microphone \(mode.rawValue, privacy: .public) cancel \(cancel), in \(audio.currentRoute.inputs.map { $0.portType.rawValue + " " + ($0.selectedDataSource?.dataSourceName ?? "-") }.joined(), privacy: .public), out \(audio.currentRoute.outputs.map(\.portType.rawValue).joined(), privacy: .public)")
        guard audio.isInputAvailable, input.inputFormat(forBus: 0).sampleRate > 0 else { throw URLError(.unknown) }
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { live, _ in
            #if DEVTOOLS
            let buffer = DevTools.sound.next(for: live)
            #else
            let buffer = live
            #endif
            if let ears = feed.ears { ears.accept(buffer) } else if let request = feed.request { request.append(buffer) } else { return }
            if feed.metering { let level = buffer.loudness; DispatchQueue.main.async { meter.hear(level) } }
        }
        fresh.prepare(); try fresh.start(); engine = fresh
    }
    #if DEVTOOLS
    func saveTape(_ path: String) { ears?.save(path) }
    func saveClip(_ path: String) { ears?.clip { try? $0?.write(to: URL(fileURLWithPath: path)) } }
    func restartMicrophone() { stopListening(); stopMicrophone(); idle() }
    #endif
    private var ears: Ears?
    /// The speech model loads in the background; until then, or without it, Apple's recogniser listens.
    private func loadEars() {
        guard let folder = Bundle.main.infoDictionary?["EarsFolder"] as? String, !folder.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let new = Ears(folder: folder)
            DispatchQueue.main.async { self.ears = new; self.log.notice("state own speech model \(new != nil ? "ready" : "missing", privacy: .public)"); if new != nil, self.state == .waiting || self.state == .blocked { self.idle() } }
        }
    }
    private func listen() {
        stopListening()
        guard !parked else { return }
        if let ears {
            do { try startMicrophone() } catch { log.error("microphone: \(error.localizedDescription, privacy: .public)"); return retry() }
            let mine = session
            ears.begin(armed: armed) { text, paused in
                guard mine == self.session else { return }
                self.heard(text)
                // The model has the whole sentence once the speaker pauses, so there is less to wait for.
                if mine == self.session, paused, self.state == .listening {
                    if self.quieting { return }
                    if self.command.isEmpty { self.ears?.forget() } else { self.waitForSilence(self.unfinished ? 3.2 : Self.patient ? 1.5 : 0.8); self.hearBetter(text) }
                }
            }
            feed.ears = ears; return
        }
        // Only ever recognise speech on the phone. Otherwise iOS streams everything the microphone hears to Apple,
        // and refuses to while another app is on screen.
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            log.error("offline speech model is not ready"); heardText = ""; answer = "Getting ready to listen."; state = .blocked
            self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            return retry(after: 5)
        }
        do { try startMicrophone() } catch { log.error("microphone: \(error.localizedDescription, privacy: .public)"); return retry() }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true; r.contextualStrings = ["Hey Claude", "Claude"] + names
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
    private static let enough = try! NSRegularExpression(pattern: "\\b(stop|wait|hold on|hang on|never ?mind|shut up|be quiet|that's enough|stop talking)\\b", options: .caseInsensitive)
    private func heard(_ text: String) {
        // During an answer, only a cut-in matters. "Hey Claude" always interrupts — Claude never says it, so it's safe
        // even over its own voice; while researching in silence, a plain sentence works too. Everything else is ignored.
        if state != .listening, directions.route != nil, Self.endsRoute(text), !Self.endsRoute((playing?.text ?? "") + " " + answer) { lastHeard = Date(); return endRoute() }
        if state == .thinking || state == .speaking {
            let here = NSRange(text.startIndex..., in: text)
            if wake.firstMatch(in: text, range: here) != nil { lastHeard = Date(); return cutIn(with: text) }
            // Plain words that mean "stop talking", unless Claude is just saying them itself.
            if state == .speaking || spoken, let hit = Self.enough.firstMatch(in: text, range: here), let r = Range(hit.range, in: text) {
                let word = Self.plain(String(text[r])), own = " " + Self.plain((playing?.text ?? "") + " " + answer) + " "
                if !own.contains(" " + word + " ") {
                    lastHeard = Date(); log.notice("state told to stop: \(word, privacy: .public)")
                    if ["wait", "hold on", "hang on"].contains(word) { return cutIn(with: "") }   // they have something to add
                    stopAnswer(); offered = []; return idle()
                }
            }
            if state == .thinking, playing == nil, line.isEmpty, !spoken {
                let said = Self.plain(text), qp = current.map { Self.plain($0.question) } ?? ""
                // Once they asked for something to play, the next voice is probably that podcast or DJ, not the driver.
                let since = Date().timeIntervalSince(sentAt), plays = current.map { Self.wantsSound($0.question) } ?? false
                if said.split(separator: " ").count >= 2, !qp.contains(said), !plays || since < 2 { lastHeard = Date(); return since < 5 ? carryOn(with: text) : cutIn(with: text) }
            }
            return
        }
        lastHeard = Date()
        let all = NSRange(text.startIndex..., in: text)
        if state == .waiting, call().ringing, let last = text.lowercased().split(separator: " ").suffix(4).map(String.init).joined(separator: " ") as String?,
           last.range(of: "\\b(don't|do not|not|didn't|never)\\b", options: .regularExpression) == nil {
            // While it rings, a single word is enough.
            if last.range(of: "\\b(answer|pick up|accept)\\b", options: .regularExpression) != nil { log.notice("state call answered by voice"); answerCall(); return listen() }
            if last.range(of: "\\b(decline|reject|ignore)\\b", options: .regularExpression) != nil { log.notice("state call declined by voice"); declineCall(); return listen() }
        }
        if state == .waiting {
            guard wake.firstMatch(in: text, range: all) != nil else {
                // Which word "Claude" was mistaken for, to tune the pattern above. Nothing else said is kept.
                if let hit = almost.matches(in: text, range: all).last, let r = Range(hit.range(at: 1), in: text), missed != String(text[r]) {
                    missed = String(text[r]); log.notice("not a wake: hey \(self.missed, privacy: .public)")
                }
                return
            }
            armed = true; ears?.arm(); carried = ""; heardText = ""; answer = ""; chime = true; state = .listening; waitForSilence(6)   // a chime, since Maps may be covering this app
        }
        guard state == .listening else { return }
        if quieting { held = text; return }
        var spoken = text
        if let hit = wake.matches(in: text, range: all).last, let range = Range(hit.range, in: text) {
            spoken = String(text[range.upperBound...]); replyOnly = false
        } else if let first = command.split(separator: " ").first {
            // The whole sentence is heard again each time, and now and then "Hey Claude" comes out as other words. Go by where the request began.
            let w = text.split(separator: " ")
            if let i = w.prefix(5).firstIndex(where: { $0.caseInsensitiveCompare(first) == .orderedSame }) { spoken = String(text[w[i].startIndex...]) }
        }
        guard !spoken.isEmpty, spoken != command else { return }
        if isEcho(spoken) { log.notice("state ignored its own voice"); return }
        command = spoken; heardText = carried.isEmpty ? spoken : carried + " " + spoken; stretched = 0
        // Wait longer when the sentence clearly isn't finished, so a pause for thought doesn't cut the question off.
        waitForSilence(unfinished ? 3.8 : Self.patient ? 2.8 : 2.1)
    }
    private var stretched = 0
    /// From the settings page: some people think out loud and need longer pauses.
    static var patient: Bool { UserDefaults.standard.bool(forKey: "patient") }
    private var unfinished: Bool { Self.open(command) }
    private static func open(_ said: String) -> Bool {
        let last = said.lowercased().trimmingCharacters(in: .punctuationCharacters).split(separator: " ").last.map(String.init) ?? ""
        let open: Set = ["the", "a", "an", "to", "for", "and", "or", "in", "on", "at", "of", "with", "me", "my", "is", "are", "find", "near", "um", "uh", "like", "so", "can", "you",
                         "play", "that", "this", "some", "by", "from", "about", "i", "was", "it", "what", "how", "if", "but", "because", "which", "who", "where", "when", "any", "one", "called", "named", "something", "hey", "claude",
                         "between", "difference", "than", "into", "around", "their", "your", "our", "his", "her", "what's", "who's", "where's", "how's", "do", "does", "did", "will", "would", "could", "should", "have", "has"]
        return open.contains(last)
    }
    private func waitForSilence(_ seconds: Double) {
        pause?.invalidate()
        pause = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            // The words on screen trail the voice. While the microphone still hears someone, they aren't done.
            if Date().timeIntervalSince(self.meter.lastLoud) < 0.8, self.stretched < 8 { self.stretched += 1; self.log.notice("state still talking, waiting"); return self.waitForSilence(0.8) }
            self.finishCommand()
        }
    }

    private var better: String?, betterAsked: Date?, betterTurn = 0, betterFor = ""   // betterFor: the words on screen when it was asked
    /// The phone's own small model finds "Hey Claude" and the end of the sentence. A larger one online then hears that sentence again, because it gets names right.
    /// Only the request itself is sent, never what is said without the wake word.
    private func hearBetter(_ local: String) {
        betterTurn += 1; better = nil; betterAsked = nil
        guard !replyOnly, !call().on, let ears else { return }
        let turn = betterTurn, mine = session, called = wake.firstMatch(in: local, range: NSRange(local.startIndex..., in: local)) != nil
        betterAsked = Date(); betterFor = command
        ears.clip { sound in
            guard let sound else { return DispatchQueue.main.async { if turn == self.betterTurn { self.better = "" } } }
            Task { @MainActor in
                let reply = await Brain.post("/hear", ["audio": sound.base64EncodedString()], wait: 3).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                guard turn == self.betterTurn, mine == self.session else { return }
                var text = (reply?["text"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                if let hit = self.wake.matches(in: text, range: NSRange(text.startIndex..., in: text)).last, let r = Range(hit.range, in: text) { text = String(text[r.upperBound...]) }
                else if called { text = "" }   // it lost the wake word, so there is no telling where the request starts
                self.better = text
            }
        }
    }

    /// "No, that's fine. Do you know if ..." is a long reply, but clearly one to Claude. Its own [[ignore]] still catches talk between passengers.
    private static func forClaude(_ t: String) -> Bool {
        t.range(of: "^\\W*(yes|yeah|yep|sure|ok|okay|no|nope|nah|actually|can you|could you|will you|would you|do you|what|where|when|who|how|is there|are there|play|find|call|text|tell|show|navigate|take me)\\b", options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// After Claude asks something, only a short reply counts without the wake word. Longer talk is meant for someone else.
    private func finishCommand() {
        // The larger model's text usually arrives during the pause above. Give it a moment more, never longer.
        if let asked = betterAsked, better == nil, !command.isEmpty, command == betterFor, Date().timeIntervalSince(asked) < 1.2 {
            let mine = session
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { if mine == self.session, self.state == .listening { self.finishCommand() } }
            return
        }
        if let text = better, !text.isEmpty, !command.isEmpty, command == betterFor { log.notice("state heard online: \(text, privacy: .private), here: \(self.command, privacy: .private)"); command = text; heardText = text }
        betterAsked = nil; better = nil
        if ["claude", "hey claude"].contains(Self.plain(command)) { return beginCommand(6) }   // called by name twice: they are still about to ask
        let words = command.split(separator: " ").count
        if !offered.isEmpty {   // "Want me to read it?" is answered here, so Claude gets a whole request
            let message = offered; offered = []
            if replyOnly {
                if command.range(of: "\\b(yes|yeah|yep|yup|sure|ok|okay|read|please|go ahead)\\b", options: [.regularExpression, .caseInsensitive]) != nil, words < 8 { return readTexts(message) }
                unread.removeAll { t in message.contains { $0.handle == t.handle } }   // "no" also puts the banner away
                return idle()
            }
        }
        if words == 0 || replyOnly && words > 7 && !Self.forClaude(command) { idle() } else { send(carried.isEmpty ? command : carried.trimmingCharacters(in: .punctuationCharacters) + " " + command, reply: replyOnly) }
    }

    // MARK: Taking turns
    // Who gets the driver's attention, most important first: a ringing call, the call itself, the next turn, Claude's answer, new messages, music.
    // Nothing is lost when it has to wait: answers and messages queue up and come out one at a time.

    private var offered = [MainPhone.NewText]()
    func arrived(_ text: MainPhone.NewText) {
        unread.append(text)
        if !call().on && state == .waiting { AudioServicesPlaySystemSound(1007) }
        check(after: 2.5)   // two messages in a row are offered together
    }
    func forgetTexts() { unread = [] }

    /// A call starts ringing: stop talking and listening at once, and keep whatever Claude was doing.
    func callRings() { stepAside(); listen() }
    func callEnded() {
        if ready.isEmpty { Task { _ = await Brain.post("/music", ["do": "unhush"], wait: 5) } }   // otherwise after Claude's answer
        check(after: 1.5)
    }

    /// Puts the current question in the background without cancelling it.
    private func stepAside() {
        if let ask = current, !ask.dropped {
            ask.away = true; ask.kept = ((playing.map { [$0] } ?? []) + line).filter { !$0.filler }   // the sentence that was cut off is said again
            if ask.done { if !ask.kept.isEmpty { ready.append(ask) } } else { working = ask }
        }
        told.subtract(offered.map(\.handle))   // the offer was cut off, so it is made again later
        current = nil; offered = []; silence()
        if [.listening, .thinking, .speaking].contains(state) { idle() }
    }
    /// Says the next waiting thing if the moment is right, and otherwise looks again soon.
    private func check(after wait: Double = 0.8) {
        guard !checking else { return }
        checking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            self.checking = false
            guard !self.ready.isEmpty || !self.unread.isEmpty && !self.announced else { self.waitingSince = nil; return }
            guard self.state == .waiting, !self.call().on, !self.directions.turnSoon else { self.waitingSince = nil; return self.check() }
            // Prefer a gap in the conversation, but the radio may never leave one.
            let since = self.waitingSince ?? Date(); self.waitingSince = since
            guard Date().timeIntervalSince(self.lastHeard) > 1.5 || Date().timeIntervalSince(since) > 15 else { return self.check() }
            self.waitingSince = nil
            if !self.ready.isEmpty {
                let ask = self.ready.removeFirst(); self.stopListening(); ask.away = false; self.current = ask
                self.heardText = ask.question; self.line = ask.kept; ask.kept = []; self.state = .speaking
                AudioServicesPlaySystemSound(1113); self.next()
                self.watchForCutIn()   // an answer that comes back later must be as easy to interrupt as any other
            } else { self.offerTexts() }
        }
    }
    private var announced: Bool { unread.allSatisfy { told.contains($0.handle) } }
    private var told = Set<String>()
    private func offerTexts() {
        let new = unread.filter { !told.contains($0.handle) }; told.formUnion(new.map(\.handle))
        let words = Self.offer(new)
        Task { @MainActor in
            let audio = await Brain.post("/speak", ["text": words], wait: 4)
            guard let audio else { return }   // no good voice, no interruption: the banner is enough
            guard self.state == .waiting, !self.call().on else { self.told.subtract(new.map(\.handle)); return self.check() }
            self.offered = new; self.announce(words, audio)
        }
    }
    static func offer(_ new: [MainPhone.NewText]) -> String {
        var who = [String](); for t in new { let n = t.from.rangeOfCharacter(from: .letters) == nil ? "a number I don't know" : t.from; if !who.contains(n) { who.append(n) } }
        if new.count == 1 { return "New \(new[0].app.map { $0 + " message" } ?? "text") from \(who[0]). Want me to read it?" }
        let list = who.count > 2 ? "\(who[0]) and \(who.count - 1) others" : who.joined(separator: " and ")
        return "\(new.count) new messages, from \(list). Want me to read them?"
    }
    func readTexts(_ which: [MainPhone.NewText]) {
        unread.removeAll { t in which.contains { $0.handle == t.handle } }
        let list = which.map { "\($0.app ?? "text") from \($0.from)" }.joined(separator: "; ")
        send(which.count == 1 && which[0].app == nil ? "Read me the newest text in my inbox, from \(which[0].from), then ask if I want to reply." : "Read me my newest messages, oldest first: \(list).",
             shown: which.count == 1 ? "Read my message" : "Read my messages", label: which.count == 1 ? "Reading your message" : "Reading your messages")
    }
    /// Music on the main phone stops while anyone is talking, but a long research pause lets it play again
    /// instead of killing it for the whole wait.
    private var hushTimer: Timer?
    private func hushMusic(_ on: Bool) {
        guard !call().on else { return }
        Task { _ = await Brain.post("/music", ["do": on ? "hush" : "unhush"], wait: 5) }
    }
    /// A video or audiobook on this phone talks too. Until it is quiet, its words would be taken for the driver's, so they are thrown away
    /// and the chime comes only once the driver can speak.
    private var quieting = false, chime = false, held: String?
    private func hushThenListen() {
        let wanted = chime; chime = false
        guard !call().on else { if wanted { AudioServicesPlaySystemSound(1113) }; return }
        quieting = true; held = nil
        Task { @MainActor in
            let reply = await Brain.post("/music", ["do": "hush"], wait: 3).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let talked = reply?["paused"] as? String
            if talked != nil { try? await Task.sleep(nanoseconds: 500_000_000) }   // Bluetooth speakers lag behind
            guard self.quieting else { return }
            self.quieting = false
            guard self.state == .listening, self.armed else { return }
            if talked != nil {
                self.command = ""; self.heardText = ""; self.listen(); self.waitForSilence(6); AudioServicesPlaySystemSound(1113)
                self.log.notice("state quiet now, listening afresh")
            } else {
                if wanted { AudioServicesPlaySystemSound(1113) }
                if let text = self.held { self.heard(text) }
            }
        }
    }
    private func settle(from old: CarState) {
        hushTimer?.invalidate(); hushTimer = nil; quieting = false
        switch state {
        case .listening:
            hushThenListen()
            Task { _ = await Brain.post("/music", ["do": "stop-starting"], wait: 5) }   // a video still being opened is given up at once
        case .speaking: hushMusic(true)
        case .thinking:
            hushMusic(true)
            // Still researching after a beat? Give the music back rather than leave it dead through a slow web lookup.
            hushTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { _ in
                if self.state == .thinking { self.hushMusic(false) }
            }
        default: hushMusic(false)
        }
        if state == .waiting, !ready.isEmpty || !announced { check() }
    }
    /// While Claude is researching (and not yet speaking, so there's no echo of its own voice), keep an ear open.
    private func watchForCutIn(after wait: Double = 0.9) {   // long enough for anyone's last words to die away
        let mine = session
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard mine == self.session, [.thinking, .speaking].contains(self.state) else { return }
            self.listen()   // stays live through the whole answer, so "Hey Claude" can interrupt even while Claude speaks
        }
    }
    /// What was already sent when the driver turned out not to be finished: "what's the difference between" ... "87 and 91 gas".
    private var carried = "", sentAt = Date.distantPast
    /// They only paused. Take the question back and put both halves together. The microphone keeps running, so no word is lost.
    private func carryOn(with text: String) {
        guard let half = current?.question, current?.label == nil else { return cutIn(with: text) }
        log.notice("state driver went on talking")
        stopAnswer(); offered = []; ears?.carryOn()
        armed = true; replyOnly = false; command = ""; answer = ""; carried = half; state = .listening
        heard(text)
    }
    private static func endsRoute(_ t: String) -> Bool {
        t.range(of: "\\b(stop|cancel|end|quit|turn off)( giving me)?( the| my| this)? (navigation|navigating|directions?|route)\\b", options: [.regularExpression, .caseInsensitive]) != nil
            && t.range(of: "\\b(don't|do not|not|didn't|never|how do i|how to|how can i)( \\w+)? (stop|cancel|end|quit|turn off)\\b", options: [.regularExpression, .caseInsensitive]) == nil
    }
    /// Done right here: it has to work at once, and without the internet.
    private func endRoute() {
        log.notice("state directions ended by voice")
        stopListening(); stopAnswer(); offered = []; armed = false; carried = ""; command = ""; directions.end(); state = .thinking; answer = "Directions are off"
        watchForCutIn()
        Task { @MainActor in let sound = await Brain.post("/speak", ["text": "Directions are off."], wait: 2); if self.state == .thinking, self.current == nil { self.enqueue("Directions are off.", sound) } }
    }
    /// The driver starts talking over a slow answer: drop this question and listen to what they're adding. The brain keeps the earlier context.
    private func cutIn(with text: String) {
        log.notice("state driver cut in")
        stopAnswer(); offered = []
        armed = true; replyOnly = false; carried = ""; command = ""; answer = ""
        chime = true; state = .listening
        listen(); if !text.isEmpty { heard(text) }; if command.isEmpty { waitForSilence(6) }
    }
    /// A turn is close: Claude pauses for it and carries on afterwards. Returns NO when the driver is speaking, who shouldn't be talked over.
    private var quietUntil = Date.distantPast
    func makeRoom(_ seconds: Double) -> Bool {
        if state == .listening { return false }
        guard state == .speaking || state == .thinking else { return true }   // thinking too: an answer that arrives now waits its turn
        quietUntil = max(quietUntil, Date().addingTimeInterval(seconds)); paused = true; player?.pause(); voice.pauseSpeaking(at: .immediate)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard self.paused, Date() > self.quietUntil.addingTimeInterval(-0.1) else { return }   // a second instruction may have followed the first
            self.paused = false
            if self.voice.isPaused { self.voice.continueSpeaking() } else if self.player?.play() != true { self.next() }
        }
        return true
    }

    // MARK: Asking and answering

    private static func wantsSound(_ t: String) -> Bool { t.range(of: "\\b(play|put on|shuffle|listen(ing)? to|resume)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    /// Shown while Claude reads private messages aloud.
    var label: String? { current?.label }
    func send(_ text: String, reply: Bool = false, shown: String? = nil, label: String? = nil) {
        if directions.route != nil, shown == nil, Self.endsRoute(text), text.split(separator: " ").count < 14 { return endRoute() }
        stopListening(); stopAnswer(); offered = []
        armed = false; carried = ""; heardText = shown ?? text; answer = ""; sentAt = Date(); questions = []
        // "Playing your DJ" is worth nothing once they have asked for something else to play.
        if Self.wantsSound(text) { ready.removeAll { Self.wantsSound($0.question) } }
        let ask = Ask(shown ?? text), info = Bundle.main.infoDictionary ?? [:]; ask.label = label; current = ask; spoken = false; state = .thinking
        watchForCutIn(after: 0.1)   // they were silent for a while already, and may go on any moment
        guard let url = URL(string: (info["BrainURL"] as? String ?? "") + "/ask") else { return }
        var r = URLRequest(url: url, timeoutInterval: 100); r.httpMethod = "POST"
        r.setValue("Bearer \(info["BrainToken"] as? String ?? "")", forHTTPHeaderField: "Authorization")
        var body = ["text": text]
        if let c = location?.coordinate { body["location"] = String(format: "%.4f,%.4f", c.latitude, c.longitude) }
        if !area.isEmpty { body["area"] = area }
        if reply { body["reply"] = "1" }
        if let before = working { body["during"] = before.question }
        if directions.route != nil {
            body["trip"] = "to \(directions.name), \(Navigator.short(directions.left)) and \(Int(directions.secondsLeft / 60)) minutes left, next: \(directions.instruction) in \(Navigator.short(directions.toTurn)), spoken directions \(directions.muted ? "off" : "on")"
        }
        ask.stream = Task { @MainActor in
            do {
                if let list = await self.nearby(text) { body["nearby"] = list }
                r.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (bytes, response) = try await URLSession.shared.bytes(for: r)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                for try await raw in bytes.lines {
                    guard !ask.dropped, let event = try? JSONDecoder().decode(Event.self, from: Data(raw.utf8)) else { continue }
                    switch event.t {
                    case "say":
                        self.line.removeAll { $0.filler }   // the answer is here; "give me a few seconds" would come after it
                        ask.answered = true
                        self.enqueue(event.v, event.audio.flatMap { Data(base64Encoded: $0) }, ask)
                    case "wait": self.fill(event.v, event.audio.flatMap { Data(base64Encoded: $0) }, ask)
                    case "start": if !ask.away { self.enqueue(event.v, event.audio.flatMap { Data(base64Encoded: $0) }, ask, filler: true) }   // a book or song begins once this has been said
                    case "status": if self.current === ask, self.state == .thinking { self.answer = event.v }
                    case "replaced": ask.dropped = true; ask.kept = []
                    case "calling":   // the call is the answer: nothing about it is worth saying later
                        ask.dropped = true; ask.kept = []
                        if self.current === ask, self.state != .speaking { self.current = nil; self.idle() }
                    case "navigate": self.navigate(event.v, sorry: event.audio.flatMap { Data(base64Encoded: $0) })
                    case "ignore": if !ask.away { self.answer = ""; self.heardText = "" }
                    case "end": self.directions.end()
                    case "mute": self.directions.muted = true
                    case "unmute": self.directions.muted = false
                    case "home": Phone.open(app: "local.car.assistant")
                    case "error": throw URLError(.badServerResponse)
                    default: break
                    }
                }
            } catch { if !ask.dropped { self.enqueue("I can't reach Claude right now.", nil, ask) } }
            ask.done = true
            if self.working === ask { self.working = nil }
            if ask.away, !ask.kept.isEmpty { self.ready.append(ask); self.check() }
            if self.current === ask, self.state != .speaking || self.line.isEmpty && !self.isTalking { self.next() }
        }
        // A long job moves to the background, so the driver gets the screen, the music and "Hey Claude" back while Claude works.
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { self.release(ask) }
    }
    private func release(_ ask: Ask) {
        guard current === ask, !ask.done else { return }
        if state == .thinking && line.isEmpty && !isTalking { log.notice("state question moved to the background"); stepAside() }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.release(ask) } }
    }
    private var isTalking: Bool { paused || player?.isPlaying == true || voice.isSpeaking }
    /// The brain holds back a book or song until Claude has finished its sentence.
    private func quiet() { Task { _ = await Brain.post("/music", ["do": "quiet"], wait: 3) } }
    private func silence() { if playing != nil { quiet() }; line = []; playing = nil; paused = false; player?.delegate = nil; player?.stop(); player = nil; voice.stopSpeaking(at: .immediate) }
    private func stopAnswer() {
        if let ask = current { ask.dropped = true; ask.stream?.cancel() }
        current = nil; silence()
    }
    private func enqueue(_ text: String, _ audio: Data?, _ ask: Ask? = nil, filler: Bool = false) {
        if let ask, ask.away { return ask.kept.append((text, audio, filler)) }
        line.append((text, audio, filler)); if !isTalking { next() }
    }
    /// A line that fills the wait. It holds off for a moment and while someone is speaking, in case the driver only paused. "Still working on it" is only for someone waiting.
    private func fill(_ text: String, _ audio: Data?, _ ask: Ask) {
        guard current === ask, !ask.dropped, !ask.away, !ask.answered else { return }
        let since = Date().timeIntervalSince(sentAt)
        if since < 0.7 || since < 2.5 && Date().timeIntervalSince(meter.lastLoud) < 0.4 { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.fill(text, audio, ask) } }
        enqueue(text, audio, ask, filler: true)
    }
    private func next() {
        guard state == .thinking || state == .speaking, !paused else { return }
        playing = nil
        guard !line.isEmpty else {
            if spoken { quiet() }
            // Listen without the wake word only when Claude just asked something. Otherwise it answers talk meant for others.
            guard current?.done ?? true else { state = .thinking; answer = "Still looking it up"; return }
            player = nil; current = nil; let last = answer
            // "Want me to play it? Ringing in the new year with..." is a question too. A joke before a book starts isn't.
            if questions.suffix(2).contains(true) { let kept = offered; asked = last; beginCommand(7, replyOnly: true); offered = kept; answer = last } else { offered = []; idle() }
            return
        }
        let item = line.removeFirst(); playing = item; spoken = true
        if !item.filler { questions.append(item.text.hasSuffix("?")) }
        state = .speaking; answer = item.text
        if let audio = item.audio, let p = try? AVAudioPlayer(data: audio) {
            player = p; p.delegate = self; p.isMeteringEnabled = true
            if p.play() { return }
        }
        let words = AVSpeechUtterance(string: item.text); words.voice = builtIn; voice.speak(words)
    }
    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { if p === self.player { self.player = nil; self.next() } }   // gone at once, or it is played again after the next direction
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { DispatchQueue.main.async { self.next() } }

    // MARK: Driving

    /// "the number for the nearby Papa John's" -> "papa johns". Nil when it isn't about a place around here.
    static func place(in text: String) -> String? {
        let said = text.lowercased().replacingOccurrences(of: "’", with: "'")
        guard said.range(of: "\\b(near ?by|near me|nearest|closest|close by|around here|in the area|phone number|number (for|of|to))\\b", options: .regularExpression) != nil else { return nil }
        let small: Set = ["can", "could", "would", "will", "you", "find", "me", "get", "give", "tell", "show", "search", "look", "up", "the", "a", "an", "any", "some", "for", "of", "to", "please", "phone", "number", "what", "what's",
                          "where", "where's", "which", "who", "is", "are", "there", "other", "another", "else", "nearby", "near", "by", "here", "around", "nearest", "closest", "close", "in", "area", "that", "this", "i", "need", "want",
                          "do", "know", "have", "open", "right", "now", "and", "good", "best", "shops", "places", "place", "hey", "claude", "my", "one", "ones", "it", "call"]
        let words = said.components(separatedBy: CharacterSet(charactersIn: " ,.?!")).filter { !$0.isEmpty && !small.contains($0) }
        return words.isEmpty || words.count > 5 ? nil : words.joined(separator: " ")
    }
    /// Real places from the phone's own map, so "find gas" needs no web search.
    @MainActor private func nearby(_ text: String) async -> String? {
        let kinds = ["gas": "gas station", "fuel": "gas station", "charg": "EV charger", "coffee": "coffee", "parking": "parking", "pharmacy": "pharmacy",
                     "grocer": "grocery store", "restaurant": "restaurant", "food": "restaurant", "hotel": "hotel", "hospital": "hospital", "car wash": "car wash"]
        guard let here = location, let kind = kinds.first(where: { text.lowercased().contains($0.key) })?.value ?? Self.place(in: text) else { return nil }
        let request = MKLocalSearch.Request(); request.naturalLanguageQuery = kind; request.resultTypes = .pointOfInterest
        request.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 12000, longitudinalMeters: 12000)
        let search = MKLocalSearch(request: request)
        let limit = Task { try await Task.sleep(nanoseconds: 2_500_000_000); search.cancel() }
        defer { limit.cancel() }
        guard let found = try? await search.start() else { log.error("nearby search failed"); return nil }
        let places = found.mapItems.compactMap { item in item.placemark.location.map { (item, $0.distance(from: here)) } }.filter { $0.1 < 80_000 }.sorted { $0.1 < $1.1 }.prefix(6)   // Maps sometimes adds a shop a thousand miles away
        log.notice("nearby search found \(places.count)")
        return places.isEmpty ? nil : places.map { String(format: "%@, %@ (%.1f miles)%@", $0.0.name ?? kind, $0.0.placemark.title ?? "", $0.1 / 1609, $0.0.phoneNumber.map { ", phone " + $0 } ?? "") }.joined(separator: "\n")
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
            if self.call().on { let late = Ask("Directions"); late.done = true; late.kept = [(text, audio, false)]; self.ready.append(late); return }
            if self.state != .thinking && self.state != .speaking { self.stopListening(); self.state = .thinking; self.watchForCutIn() }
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
    private var own: Ears?
    var ears: Ears? {
        get { lock.lock(); defer { lock.unlock() }; return own }
        set { lock.lock(); own = newValue; lock.unlock() }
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
    /// When a voice was last in the microphone: clearly louder than the quietest the room has been (road noise included).
    private(set) var lastLoud = Date.distantPast
    private var floor: CGFloat = 1
    func hear(_ v: CGFloat) {
        target = v; floor = min(v, floor + 0.002)
        if v > max(0.07, floor * 2.2 + 0.03) { lastLoud = Date() }
    }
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
