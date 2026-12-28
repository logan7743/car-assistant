import AVFoundation
import os

/// Speech to text on the phone itself, without Apple's dictation. Built only when tools/build-ears.sh has fetched the engine (sherpa-onnx).
/// A tiny detector notices when someone speaks; only then does the speech model (Parakeet, 110 million parameters) run.
#if EARS
final class Ears {
    static let rate = 16000
    private let ask = DispatchQueue(label: "ears", qos: .userInitiated)
    private let model: OpaquePointer, detector: OpaquePointer
    private var converter: AVAudioConverter?, from: AVAudioFormat?
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(Ears.rate), channels: 1, interleaved: false)!
    // Only touched on `ask`.
    private var sound = [Float](), speaking = false, decoded = 0, took = 0.3, armed = false, words: ((String, Bool) -> Void)?
    private let lock = NSLock()
    private var behind = 0
    private let log = Logger(subsystem: "local.car.assistant", category: "ears")

    /// Loading takes a few seconds, so call this away from the main thread.
    init?(folder: String) {
        let file = { (n: String) in strdup(folder + "/" + n) }
        guard ["encoder.int8.onnx", "decoder.int8.onnx", "joiner.int8.onnx", "tokens.txt", "silero_vad.int8.onnx"].allSatisfy({ access(folder + "/" + $0, R_OK) == 0 }) else { return nil }
        let cpu = strdup("cpu"), kind = strdup("nemo_transducer"), search = strdup("greedy_search")
        var c = SherpaOnnxOfflineRecognizerConfig()
        c.feat_config.sample_rate = Int32(Ears.rate); c.feat_config.feature_dim = 80
        c.model_config.transducer.encoder = UnsafePointer(file("encoder.int8.onnx")); c.model_config.transducer.decoder = UnsafePointer(file("decoder.int8.onnx"))
        c.model_config.transducer.joiner = UnsafePointer(file("joiner.int8.onnx")); c.model_config.tokens = UnsafePointer(file("tokens.txt"))
        c.model_config.num_threads = 2; c.model_config.provider = UnsafePointer(cpu); c.model_config.model_type = UnsafePointer(kind); c.decoding_method = UnsafePointer(search)
        var v = SherpaOnnxVadModelConfig()
        v.silero_vad.model = UnsafePointer(file("silero_vad.int8.onnx")); v.silero_vad.threshold = 0.25; v.silero_vad.min_silence_duration = 0.4; v.silero_vad.min_speech_duration = 0.12
        v.silero_vad.window_size = 512; v.silero_vad.max_speech_duration = 30; v.sample_rate = Int32(Ears.rate); v.num_threads = 1; v.provider = UnsafePointer(cpu)
        guard let m = SherpaOnnxCreateOfflineRecognizer(&c), let d = SherpaOnnxCreateVoiceActivityDetector(&v, 40) else { return nil }
        model = m; detector = d
    }

    /// Starts over. `words` gets everything heard since then, again and again as it grows; the flag says the speaker has paused.
    func begin(armed: Bool, _ words: @escaping (String, Bool) -> Void) {
        ask.async { self.sound = []; self.speaking = false; self.decoded = 0; self.armed = armed; self.words = words; SherpaOnnxVoiceActivityDetectorReset(self.detector) }
    }
    /// The wake word was heard: keep the whole sentence from here on.
    func arm() { ask.async { self.armed = true } }
    /// "Hey Claude" has done its job and nothing followed yet, so it needn't be part of what comes next.
    func forget() { ask.async { if !self.speaking { self.keep(0.5) } } }
    func stop() { ask.async { self.words = nil; self.sound = [] } }

    /// Called from the audio thread with whatever format the microphone has.
    func accept(_ buffer: AVAudioPCMBuffer) {
        if from != buffer.format { from = buffer.format; converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * Double(Ears.rate) / buffer.format.sampleRate) + 32) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return buffer
        }
        guard let data = out.floatChannelData?[0], out.frameLength > 0 else { return }
        let new = Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
        lock.lock(); behind += 1; lock.unlock()
        ask.async { self.take(new) }
    }
    private func take(_ new: [Float]) {
        lock.lock(); behind -= 1; let late = behind > 2; lock.unlock()
        guard words != nil else { return }
        sound += new; SherpaOnnxVoiceActivityDetectorAcceptWaveform(detector, new, Int32(new.count))
        while SherpaOnnxVoiceActivityDetectorEmpty(detector) == 0 { SherpaOnnxVoiceActivityDetectorPop(detector) }   // its own copies aren't needed
        let on = SherpaOnnxVoiceActivityDetectorDetected(detector) != 0
        if on, !speaking { speaking = true; decoded = 0 }
        guard speaking else {
            keep(armed ? 20 : 1.8); return   // a moment from before the first word, because the detector reacts late
        }
        if !on { speaking = false; hear(true); if !armed { keep(1.8) } }
        else if !late, sound.count - decoded > Int(max(0.7, took * 2) * Double(Ears.rate)) { hear(false); keep(armed ? 20 : 4) }
    }
    private func keep(_ seconds: Double) {
        let extra = sound.count - Int(seconds * Double(Ears.rate)); if extra > 0 { sound.removeFirst(extra); decoded = max(0, decoded - extra) }
    }
    private func hear(_ paused: Bool) {
        let began = CFAbsoluteTimeGetCurrent(); decoded = sound.count
        guard let stream = SherpaOnnxCreateOfflineStream(model) else { return }
        defer { SherpaOnnxDestroyOfflineStream(stream) }
        SherpaOnnxAcceptWaveformOffline(stream, Int32(Ears.rate), sound, Int32(sound.count)); SherpaOnnxDecodeOfflineStream(model, stream)
        guard let r = SherpaOnnxGetOfflineStreamResult(stream) else { return }
        let text = String(cString: r.pointee.text).trimmingCharacters(in: .whitespaces); SherpaOnnxDestroyOfflineRecognizerResult(r)
        took = CFAbsoluteTimeGetCurrent() - began
        #if DEVTOOLS
        log.notice("state ears \(paused ? "end" : "part", privacy: .public) \(Double(self.sound.count) / Double(Ears.rate), format: .fixed(precision: 1))s in \(self.took, format: .fixed(precision: 2))s: \(text, privacy: .public)")
        #endif
        guard !text.isEmpty, let words else { return }
        DispatchQueue.main.async { words(text, paused) }
    }
}
#else
final class Ears {   // the engine isn't built in: Apple's recogniser is used
    init?(folder: String) { return nil }
    func begin(armed: Bool, _ words: @escaping (String, Bool) -> Void) {}
    func arm() {}
    func forget() {}
    func stop() {}
    func accept(_ buffer: AVAudioPCMBuffer) {}
}
#endif
