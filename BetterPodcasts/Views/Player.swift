import AVKit
import SwiftUI

struct MiniPlayer: View {
    @Environment(AppModel.self) private var app
    let episode: Episode
    let show: Podcast

    var body: some View {
        let player = app.player
        HStack(spacing: 12) {
            Button { app.showingPlayer = true } label: {
                HStack(spacing: 10) {
                    Cover(show: show, radius: 9).frame(width: 43)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(episode.title).font(.subheadline.bold()).lineLimit(1)
                        Text(player.isBuffering ? "Buffering…" : show.title).font(.caption)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .accessibilityIdentifier("Open player")
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2).frame(width: 34, height: 44)
            }.accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button { player.skip(30) } label: {
                Image(systemName: "goforward.30").font(.title2).frame(width: 34, height: 44)
            }.accessibilityLabel("Forward 30 seconds")
        }
        .buttonStyle(.plain).padding(.horizontal, 13).padding(.vertical, 10)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) {
            if player.duration > 0 {
                GeometryReader { proxy in
                    Rectangle().fill(Color.signal)
                        .frame(width: proxy.size.width * min(1, player.position / player.duration))
                }.frame(height: 2.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 2).padding(.horizontal, 13).padding(.vertical, 5)
    }
}

struct PlayerView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var queue = false

    var body: some View {
        NavigationStack {
            if let episode = app.player.episode, let show = app.shows[episode.showID] {
                GeometryReader { geometry in
                    ScrollView {
                        VStack(spacing: 0) {
                            Cover(show: show, radius: 22)
                                .frame(width: max(140, min(geometry.size.width - 76, geometry.size.height * 0.45, 390)))
                                .shadow(color: .black.opacity(0.18), radius: 16, y: 10)
                                .padding(.top, 20).padding(.bottom, 34)
                            HStack {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(episode.title).font(.title2.bold()).tracking(-0.4).lineLimit(3)
                                    Text(show.title).font(.body.weight(.medium)).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer()
                                EpisodeMenu(episode: episode)
                            }
                            timeline.padding(.top, 18)
                            transport.padding(.vertical, 24)
                            options(episode)
                            if let until = app.player.sleepUntil {
                                Text("Pauses at \(until, style: .time)").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
                            }
                            if !episode.summary.isEmpty {
                                Divider().padding(.vertical, 24)
                                Text(episode.summary).font(.body).lineSpacing(4).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 28).padding(.bottom, 40).frame(maxWidth: 590).frame(maxWidth: .infinity)
                    }
                }
                .background(Color.paper.ignoresSafeArea())
                .navigationTitle(app.player.isBuffering ? "Buffering…" : "Now Playing")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "chevron.down") }.accessibilityLabel("Close player")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { queue = true } label: { Image(systemName: "list.bullet") }.accessibilityLabel("Up Next")
                    }
                }
                .onChange(of: episode.id) { scrub = nil }
                .navigationDestination(isPresented: $queue) { PlaylistView(id: app.library.queue.id) }
                .navigationDestination(for: Episode.self) { EpisodeView(episode: $0) }
                .navigationDestination(for: Podcast.self) { ShowView(show: $0) }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var timeline: some View {
        let player = app.player
        let time = scrub ?? player.position
        return VStack(spacing: 2) {
            Slider(
                value: Binding(get: { min(time, max(1, player.duration)) }, set: { scrub = $0 }),
                in: 0...max(1, player.duration),
                onEditingChanged: { changing in
                    if !changing, let value = scrub { player.seek(to: value); scrub = nil }
                }
            ).disabled(player.duration <= 0).accessibilityLabel("Playback position")
            HStack {
                Text(time.clock).accessibilityIdentifier("Elapsed time")
                Spacer()
                Text(player.duration > 0 ? "−" + (player.duration - time).clock : "–:––")
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        let player = app.player
        return HStack(spacing: 44) {
            Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }
                .accessibilityLabel("Back 15 seconds")
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 29, weight: .bold)).foregroundStyle(Color.paper)
                    .frame(width: 76, height: 76).background(Color.primary, in: Circle())
            }.accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("Player play or pause")
            Button { player.skip(30) } label: { Image(systemName: "goforward.30") }
                .accessibilityLabel("Forward 30 seconds")
        }.buttonStyle(.plain).font(.system(size: 29, weight: .medium))
    }

    private func options(_ episode: Episode) -> some View {
        let player = app.player
        let rates: [Float] = [0.5, 0.75, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]
        return HStack {
            Menu {
                Picker("Speed", selection: Binding(get: { player.rate }, set: {
                    player.setRate($0)
                    app.library.rate = player.rate
                })) {
                    ForEach(rates, id: \.self) { speed in Text(speed.formatted() + "×").tag(speed) }
                }
            } label: { Text(player.rate.formatted() + "×").font(.headline) }
                .accessibilityLabel("Playback speed")
            Spacer()
            DownloadButton(episode: episode)
            Spacer()
            AudioRoutePicker().frame(width: 40, height: 40)
            Spacer()
            Menu {
                ForEach([5, 10, 15, 30, 45, 60], id: \.self) { minutes in
                    Button("\(minutes) minutes") { player.setSleepTimer(minutes: minutes) }
                }
                if player.sleepUntil != nil {
                    Button("Cancel Timer", role: .destructive) { player.setSleepTimer(minutes: nil) }
                }
            } label: {
                Image(systemName: player.sleepUntil == nil ? "moon" : "moon.fill")
                    .foregroundStyle(player.sleepUntil == nil ? Color.secondary : Color.signal)
            }.accessibilityLabel("Sleep timer")
            Spacer()
            Button { app.playNext() } label: { Image(systemName: "forward.end.fill") }
                .disabled(app.library.queue.episodeIDs.isEmpty).accessibilityLabel("Next episode")
        }.font(.title3).tint(.secondary)
    }
}

private struct AudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .secondaryLabel
        view.activeTintColor = UIColor(Color.signal)
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
