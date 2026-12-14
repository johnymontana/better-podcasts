import SwiftUI

struct PlayerScreen: View {
    @Environment(Demo.self) private var demo
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scrub: Double?
    @State private var route = "This device"
    @State private var unavailable = false

    private var episode: Episode { demo.current }
    private var progress: Double { scrub ?? demo.progress[episode.id, default: 0] }
    private var duration: Double { Double(max(1, episode.minutes * 60)) }

    var body: some View {
        NavigationStack {
            GeometryReader { frame in
                let edge = min(345, frame.size.width * 0.73,
                               max(145, min(frame.size.height * 0.422, frame.size.height - 403)))
                ScrollView {
                    VStack(spacing: 0) {
                        Cover(episode: episode, size: edge)
                            .shadow(color: .black.opacity(0.16), radius: 16, y: 10)
                            .scaleEffect(demo.playing || reduceMotion ? 1 : 0.94)
                            .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.18), value: demo.playing)
                            .accessibilityHidden(true)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 12)
                            .padding(.bottom, 24)
                            .background { TideBackdrop() }
                        VStack(spacing: 0) {
                            heading
                            timeline.padding(.top, 16)
                            transport.padding(.vertical, 18)
                            footer
                            if demo.sleep != "Off" {
                                Label(demo.sleep, systemImage: "moon.fill")
                                    .font(.caption.bold()).foregroundStyle(Color.lagoon)
                                    .padding(.top, 12)
                            }
                        }
                        .frame(maxWidth: 470)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 22)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(Color.sand.ignoresSafeArea())
            .navigationTitle("Now Playing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close player", systemImage: "chevron.down") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) { EpisodeMenu(episode: episode) }
            }
            .demoDestinations()
            .onChange(of: episode.id) { scrub = nil }
            .alert("Audio unavailable offline", isPresented: $unavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your place is saved. Download this episode when you reconnect or choose a download in Up Next.")
            }
        }
        .tint(.lagoon)
        .presentationDragIndicator(.visible)
    }

    private var heading: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title)
                    .font(.beach(.title))
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                NavigationLink(value: ShowLink(name: episode.show)) {
                    HStack(spacing: 5) {
                        Text(episode.show).font(.body.weight(.medium))
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Color.lagoon)
                .frame(minHeight: 44)
                .accessibilityLabel("View \(episode.show)")
            }
            Spacer(minLength: 0)
            let saved = demo.saved.contains(episode.id)
            Button { demo.toggleSave(episode) } label: {
                Image(systemName: saved ? "bookmark.fill" : "bookmark")
                    .font(.title3.weight(.medium))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(Color.lagoon)
                    .background(Color.seaGlass, in: Circle())
            }
            .accessibilityLabel(saved ? "Remove from saved episodes" : "Save episode")
        }
    }

    private var timeline: some View {
        VStack(spacing: 4) {
            TideScrubber(fraction: progress, duration: duration, scrubbing: scrub != nil, playing: demo.playing) { position, committed in
                if committed {
                    demo.seek(position)
                    scrub = nil
                } else {
                    scrub = position
                }
            }
            HStack {
                Text(coastTime(Int(duration * progress)))
                Spacer()
                Text("−" + coastTime(Int(duration * (1 - progress))))
            }
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(Color.mutedInk)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var transport: some View {
        if typeSize >= .xxLarge {
            primaryControls
            HStack {
                speed
                Spacer()
                timer
            }
        } else {
            HStack(spacing: 6) {
                speed.frame(minWidth: 52)
                primaryControls
                timer.frame(minWidth: 52)
            }
        }
    }

    private var primaryControls: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button {
                demo.seek(max(0, progress - 15 / duration))
            } label: {
                Image(systemName: "gobackward.15").frame(width: 48, height: 54)
            }
            .accessibilityLabel("Back 15 seconds")
            Spacer(minLength: 5)
            Button {
                if !demo.playing && demo.offline && !demo.isLocal(episode) {
                    unavailable = true
                } else {
                    demo.togglePlayback()
                }
            } label: {
                Image(systemName: demo.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(Color.sand)
                    .offset(x: demo.playing ? 0 : 2)
                    .frame(width: 72, height: 72)
                    .background(Color.ink, in: Circle())
            }
            .accessibilityLabel(demo.playing ? "Pause" : "Play")
            Spacer(minLength: 5)
            Button {
                demo.seek(min(1, progress + 30 / duration))
            } label: {
                Image(systemName: "goforward.30").frame(width: 48, height: 54)
            }
            .accessibilityLabel("Forward 30 seconds")
            Spacer(minLength: 0)
        }
        .font(.system(size: 27, weight: .medium))
        .foregroundStyle(Color.ink)
        .buttonStyle(.plain)
    }

    private var speed: some View {
        @Bindable var demo = demo
        return Menu {
            Picker("Playback speed", selection: $demo.rate) {
                ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5], id: \.self) { value in
                    Text(value.formatted() + "×").tag(value)
                }
            }
        } label: {
            Text(demo.rate.formatted() + "×")
                .font(.subheadline.bold().monospacedDigit())
                .lineLimit(1)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Playback speed")
        .accessibilityValue(demo.rate.formatted() + " times")
    }

    private var timer: some View {
        @Bindable var demo = demo
        return Menu {
            Picker("Sleep timer", selection: $demo.sleep) {
                ForEach(["Off", "5 min", "15 min", "30 min", "45 min", "1 hour", "End of episode"], id: \.self) { value in
                    Text(value).tag(value)
                }
            }
        } label: {
            Image(systemName: demo.sleep == "Off" ? "moon" : "moon.fill")
                .font(.title3.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Sleep timer")
        .accessibilityValue(demo.sleep)
    }

    private var footer: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            NavigationLink {
                TranscriptScreen(episode: episode)
            } label: {
                Label("Transcript", systemImage: "text.alignleft")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.seaGlass, in: Capsule())
            }
            NavigationLink {
                QueueScreen()
            } label: {
                Label("Up Next", systemImage: "list.bullet")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.seaGlass, in: Capsule())
            }
            Menu {
                Picker("Audio output", selection: $route) {
                    ForEach(["This device", "AirPods", "Living room"], id: \.self) { Text($0).tag($0) }
                }
            } label: {
                Image(systemName: route == "This device" ? "airplayaudio" : "hifispeaker.fill")
                    .font(.title3)
                    .frame(width: 46, height: 46)
            }
            .accessibilityLabel("Audio output")
            .accessibilityValue(route)
        }
        .font(.subheadline.weight(.semibold))
    }
}

private struct TideBackdrop: View {
    var body: some View {
        Canvas { context, size in
            for row in 0..<11 {
                let level = size.height * 0.48 + CGFloat(row) * size.height * 0.028
                var line = Path()
                line.move(to: CGPoint(x: 0, y: level))
                line.addCurve(to: CGPoint(x: size.width, y: level + 15),
                              control1: CGPoint(x: size.width * 0.35, y: level - 75 + CGFloat(row) * 2),
                              control2: CGPoint(x: size.width * 0.67, y: level + 90 - CGFloat(row) * 3))
                context.stroke(line, with: .color(Color.lagoon.opacity(0.15)), lineWidth: 1)
            }
        }
        .background(LinearGradient(colors: [.sand, .seaGlass.opacity(0.84), .sand], startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
    }
}

private struct TideScrubber: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let fraction: Double
    let duration: Double
    let scrubbing: Bool
    let playing: Bool
    var update: (Double, Bool) -> Void

    private var flowing: Bool { playing && !scrubbing && !reduceMotion }

    private func waveform(at phase: CGFloat, width: CGFloat) -> some View {
        Canvas { context, size in
            let n = Int(max(12, width / 5))
            let step = width / CGFloat(n)
            let head = width * fraction
            for i in 0..<n {
                let t = CGFloat(i)
                let x = (t + 0.5) * step
                let nearby = max(0, 1 - abs(x - head) / 34)
                let pulse = flowing ? nearby * sin(phase - t) * 0.18 : 0
                let carrier = sin(2.2 * t) * sin(0.137 * t + 1.1)
                let amplitude = abs(carrier * 0.55 + sin(0.56 * t) * 0.38 + pulse)
                let height = 4 + min(1, amplitude) * (size.height - 4)
                let rect = CGRect(x: x - 1.5, y: (size.height - height) / 2, width: 3, height: height)
                let color: Color = x <= head ? .lagoon : .mutedInk.opacity(0.38)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color))
            }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ZStack(alignment: .leading) {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !flowing)) { timeline in
                    waveform(at: timeline.date.timeIntervalSinceReferenceDate * 6, width: width)
                }
                Capsule()
                    .fill(Color.coral)
                    .frame(width: 5, height: 40)
                    .scaleEffect(scrubbing ? 1.16 : 1)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: scrubbing)
                    .offset(x: max(0, min(width - 5, width * fraction - 2.5)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { update(min(1, max(0, $0.location.x / width)), false) }
                .onEnded { update(min(1, max(0, $0.location.x / width)), true) })
        }
        .frame(height: 46)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(coastTime(Int(duration * fraction))) of \(coastTime(Int(duration)))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: update(min(1, fraction + 15 / duration), true)
            case .decrement: update(max(0, fraction - 15 / duration), true)
            @unknown default: break
            }
        }
    }
}

private func coastTime(_ seconds: Int) -> String {
    let s = max(0, seconds)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                     : String(format: "%d:%02d", s / 60, s % 60)
}

struct TranscriptScreen: View {
    @Environment(Demo.self) private var demo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let episode: Episode
    @State private var query: String
    @State private var preparing = false
    @State private var removing = false

    init(episode: Episode, query: String = "") {
        self.episode = episode
        _query = State(initialValue: query)
    }

    private var saved: Bool { demo.transcripts.contains(episode.id) }
    private var hasAudio: Bool { demo.isLocal(episode) }
    private var publisher: Bool {
        episode.id == "visa" || ["99% Invisible", "Search Engine", "Planet Money"].contains(episode.show)
    }
    private var canRead: Bool { saved || (publisher && !demo.offline) }
    private var cues: [Passage] {
        if episode.id == "visa" {
            return [
                .init(0, "Think about the last time you paid for coffee. How many people had to agree on the rules before you could tap that card?"),
                .init(186, "You have the customer on one side and a merchant on the other. Each could be using a completely different bank."),
                .init(468, "The surprising thing about payment networks is that they connect institutions that usually compete with one another."),
                .init(760, "The network effects work both ways. More places to pay bring more cardholders, and more cardholders bring more merchants."),
                .init(811, "Now imagine trying to launch a competing card. Would you sign up the banks first, or the stores?"),
                .init(935, "At the checkout, all of that complexity disappears behind one familiar symbol on a plastic card."),
                .init(3552, "What changes when the physical card disappears and you can pay just by holding up your phone?")
            ]
        }
        let seconds = episode.minutes * 60
        return [
            .init(0, "Welcome to \(episode.show). Today we’re looking at \(episode.title)."),
            .init(seconds / 12, episode.summary),
            .init(seconds / 5, "To see how it came together, we went back to the people who were there at the beginning."),
            .init(seconds / 4, "What I kept hearing was that the first version was completely different from the one we know today.")
        ]
    }

    private var active: Int? {
        guard hasAudio, demo.current.id == episode.id else { return nil }
        let seconds = Int(demo.progress[episode.id, default: 0] * Double(episode.minutes * 60))
        return cues.last(where: { $0.time <= seconds && seconds < $0.time + 60 })?.time
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    Cover(episode: episode, size: 65).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.title).font(.beach(.title2)).foregroundStyle(Color.ink)
                        Text(episode.show).font(.subheadline).foregroundStyle(Color.mutedInk)
                    }
                }
                if canRead {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(publisher ? "Sample publisher transcript · English" : "Sample on-device transcript · English")
                            .font(.subheadline.weight(.medium))
                        Label(saved ? "Text saved on this device" : "Text available online",
                              systemImage: saved ? "checkmark.circle.fill" : "cloud")
                            .foregroundStyle(Color.lagoon)
                        Text(hasAudio ? "Tap a passage to play from that point." :
                                "Reading only. Download the audio to jump to a passage.")
                    }
                    .font(.footnote)
                    .foregroundStyle(Color.mutedInk)
                    Divider()
                    passages
                } else {
                    unavailableText
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Transcript")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Find in transcript")
        .toolbar {
            if canRead {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(saved ? "Remove saved text" : "Save text for offline reading",
                           systemImage: saved ? "checkmark.circle.fill" : "arrow.down.circle") {
                        if saved { removing = true }
                        else { demo.transcripts.insert(episode.id) }
                    }
                }
            }
        }
        .confirmationDialog("Remove the saved transcript?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove text", role: .destructive) { demo.transcripts.remove(episode.id) }
        } message: {
            Text("The episode’s audio and your place will be kept.")
        }
        .task(id: preparing) {
            guard preparing else { return }
            do {
                try await Task.sleep(for: .seconds(1.7))
                guard hasAudio else { preparing = false; return }
                withAnimation(reduceMotion ? nil : .easeInOut) {
                    demo.transcripts.insert(episode.id)
                    preparing = false
                }
            } catch { return }
        }
    }

    @ViewBuilder private var passages: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = cues.filter { term.isEmpty || $0.text.localizedStandardContains(term) }
        if matches.isEmpty {
            ContentUnavailableView.search(text: query)
        }
        ForEach(matches) { cue in
            let selected = cue.time == active
            let label = VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    if hasAudio {
                        Image(systemName: selected && demo.playing ? "waveform" : "play.circle.fill")
                    }
                    Text(coastTime(cue.time)).monospacedDigit()
                }
                .font(.subheadline.bold())
                .foregroundStyle(hasAudio ? Color.lagoon : Color.mutedInk)
                Text(cue.highlighting(term))
                    .font(.body).lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Color.ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background {
                if selected { RoundedRectangle(cornerRadius: 14).fill(Color.seaGlass).padding(-10) }
            }
            if hasAudio {
                Button {
                    guard demo.isLocal(episode) else { return }
                    if episode.id != demo.current.id || !demo.playing { demo.play(episode) }
                    demo.seek(Double(cue.time) / Double(max(episode.minutes * 60, 1)))
                } label: { label }
                .buttonStyle(.plain)
                .accessibilityHint("Play from \(coastTime(cue.time))")
                .accessibilityAddTraits(selected ? .isSelected : [])
            } else {
                label.textSelection(.enabled)
            }
        }
    }

    private var unavailableText: some View {
        VStack(spacing: 20) {
            if preparing {
                ProgressView("Transcribing on this device…")
                Button("Cancel", role: .cancel) { preparing = false }
            } else if hasAudio {
                ContentUnavailableView("No saved transcript", systemImage: "waveform",
                    description: Text("Make a searchable transcript using the audio on this device."))
                Button { preparing = true } label: { PrimaryLabel("Transcribe on this device", icon: "waveform") }
            } else if demo.offline {
                ContentUnavailableView("Text unavailable offline", systemImage: "wifi.slash",
                    description: Text("Reconnect to save this transcript or download the audio to transcribe it."))
            } else {
                ContentUnavailableView("No publisher transcript", systemImage: "text.alignleft",
                    description: Text("Download the episode first, then transcribe the audio on this device."))
                Button { demo.toggleDownload(episode) } label: { PrimaryLabel("Download audio", icon: "arrow.down.circle") }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private struct Passage: Identifiable {
        let time: Int
        let text: String
        var id: Int { time }

        init(_ time: Int, _ text: String) {
            self.time = time
            self.text = text
        }

        func highlighting(_ term: String) -> AttributedString {
            var string = AttributedString(text)
            if !term.isEmpty, let match = string.range(of: term, options: [.diacriticInsensitive, .caseInsensitive]) {
                string[match].backgroundColor = Color.sun
                string[match].foregroundColor = Color.black
            }
            return string
        }
    }
}

struct QueueScreen: View {
    @Environment(Demo.self) private var demo
    @Environment(\.dismiss) private var dismiss
    @State private var unavailable = false
    @State private var clearing = false

    var body: some View {
        List {
            Section("Now playing") {
                HStack(spacing: 14) {
                    Cover(episode: demo.current, size: 54).accessibilityHidden(true)
                    info(demo.current)
                    Image(systemName: demo.playing ? "waveform" : "pause.fill")
                        .foregroundStyle(Color.lagoon).accessibilityLabel(demo.playing ? "Playing" : "Paused")
                }
                .listRowBackground(Color.seaGlass)
            }
            if demo.queue.isEmpty {
                ContentUnavailableView("Nothing up next", systemImage: "list.bullet",
                    description: Text("Choose Play Next or Play Last from an episode’s menu."))
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(demo.queue) { ep in
                        Button {
                            if demo.offline && !demo.isLocal(ep) {
                                unavailable = true
                            } else {
                                demo.play(ep)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 14) {
                                Cover(episode: ep, size: 48).accessibilityHidden(true)
                                info(ep)
                                Image(systemName: demo.offline && !demo.isLocal(ep) ? "wifi.slash" : "play.fill")
                                    .font(.subheadline).foregroundStyle(Color.lagoon)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.foam)
                    }
                    .onMove { demo.queue.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { demo.queue.remove(atOffsets: $0) }
                } header: {
                    Text("\(demo.queue.count) queued")
                }
                Button("Clear queue", role: .destructive) { clearing = true }
                    .listRowBackground(Color.foam)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.sand.ignoresSafeArea())
        .navigationTitle("Up Next")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
        .alert("Audio unavailable offline", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your queue hasn’t changed. Choose another episode or download this one when you reconnect.")
        }
        .confirmationDialog("Clear Up Next?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Clear queue", role: .destructive) { demo.queue.removeAll() }
        }
    }

    private func info(_ ep: Episode) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(ep.title).font(.headline).foregroundStyle(Color.ink)
            Text(ep.show).font(.subheadline).foregroundStyle(Color.mutedInk)
            if !demo.isLocal(ep) && demo.offline {
                Text("Download needed").font(.caption.weight(.medium)).foregroundStyle(Color.mutedInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
