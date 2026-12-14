import AVFoundation
import Speech

enum SpeechAssets: Equatable, Sendable {
    case unsupported, missing(String), installed(String)
}

struct SpeechSpan: Sendable {
    let text: String
    let range: Range<Int>
    let isFinal: Bool
}

protocol SpeechProvider: Sendable {
    func assets(for locale: Locale) async -> SpeechAssets
    func install(locale: Locale) async throws
    func transcribe(_ url: URL, locale: Locale, fromMS: Int,
                    receive: @Sendable (SpeechSpan) async throws -> Void) async throws
}

@available(iOS 26, *)
struct DeviceSpeech: SpeechProvider {
    private func module(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                          attributeOptions: [.audioTimeRange])
    }

    func assets(for locale: Locale) async -> SpeechAssets {
        guard SpeechTranscriber.isAvailable,
              let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return .unsupported }
        switch await AssetInventory.status(forModules: [module(supported)]) {
        case .installed: return .installed(supported.identifier)
        case .supported, .downloading: return .missing(supported.identifier)
        default: return .unsupported
        }
    }

    func install(locale: Locale) async throws {
        guard case .missing(let id) = await assets(for: locale) else { return }
        try Task.checkCancellation()
        guard let request = try await AssetInventory.assetInstallationRequest(
            supporting: [module(Locale(identifier: id))]) else { return }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await request.downloadAndInstall()
        } onCancel: {
            request.progress.cancel()
        }
    }

    @concurrent
    func transcribe(_ url: URL, locale: Locale, fromMS: Int,
                    receive: @Sendable (SpeechSpan) async throws -> Void) async throws {
        guard url.isFileURL else { throw URLError(.unsupportedURL) }
        let transcriber = module(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: url)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [transcriber], considering: file.processingFormat)
        else { throw URLError(.cannotDecodeContentData) }
        let input = try Input(file: file, format: format, fromMS: fromMS)
        let stream = AsyncThrowingStream(unfolding: { try await input.next() })
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await analyzer.start(inputSequence: stream)
            async let finish: Void = analyzer.finalizeAndFinishThroughEndOfInput()
            do {
                for try await result in transcriber.results {
                    try Task.checkCancellation()
                    let start = result.range.start.seconds * 1000
                    let end = result.range.end.seconds * 1000
                    guard start >= 0, end > start, end < Double(Int.max) else { continue }
                    try await receive(SpeechSpan(text: String(result.text.characters),
                                                 range: Int(start)..<Int(end), isFinal: result.isFinal))
                }
                try await finish
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    // Pull bounded PCM buffers on demand. Use the original file time on the
    // first buffer after a seek so resumed results keep absolute timestamps.
    actor Input {
        private let file: AVAudioFile
        private let converter: AVAudioConverter
        private var time: CMTime

        init(file: AVAudioFile, format: AVAudioFormat, fromMS: Int) throws {
            guard let converter = AVAudioConverter(from: file.processingFormat, to: format)
            else { throw URLError(.cannotDecodeContentData) }
            self.file = file
            self.converter = converter
            let rate = file.processingFormat.sampleRate
            guard rate > 0, rate < Double(Int32.max), fromMS >= 0,
                  Double(fromMS) <= Double(file.length) / rate * 1000 else { throw URLError(.cannotOpenFile) }
            let frame = AVAudioFramePosition(Double(fromMS) * rate / 1000)
            file.framePosition = frame
            guard file.framePosition == frame else { throw URLError(.cannotOpenFile) }
            time = CMTime(value: frame, timescale: CMTimeScale(rate))
        }

        func next() throws -> AnalyzerInput? {
            try Task.checkCancellation()
            guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: 8192)
            else { throw URLError(.cannotDecodeContentData) }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { [file] frames, state in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames),
                      (try? file.read(into: buffer)) != nil, buffer.frameLength > 0 else {
                    state.pointee = .endOfStream
                    return nil
                }
                state.pointee = .haveData
                return buffer
            }
            if let error { throw error }
            guard status != .error else { throw URLError(.cannotDecodeContentData) }
            if output.frameLength == 0 {
                guard file.framePosition >= file.length else { throw URLError(.cannotDecodeContentData) }
                return nil
            }
            let input = AnalyzerInput(buffer: output, bufferStartTime: time)
            time = time + CMTime(value: Int64(output.frameLength), timescale: CMTimeScale(output.format.sampleRate))
            return input
        }
    }
}
