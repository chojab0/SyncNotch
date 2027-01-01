import Foundation
import Darwin

/// 보조 폴백: macOS 시스템 '지금 재생 중' 정보(MediaRemote 비공개 프레임워크)를 동적으로 읽는다.
/// AppleScript(Music.app)가 곡 정보를 읽지 못할 때만 사용하며, 시스템이 막아 두었으면 조용히 nil을 돌려준다.
/// (공개 API가 아니므로 실패해도 앱 동작에는 영향이 없다.)
final class MediaRemoteFallback {

    private typealias NowPlayingInfoBlock = @convention(block) (CFDictionary?) -> Void
    private typealias GetNowPlayingInfoFn = @convention(c) (DispatchQueue, @escaping NowPlayingInfoBlock) -> Void

    private static let frameworkHandle: UnsafeMutableRawPointer? = dlopen(
        "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)

    private static let getNowPlayingInfo: GetNowPlayingInfoFn? = {
        guard let handle = frameworkHandle, let symbol = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") else { return nil }
        return unsafeBitCast(symbol, to: GetNowPlayingInfoFn.self)
    }()

    /// 한 번만 이어 붙이도록 보장하는 상자 (블록과 타임아웃 중 먼저 오는 쪽이 continuation을 깨운다).
    private final class ResumeOnce {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<[String: Any]?, Never>?
        private var resumed = false

        func install(_ continuation: CheckedContinuation<[String: Any]?, Never>) {
            lock.lock()
            self.continuation = continuation
            lock.unlock()
        }

        func resume(_ value: [String: Any]?) {
            lock.lock()
            if resumed || continuation == nil {
                lock.unlock()
                return
            }
            resumed = true
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }

    static func readNowPlaying() async -> MusicSnapshot? {
        guard let getInfo = getNowPlayingInfo else { return nil }

        let box = ResumeOnce()
        let info: [String: Any]? = await withCheckedContinuation { (continuation: CheckedContinuation<[String: Any]?, Never>) in
            box.install(continuation)
            getInfo(DispatchQueue.global(qos: .utility)) { dictionary in
                box.resume(dictionary as? [String: Any])
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
                box.resume(nil)
            }
        }
        guard let info = info else { return nil }

        let title = info["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? ""
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }

        var snapshot = MusicSnapshot()
        snapshot.name = title
        snapshot.artist = info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? ""
        snapshot.album = info["kMRMediaRemoteNowPlayingInfoAlbum"] as? String ?? ""
        snapshot.duration = (info["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0
        snapshot.position = max(0, (info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0)

        let rate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 1.0
        snapshot.state = rate > 0.5 ? .playing : .paused
        return snapshot
    }
}
