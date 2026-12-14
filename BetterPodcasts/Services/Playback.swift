import AVFoundation
import MediaPlayer
import Observation
import UIKit

@MainActor @Observable
final class Playback {
    private(set) var episode: Episode?
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var position = 0.0
    private(set) var duration = 0.0
    private(set) var rate: Float = 1
    private(set) var sleepUntil: Date?

    var onProgress: ((Episode, Double, Double) -> Void)?
    var onFinished: ((Episode) -> Void)?
    var onError: ((String) -> Void)?
    var onNext: (() -> Void)?
    var onMissing: ((Episode) -> Void)?
    var resolveLocal: ((Episode) -> URL?)?

    private let services: AppServices
    private let player: AVPlayer
    private let session = AVAudioSession.sharedInstance()
    private var show: Podcast?
    private var localURL: URL?
    private var streaming = false
    private var completed = false
    private var resumeAfterInterruption = false
    private var lastSave = Date.distantPast
    private var pendingSeek: UUID?
    private var artwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var clock: Any?
    private var timing: NSKeyValueObservation?
    private var status: NSKeyValueObservation?
    private var sessionObservers: [NSObjectProtocol] = []
    private var itemObservers: [NSObjectProtocol] = []
    private var remoteTargets: [(MPRemoteCommand, Any)] = []

    init(player: AVPlayer = AVPlayer(), services: AppServices = .current) {
        self.services = services
        self.player = player
        #if DEBUG
        if services.databaseURL != nil { player.isMuted = true }
        #endif
        observeAudioSession()
        configureCommands()
        timing = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
        clock = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    isolated deinit {
        if let clock { player.removeTimeObserver(clock) }
        for token in sessionObservers + itemObservers { NotificationCenter.default.removeObserver(token) }
        for (command, target) in remoteTargets { command.removeTarget(target) }
        artworkTask?.cancel()
        sleepTask?.cancel()
    }

    @discardableResult
    func start(_ episode: Episode, show: Podcast, localURL: URL?, from: Double, autoplay: Bool = true) -> Bool {
        if autoplay, !services.policy.allowsNetwork, availableFile(localURL) == nil {
            onMissing?(episode)
            return false
        }
        saveProgress()
        unload()
        self.episode = episode
        self.show = show
        self.localURL = localURL
        duration = episode.duration.isFinite ? max(0, episode.duration) : 0
        position = from.isFinite && (duration == 0 || from < duration) ? max(0, from) : 0
        completed = false
        resumeAfterInterruption = false
        artworkTask?.cancel()
        artwork = nil
        // Restoring a paused player on launch should not start a network request.
        if autoplay {
            play()
        } else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
        return true
    }

    private func availableFile(_ url: URL?) -> URL? {
        guard let url, url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func stopRemoteWork() {
        artworkTask?.cancel()
        guard streaming else { return }
        tick()
        pause()
        player.currentItem?.asset.cancelLoading()
        unload()
    }

    func clear() {
        pause()
        unload()
        episode = nil
        show = nil
        artworkTask?.cancel()
        setSleepTimer(minutes: nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    // Shared by remote Play, a toggle, an interruption ending and an explicit start.
    func play() {
        guard let episode, let show, !isPlaying else { return }
        if let resolveLocal { localURL = resolveLocal(episode) }
        let source = availableFile(localURL)
        if !services.policy.allowsNetwork {
            if streaming { stopRemoteWork() }
            guard source != nil else {
                onMissing?(episode)
                return
            }
        }
        do {
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            onError?(error.localizedDescription)
            return
        }

        isPlaying = true
        resumeAfterInterruption = false
        if completed { seek(to: 0) }
        if player.currentItem == nil {
            var url = source ?? episode.audioURL
            #if DEBUG
            if let fixtures = services.fixtures, !url.isFileURL {
                do { url = try fixtures.audio(from: url, for: .playerItem) }
                catch {
                    pause()
                    onError?(error.localizedDescription)
                    return
                }
            }
            #endif
            // A fixture stream also uses a file URL after transport substitution.
            streaming = source == nil
            let item = AVPlayerItem(url: url)
            item.audioTimePitchAlgorithm = .timeDomain
            observe(item)
            player.replaceCurrentItem(with: item)
            loadArtwork(show.artwork)
        } else if player.currentItem?.status == .readyToPlay {
            player.rate = rate
        }
        updateNowPlaying()
    }

    func pause() {
        resumeAfterInterruption = false
        stopPlaying()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopPlaying() {
        player.pause()
        isPlaying = false
        saveProgress()
        updateNowPlaying()
    }

    func skip(_ seconds: Double) {
        seek(to: position + seconds)
    }

    func seek(to seconds: Double) {
        guard episode != nil, seconds.isFinite else { return }
        position = max(0, duration > 0 ? min(seconds, duration) : seconds)
        completed = false
        if player.currentItem?.status == .readyToPlay { applyPosition() }
        saveProgress()
        updateNowPlaying()
    }

    private func applyPosition() {
        // A previous seek's completion may arrive after another skip or a track change.
        let id = UUID()
        pendingSeek = id
        player.seek(to: CMTime(seconds: position, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.pendingSeek == id else { return }
                self.pendingSeek = nil
                self.updateNowPlaying()
            }
        }
    }

    func setRate(_ value: Float) {
        guard value.isFinite else { return }
        rate = min(3, max(0.5, value))
        if isPlaying, player.currentItem?.status == .readyToPlay { player.rate = rate }
        updateNowPlaying()
    }

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepUntil = nil
        guard let minutes, minutes > 0 else { return }
        let seconds = Double(minutes) * 60
        sleepUntil = Date.now.addingTimeInterval(seconds)
        sleepTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.sleepUntil = nil
            self?.pause()
        }
    }

    private func tick() {
        // A new item's first zero tick can arrive before the resume seek.
        guard isPlaying, pendingSeek == nil, player.timeControlStatus == .playing,
              let item = player.currentItem else { return }
        let time = item.currentTime().seconds
        if time.isFinite { position = max(0, time) }
        let length = item.duration.seconds
        if length.isFinite, length > 0, length != duration {
            duration = length
            updateNowPlaying()
        }
        if Date.now.timeIntervalSince(lastSave) >= 10 { saveProgress() }
    }

    private func saveProgress() {
        guard let episode, !completed else { return }
        lastSave = .now
        onProgress?(episode, position, duration)
    }

    private func unload() {
        status = nil
        for token in itemObservers { NotificationCenter.default.removeObserver(token) }
        itemObservers.removeAll()
        pendingSeek = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        streaming = false
        isPlaying = false
        isBuffering = false
    }

    private func currentItem(matching id: ObjectIdentifier) -> AVPlayerItem? {
        guard let item = player.currentItem, ObjectIdentifier(item) == id else { return nil }
        return item
    }

    private func observe(_ item: AVPlayerItem) {
        let id = ObjectIdentifier(item)
        status = item.observe(\.status, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let item = self.currentItem(matching: id) else { return }
                if item.status == .failed {
                    self.fail(item.error?.localizedDescription)
                } else if item.status == .readyToPlay {
                    if self.position > 0 { self.applyPosition() }
                    if self.isPlaying { self.player.rate = self.rate }
                    self.updateNowPlaying()
                }
            }
        }
        let center = NotificationCenter.default
        itemObservers = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                               object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.currentItem(matching: id) != nil else { return }
                    self.finish()
                }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                               object: item, queue: .main) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                MainActor.assumeIsolated {
                    guard let self, self.currentItem(matching: id) != nil else { return }
                    self.fail(error?.localizedDescription)
                }
            }
        ]
    }

    private func finish() {
        guard !completed, let episode else { return }
        completed = true
        position = duration > 0 ? duration : position
        isPlaying = false
        updateNowPlaying()
        onFinished?(episode)
        if !isPlaying { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private func fail(_ reason: String?) {
        guard player.currentItem != nil else { return }
        pause()
        unload()
        onError?(reason ?? "This episode could not be played. Please try again.")
    }

    private func observeAudioSession() {
        let center = NotificationCenter.default
        sessionObservers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification,
                               object: session, queue: .main) { [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if type == AVAudioSession.InterruptionType.began.rawValue {
                        guard self.isPlaying else { return }
                        self.resumeAfterInterruption = true
                        self.stopPlaying()
                    } else if self.resumeAfterInterruption {
                        self.resumeAfterInterruption = false
                        if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                            self.play()
                        }
                    }
                }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification,
                               object: session, queue: .main) { [weak self] note in
                let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    MainActor.assumeIsolated {
                        guard let self, self.isPlaying || self.resumeAfterInterruption else { return }
                        self.pause()
                    }
                }
            }
        ]
    }

    private func configureCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.preferredIntervals = [30]
        register(center.playCommand) { playback, _ in playback.play() }
        register(center.pauseCommand) { playback, _ in playback.pause() }
        register(center.togglePlayPauseCommand) { playback, _ in playback.toggle() }
        register(center.skipBackwardCommand) { playback, _ in playback.skip(-15) }
        register(center.skipForwardCommand) { playback, _ in playback.skip(30) }
        register(center.nextTrackCommand) { playback, _ in playback.onNext?() }
        register(center.changePlaybackPositionCommand) { playback, position in
            if let position { playback.seek(to: position) }
        }
    }

    private func register(_ command: MPRemoteCommand,
                          action: @escaping @MainActor @Sendable (Playback, Double?) -> Void) {
        let token = command.addTarget { @Sendable [weak self] event in
            let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
            Task { @MainActor in
                guard let self, self.episode != nil else { return }
                action(self, position)
            }
            return .success
        }
        remoteTargets.append((command, token))
    }

    private func loadArtwork(_ url: URL) {
        guard services.policy.allowsNetwork else { return }
        artworkTask = Task { [weak self, services] in
            guard let data = try? await services.artworkData(from: url), !Task.isCancelled,
                  let image = UIImage(data: data), let self else { return }
            self.artwork = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
            self.updateNowPlaying()
        }
    }

    private func updateNowPlaying() {
        isBuffering = isPlaying && player.timeControlStatus != .playing
        guard let episode, let show, player.currentItem != nil else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: episode.title,
            MPMediaItemPropertyArtist: show.title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying && !isBuffering ? rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        info[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
