import UIKit

/// Shows and controls what the main phone is playing in any app (through the brain, over Bluetooth),
/// or, when that has nothing, whatever plays on this phone (through the private MediaRemote framework).
final class NowPlaying: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var cover: UIImage?
    @Published var playing = false
    private typealias Info = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
    private typealias Playing = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private typealias Send = @convention(c) (Int, [String: Any]?) -> Bool
    private let lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    private var timer: Timer?, link: Timer?, remote = false
    private struct Phone: Decodable { let title: String?, artist: String?, state: String?, app: String? }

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
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.read() }   // in case one is missed
        link = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.ask("status") }
        read(); ask("status")
    }
    private func ask(_ what: String) {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let url = URL(string: (info["BrainURL"] as? String ?? "") + "/music") else { return }
        var r = URLRequest(url: url, timeoutInterval: 6); r.httpMethod = "POST"; r.httpBody = try? JSONEncoder().encode(["do": what])
        r.setValue("Bearer \(info["BrainToken"] as? String ?? "")", forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: r) { data, _, _ in
            let now = data.flatMap { try? JSONDecoder().decode(Phone.self, from: $0) }
            DispatchQueue.main.async { self.show(now) }
        }.resume()
    }
    private func show(_ now: Phone?) {
        guard let now, let title = now.title, !title.isEmpty else {
            if remote { remote = false; self.title = ""; artist = ""; playing = false; read() }
            return
        }
        remote = true
        if title != self.title { self.title = title; cover = nil }
        let by = [now.artist, now.app].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        if by != artist { artist = by }
        if (now.state == "playing") != playing { playing = now.state == "playing" }
    }
    private func read() {
        guard !remote else { return }
        call("MRMediaRemoteGetNowPlayingInfo", Info.self)?(.main) { [weak self] info in
            guard let self, !self.remote else { return }
            let title = info["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? ""
            let art = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data
            if title != self.title || (self.cover == nil && art != nil) { self.cover = art.flatMap(UIImage.init) }
            if title != self.title { self.title = title }
            let artist = info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
            if artist != self.artist { self.artist = artist }
        }
        call("MRMediaRemoteGetNowPlayingApplicationIsPlaying", Playing.self)?(.main) { [weak self] on in
            if let self, !self.remote, self.playing != on { self.playing = on }
        }
    }
    func toggle() { if remote { ask(playing ? "pause" : "play") } else { send(2) } }
    func skip() { if remote { ask("next") } else { send(4) } }
    func back() { if remote { ask("previous") } else { send(5) } }
    private func send(_ command: Int) {
        _ = call("MRMediaRemoteSendCommand", Send.self)?(command, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.read() }
    }
}
