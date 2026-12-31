import UIKit

/// Shows and controls what the main phone is playing in any app (through the brain, over Bluetooth),
/// or, when that has nothing, whatever plays on this phone (through the private MediaRemote framework).
final class NowPlaying: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var cover: UIImage?
    @Published var playing = false
    /// YouTube's small window lies over the top left of the screen. iOS draws it, so the screens here leave that corner free.
    @Published private(set) var film = false
    @Published private(set) var notchLeft = false   // sideways, the window starts 16 points further in on that side
    static let window = CGSize(width: 259, height: 146)
    /// Where the track stood when last told, and how long it is; 0 when the app playing it doesn't say.
    @Published var duration = 0.0
    @Published var elapsed = 0.0
    private var rate = 1.0, stamp = Date()
    func position(at now: Date) -> Double { min(duration, max(0, elapsed + (playing ? now.timeIntervalSince(stamp) * (rate > 0 ? rate : 1) : 0))) }
    /// YouTube tells iOS nothing about its video, so the brain says which one it started, and the time is counted here while it plays.
    private struct Video: Equatable { let title: String, cover: String, length: Double, at: Double, since: Double }
    private var video: Video?
    private struct Count: Codable { var since: Double, ran: Double, from: Date? }   // kept on disk, so restarting this app loses no time
    private var count = UserDefaults.standard.data(forKey: "videoCount").flatMap { try? JSONDecoder().decode(Count.self, from: $0) } {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(count), forKey: "videoCount") }
    }
    private func run(_ on: Bool) {
        guard var c = count, on != (c.from != nil) else { return }
        if let from = c.from { c.ran += Date().timeIntervalSince(from); c.from = nil } else { c.from = Date() }
        count = c
    }
    private func countVideo(_ v: Video) {
        if count?.since != v.since { count = Count(since: v.since, ran: v.at, from: Date(timeIntervalSince1970: v.since)) }
        run(playing); duration = v.length; elapsed = count?.ran ?? 0; rate = 1; stamp = count?.from ?? Date()
    }
    private typealias Info = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
    private typealias Playing = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private typealias Send = @convention(c) (Int, [String: Any]?) -> Bool
    private let lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    private var timer: Timer?, remote = false
    struct Remote: Decodable { let title: String?, artist: String?, state: String?, app: String?, cover: String?, videoTitle: String?, videoCover: String?, videoLength: Double?, videoAt: Double?, videoSince: Double? }
    private var coverURL = ""

    private func call<T>(_ name: String, _ type: T.Type) -> T? {
        guard let lib, let f = dlsym(lib, name) else { return nil }
        return unsafeBitCast(f, to: type)
    }
    func start() {
        guard timer == nil else { return }
        call("MRMediaRemoteRegisterForNowPlayingNotifications", (@convention(c) (DispatchQueue) -> Void).self)?(.main)
        for name in ["InfoDidChange", "ApplicationIsPlayingDidChange", "ApplicationDidChange"] {
            NotificationCenter.default.addObserver(forName: .init("kMRMediaRemoteNowPlaying\(name)Notification"), object: nil, queue: .main) { [weak self] _ in self?.read() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.read(); self?.tellHeld() }   // in case one is missed
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.tellHeld() }   // once the screen has finished turning
        }
        read()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.tellHeld() }
    }
    private func ask(_ what: String) {   // the change itself arrives through heard()
        Task { @MainActor in _ = await Brain.post("/music", ["do": what], wait: 12) }
    }
    func heard(_ now: Remote?) { show(now) }
    private func show(_ now: Remote?) {
        if film != (now?.videoTitle != nil) { film = now?.videoTitle != nil }
        guard let now, let title = now.title, !title.isEmpty else {
            let seen = now?.videoTitle.map { Video(title: $0, cover: now?.videoCover ?? "", length: now?.videoLength ?? 0, at: now?.videoAt ?? 0, since: now?.videoSince ?? 0) }
            let changed = seen != video; video = seen
            if seen == nil { run(false) }
            if remote { remote = false; self.title = ""; artist = ""; playing = false; read() } else if changed { read() }
            return
        }
        remote = true; duration = 0; run(false)
        if title != self.title { self.title = title; cover = nil; coverURL = "" }
        if let link = now.cover { picture(link) }   // the brain looks the picture up on Spotify
        let by = [now.artist, now.app].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        if by != artist { artist = by }
        if (now.state == "playing") != playing { playing = now.state == "playing" }
    }
    private func picture(_ link: String) {
        guard link != coverURL, let url = URL(string: link) else { return }
        coverURL = link
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let image = data.flatMap(UIImage.init) else { return }
            DispatchQueue.main.async { if self?.coverURL == link { self?.cover = image } }
        }.resume()
    }
    /// Tells the brain which way the phone lies, because YouTube's small window sits somewhere else each way.
    private var held = ""
    private func tellHeld() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let way = scene.interfaceOrientation == .landscapeRight ? "right" : scene.interfaceOrientation == .landscapeLeft ? "left" : "up"
        if notchLeft != (way == "right") { notchLeft = way == "right" }
        guard way != held else { return }
        held = way
        Task { @MainActor in if await Brain.post("/music", ["do": "held:" + way], wait: 5) == nil { self.held = "" } }
    }
    private func read() {
        guard !remote else { return }
        call("MRMediaRemoteGetNowPlayingInfo", Info.self)?(.main) { [weak self] info in
            guard let self, !self.remote else { return }
            var title = info["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? ""
            var artist = info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
            let art = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data
            let video = title.isEmpty ? self.video : nil
            if let video { title = video.title; artist = "YouTube" }
            if title != self.title { self.coverURL = "" }
            if title != self.title || (self.cover == nil && art != nil) { self.cover = art.flatMap(UIImage.init) }
            if art == nil, let video, !video.cover.isEmpty { self.picture(video.cover) }
            if title != self.title { self.title = title }
            if artist != self.artist { self.artist = artist }
            self.duration = info["kMRMediaRemoteNowPlayingInfoDuration"] as? Double ?? 0
            self.elapsed = info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? Double ?? 0
            self.rate = info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double ?? 1
            self.stamp = info["kMRMediaRemoteNowPlayingInfoTimestamp"] as? Date ?? Date()
            if let video { self.countVideo(video) }
        }
        call("MRMediaRemoteGetNowPlayingApplicationIsPlaying", Playing.self)?(.main) { [weak self] on in
            guard let self, !self.remote else { return }
            if self.playing != on { self.playing = on; if let video = self.video, self.artist == "YouTube" { self.countVideo(video) } }
        }
    }
    func toggle() { if remote { ask(playing ? "pause" : "play") } else { mine(playing ? "pause" : "play", 2) } }
    func skip() { if remote { ask("next") } else { mine("next", 4) } }
    func back() { if remote { ask("previous") } else { mine("previous", 5) } }
    /// Music on this phone. The brain goes first, because Spotify behind another app ignores the media keys but obeys its own remote control.
    private func mine(_ what: String, _ key: Int) {
        Task { @MainActor in
            if await Brain.post("/music", ["do": "mine:" + what], wait: 8) == nil { _ = call("MRMediaRemoteSendCommand", Send.self)?(key, nil) }
            for wait in [0.5, 1.5] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.read() } }
        }
    }
}
