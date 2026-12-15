import BackgroundTasks
import Foundation

extension AppModel {
    private static let notesIdentifier = "com.johnymontana.BetterPodcasts.notes"

    static func registerNotes() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: notesIdentifier, using: .main) { task in
            let work = Task { @MainActor in
                let app = DownloadAppDelegate.model
                await app.load()
                if !Task.isCancelled, app.indexProgress?.stopped == false, app.indexProgress?.complete == false,
                   let job = app.prepareNotes() {
                    await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
                }
                task.setTaskCompleted(success: !Task.isCancelled && app.indexProgress?.complete == true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    // A denied grant leaves exactly the same resume point for the next launch.
    private func scheduleNotes(_ needed: Bool) {
        guard AppServices.current.databaseURL == nil else { return }
        if !needed {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.notesIdentifier)
        } else {
            let request = BGProcessingTaskRequest(identifier: Self.notesIdentifier)
            request.requiresNetworkConnectivity = false
            try? BGTaskScheduler.shared.submit(request)
        }
    }

    static func indexPause(playing: Bool, lowPower: Bool, thermal: ProcessInfo.ThermalState) -> String? {
        if playing { return "Paused during playback." }
        if lowPower { return "Paused in Low Power Mode." }
        if thermal == .serious || thermal == .critical { return "Paused until this device cools down." }
        return nil
    }

    private var indexPressure: String? {
        Self.indexPause(playing: player.isPlaying || player.isBuffering,
                        lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                        thermal: ProcessInfo.processInfo.thermalState)
    }

    func preparePassages(selected: [String]) async {
        guard let search, let transcripts else { return }
        do {
            try await IndexJob(store: search.store).indexTranscripts(transcripts, selected: selected) {
                await self.indexPressure != nil
            }
        } catch is CancellationError {
            return
        } catch {
            indexMessage = "Couldn’t index saved transcripts. Check storage and prepare again."
        }
    }

    // A new request uses the same trip preview as audio. Resume retains its
    // saved selection even if the listener opens a different playlist.
    @discardableResult
    func prepareNotes(for selected: [Episode]? = nil) -> Task<Void, Never>? {
        guard let search, indexWork == nil else { return nil }
        speechID = nil
        let job = IndexJob(store: search.store, embeddings: embeddings)
        indexMessage = nil
        let work = Task {
            defer { if !indexStopping { indexWork = nil } }
            do {
                await preparePassages(selected: selected?.map(\.id) ?? [])
                try Task.checkCancellation()
                if let selected {
                    let verified = verifiedEpisodes.map(\.id)
                    let manual = verified.filter { downloads.manifest[$0]?.pins.contains(.manual) == true }
                    let pinned = verified.filter { downloads.manifest[$0]?.pins.isEmpty == false }
                    indexProgress = try await job.start(selected: selected.map(\.id), manual: manual, pinned: pinned)
                } else {
                    indexProgress = try await job.resume()
                }
                scheduleNotes(true)
                try await runIndex(job)
                if indexProgress?.complete == true { scheduleNotes(false) }
            } catch is CancellationError {
                indexMessage = "Paused. Resume to continue."
            } catch is IndexJob.ChangedSource {
                scheduleNotes(false)
                indexProgress = nil
                indexMessage = "The notes changed. Prepare again to use the latest listings."
            } catch {
                indexMessage = "Couldn’t prepare notes. Check storage and try again."
            }
        }
        indexWork = work
        return work
    }

    func runIndex(_ stage: any IndexStage) async throws {
        while let progress = transcribing ? speechProgress : indexProgress, !progress.complete, !progress.stopped {
            try Task.checkCancellation()
            if let pressure = indexPressure {
                if transcribing { speechMessage = pressure } else { indexMessage = pressure }
                return
            }
            let next = try await stage.advance(progress)
            if transcribing { speechProgress = next } else { indexProgress = next }
        }
    }

    func stopNotes() {
        guard let search, !indexStopping, !transcribing else { return }
        speechID = nil
        indexStopping = true
        let work = indexWork
        work?.cancel()
        indexWork = Task {
            await work?.value
            scheduleNotes(false)
            do {
                try await IndexJob(store: search.store).stop()
                indexProgress?.stopped = true
                indexMessage = "Stopped. Resume when you’re ready."
            } catch {
                indexMessage = "Couldn’t save your stop request. Try again."
            }
            indexStopping = false
            indexWork = nil
        }
    }
}

extension AppModel {
    func installSpeech(_ locale: String) async throws {
        guard let speech else { return }
        try await policy.request { try await speech.install(locale: Locale(identifier: locale)) }
    }

    @discardableResult
    func transcribe(_ episode: Episode) -> Task<Void, Never>? {
        guard indexWork == nil, let speech, let transcripts,
              let media = downloads.verifiedMedia(for: episode), media.url.isFileURL else { return nil }
        speechID = episode.id
        speechMessage = nil
        speechProgress = nil
        let work = Task {
            defer { indexWork = nil }
            do {
                guard case .installed(let locale) = await speech.assets(for: .current) else {
                    speechMessage = "Speech is unavailable. Check the language in Offline."
                    return
                }
                guard try await transcripts.source(for: episode.id) == nil else { return }
                // Atomic draft replacement and publication can each overlap the prior draft.
                if let free = await capacity(), free < 2 * Transcript.byteLimit {
                    speechMessage = "Free some storage, then try transcription again."
                    return
                }
                let draft = try await transcripts.speechDraft(episode.id, audio: media.revision, locale: locale)
                let seconds = await AudioFiles.duration(of: media.url) ?? 0
                let duration = seconds > 0 && seconds < Double(Int.max / 1000) ? Int(seconds * 1000) : 0
                speechProgress = IndexProgress(revision: media.revision, stage: .speech, attempts: 1,
                                               cursor: draft.boundary, total: duration, stopped: false, vectorTotal: nil)
                let job = SpeechJob(episode: episode, url: media.url, speech: speech,
                                    repository: transcripts, draft: draft) { boundary in
                    guard self.downloads.verifiedMedia(for: episode)?.revision == media.revision else {
                        throw IndexJob.ChangedSource()
                    }
                    if let pressure = self.indexPressure {
                        self.speechMessage = pressure
                        throw CancellationError()
                    }
                    self.speechProgress?.cursor = boundary
                }
                try await runIndex(job)
                if speechProgress?.complete == true {
                    await preparePassages(selected: [episode.id])
                    transcriptRevision += 1
                }
            } catch is IndexJob.ChangedSource {
                speechMessage = "The download changed. Check the audio and try again."
            } catch {
                if speechMessage == nil {
                    speechMessage = Task.isCancelled || error is CancellationError
                        ? "Transcription paused. Continue when you’re ready."
                        : "Couldn’t transcribe this recording. Check the language and free space, then try again."
                }
            }
        }
        indexWork = work
        return work
    }

    func cancelSpeech() {
        if transcribing { indexWork?.cancel() }
    }
}
