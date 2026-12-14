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
        while let progress = indexProgress, !progress.complete, !progress.stopped {
            try Task.checkCancellation()
            if let pressure = indexPressure {
                indexMessage = pressure
                return
            }
            indexProgress = try await stage.advance(progress)
        }
    }

    func stopNotes() {
        guard let search, !indexStopping else { return }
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
