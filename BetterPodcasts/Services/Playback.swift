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

    private let services: AppServices
    private let player: AVPlayer
    private let session = AVAudioSession.sharedInstance()
    private var show: Podcast?
    private var localURL: URL?
    private var itemID: UUID?
    private weak var observedItem: AVPlayerItem?
    private var completed = false
    private var resumeAfterInterruption = false
    private var lastSave = Date.distantPast
    private var pendingSeek: UUID?
    let artworkCache: ArtworkCache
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
        artworkCache = ArtworkCache(services: services)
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

    enum StartResult {
        case started
        case cancelled
        case missing
        case failed(String)
    }

    private struct Attempt {
        let id: UUID
        let episode: Episode
        let show: Podcast
        let localURL: URL?
        let from: Double
        let previous: AVPlayerItem?
        let wasPlaying: Bool
        var armed = false
    }

    private var attempt: Attempt?
    var startingID: String? { attempt?.episode.id }
    var onStart: ((UUID, StartResult) -> Void)?
    var onPlay: ((Episode) -> Void)?

    @discardableResult
    func start(_ episode: Episode, show: Podcast, localURL: URL?, from: Double,
               autoplay: Bool = true, id: UUID = UUID()) -> Bool {
        cancelStart()
        let length = episode.duration.isFinite ? max(0, episode.duration) : 0
        let offset = from.isFinite && (length == 0 || from < length) ? max(0, from) : 0
        guard autoplay else {
            // Restoring on launch is metadata-only, even for a verified download.
            artworkTask?.cancel()
            artwork = nil
            unload()
            self.episode = episode
            self.show = show
            self.localURL = localURL
            duration = length
            position = offset
            completed = false
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return true
        }

        let source = availableFile(localURL)
        guard source != nil || services.policy.allowsNetwork else {
            onStart?(id, .missing)
            return false
        }
        var url = source ?? episode.audioURL
        do {
            #if DEBUG
            if let fixtures = services.fixtures, source == nil {
                url = try fixtures.audio(from: url, for: .playerItem)
            }
            #endif
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            reportFailure(id, error.localizedDescription)
            return false
        }

        // Keep the current metadata and the old item until the candidate actually plays.
        attempt = Attempt(id: id, episode: episode, show: show, localURL: source, from: offset,
                          previous: player.currentItem, wasPlaying: isPlaying)
        resumeAfterInterruption = false
        unload()
        isBuffering = true
        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .timeDomain
        observe(item, id: id)
        player.replaceCurrentItem(with: item)
        return true
    }

    private func availableFile(_ url: URL?) -> URL? {
        guard let url, url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func reportFailure(_ id: UUID, _ reason: String) {
        if let onStart { onStart(id, .failed(reason)) }
        else { onError?(reason) }
    }

    func cancelStart() {
        if let attempt {
            rollback(attempt)
            onStart?(attempt.id, .cancelled)
        }
    }

    private func rollback(_ pending: Attempt) {
        attempt = nil
        unload()
        let canRestore = localURL == nil ? services.policy.allowsNetwork : availableFile(localURL) != nil
        if let previous = pending.previous, canRestore {
            observe(previous, id: UUID())
            player.replaceCurrentItem(with: previous)
            isPlaying = pending.wasPlaying
            if isPlaying { player.rate = rate }
        }
        if !isPlaying { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
        updateNowPlaying()
    }

    private func confirmStart() {
        guard let pending = attempt, pending.armed, pendingSeek == nil,
              let item = currentItem(matching: pending.id), item.status == .readyToPlay,
              player.timeControlStatus == .playing else { return }
        if let old = episode, pending.wasPlaying, !completed {
            onProgress?(old, position, duration)
        }
        attempt = nil
        episode = pending.episode
        show = pending.show
        localURL = pending.localURL
        duration = item.duration.seconds.isFinite ? item.duration.seconds : pending.episode.duration
        position = pending.from
        completed = false
        isPlaying = true
        lastSave = .now
        artworkTask?.cancel()
        artwork = nil
        loadArtwork(pending.show, episodeID: pending.episode.id)
        onStart?(pending.id, .started)
    }

    func stopRemoteWork() {
        // NetworkPolicy cancels the shared fetch. A local cover can still finish.
        if let attempt, attempt.localURL == nil {
            player.currentItem?.asset.cancelLoading()
            cancelStart()
        }
        guard localURL == nil, episode != nil else { return }
        if let attempt {
            attempt.previous?.asset.cancelLoading()
        } else {
            tick()
            pause()
            player.currentItem?.asset.cancelLoading()
            unload()
        }
    }

    func clear() {
        pause()
        unload()
        episode = nil
        show = nil
        artworkTask?.cancel()
        artwork = nil
        setSleepTimer(minutes: nil)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func toggle() {
        if isPlaying || attempt != nil { pause() } else { play() }
    }

    // Remote play, toggling and interruption recovery use the same fresh lookup as a tap.
    func play() {
        guard let episode, let show, !isPlaying, attempt == nil else { return }
        if let onPlay { onPlay(episode) }
        else { start(episode, show: show, localURL: localURL, from: completed ? 0 : position) }
    }

    func pause() {
        resumeAfterInterruption = false
        cancelStart()
        stopPlaying()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopPlaying() {
        player.pause()
        if isPlaying { saveProgress() }
        isPlaying = false
        updateNowPlaying()
    }

    func skip(_ seconds: Double) {
        seek(to: position + seconds)
    }

    func seek(to seconds: Double) {
        guard attempt == nil, episode != nil, seconds.isFinite else { return }
        position = max(0, duration > 0 ? min(seconds, duration) : seconds)
        if player.currentItem?.status == .readyToPlay { applyPosition(position) }
        saveProgress()
        updateNowPlaying()
    }

    private func applyPosition(_ seconds: Double) {
        let id = UUID()
        pendingSeek = id
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.pendingSeek == id else { return }
                self.pendingSeek = nil
                if self.attempt != nil {
                    guard finished else {
                        self.fail("The player couldn’t resume at your saved position.")
                        return
                    }
                    self.armStart()
                }
                self.updateNowPlaying()
            }
        }
    }

    private func armStart() {
        attempt?.armed = true
        player.rate = rate
        updateNowPlaying()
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
              let itemID, let item = currentItem(matching: itemID) else { return }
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
        guard let episode, attempt == nil, !completed else { return }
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
        itemID = nil
        isPlaying = false
        isBuffering = false
    }

    private func currentItem(matching id: UUID) -> AVPlayerItem? {
        guard itemID == id, player.currentItem === observedItem else { return nil }
        return player.currentItem
    }

    private func observe(_ item: AVPlayerItem, id: UUID) {
        itemID = id
        observedItem = item
        status = item.observe(\.status, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let item = self.currentItem(matching: id) else { return }
                if item.status == .failed {
                    self.fail(item.error?.localizedDescription)
                } else if item.status == .readyToPlay, let pending = self.attempt,
                          !pending.armed, self.pendingSeek == nil {
                    if pending.from > 0 { self.applyPosition(pending.from) }
                    else { self.armStart() }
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
        if attempt != nil {
            fail("The audio ended before playback could begin.")
            return
        }
        guard !completed, let episode else { return }
        completed = true
        position = duration > 0 ? duration : position
        isPlaying = false
        updateNowPlaying()
        onFinished?(episode)
        if !isPlaying, attempt == nil { try? session.setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private func fail(_ reason: String?) {
        guard player.currentItem != nil else { return }
        let message = reason ?? "This episode could not be played. Please try again."
        if let attempt {
            rollback(attempt)
            reportFailure(attempt.id, message)
        } else {
            pause()
            unload()
            onError?(message)
        }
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
                        self.cancelStart()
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
                        guard let self, self.isPlaying || self.attempt != nil || self.resumeAfterInterruption else { return }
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
                guard let self, self.episode != nil || self.attempt != nil else { return }
                action(self, position)
            }
            return .success
        }
        remoteTargets.append((command, token))
    }

    private func loadArtwork(_ show: Podcast, episodeID: String) {
        artworkTask = Task { [weak self, artworkCache] in
            let cover = await artworkCache.image(for: show)
            guard !Task.isCancelled, let self, self.episode?.id == episodeID, self.show == show,
                  let image = cover ?? UIImage(systemName: "headphones") else { return }
            self.artwork = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
            self.updateNowPlaying()
        }
    }

    private func updateNowPlaying() {
        confirmStart()
        guard attempt == nil else { return }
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
