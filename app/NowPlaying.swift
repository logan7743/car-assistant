import UIKit

/// Reads and controls whatever is playing in any app, through the system's private MediaRemote framework.
final class NowPlaying: ObservableObject {
    @Published var title = ""
    @Published var artist = ""
    @Published var cover: UIImage?
    @Published var playing = false
    private typealias Info = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
    private typealias Playing = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private typealias Send = @convention(c) (Int, [String: Any]?) -> Bool
    private let lib = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    private var timer: Timer?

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
        read()
    }
    private func read() {
        call("MRMediaRemoteGetNowPlayingInfo", Info.self)?(.main) { [weak self] info in
            guard let self else { return }
            let title = info["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? ""
            let art = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data
            if title != self.title || (self.cover == nil && art != nil) { self.cover = art.flatMap(UIImage.init) }
            if title != self.title { self.title = title }
            let artist = info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
            if artist != self.artist { self.artist = artist }
        }
        call("MRMediaRemoteGetNowPlayingApplicationIsPlaying", Playing.self)?(.main) { [weak self] on in
            if self?.playing != on { self?.playing = on }
        }
    }
    func toggle() { send(2) }
    func skip() { send(4) }
    func back() { send(5) }
    private func send(_ command: Int) {
        _ = call("MRMediaRemoteSendCommand", Send.self)?(command, nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.read() }
    }
}
