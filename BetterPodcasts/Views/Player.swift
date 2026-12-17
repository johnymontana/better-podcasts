import AVKit
import SwiftUI

struct PlayerAccessory: ViewModifier {
    let player: MiniPlayer?

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: player != nil) { player }
        } else if #available(iOS 26, *) {
            content.tabViewBottomAccessory { player }
        } else {
            content
        }
    }
}

struct MiniPlayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let episode: Episode
    let show: Podcast

    var body: some View {
        let player = app.player
        HStack(spacing: 3) {
            Button { app.showingPlayer = true } label: {
                HStack(spacing: 11) {
                    Cover(show: show, radius: 8).frame(width: 37)
                        .scaleEffect(reduceMotion || player.isPlaying ? 1 : 0.88)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(episode.title).font(.beach(.subheadline)).lineLimit(1)
                        if !typeSize.isAccessibilitySize {
                            Text(player.isBuffering ? "Buffering…" : show.title).font(.reading(.caption))
                                .foregroundStyle(Color.mutedInk).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Now playing, \(episode.title), \(show.title)")
            .accessibilityValue(player.isBuffering ? "Buffering" : player.position.clock)
            .accessibilityHint("Opens Now Playing")
            .accessibilityIdentifier("Open player")
            Button { player.toggle() } label: {
                Image(systemName: player.controlIcon)
                    .font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel(player.controlLabel)
                .accessibilityIdentifier("Mini player play or pause")
            Button { player.skip(30) } label: {
                Image(systemName: "goforward.30").font(.title2).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.accessibilityLabel("Forward 30 seconds").disabled(player.seekSession == nil)
        }
        .buttonStyle(.plain).foregroundStyle(Color.ink)
        .padding(.leading, 16).padding(.trailing, 10)
        .frame(maxWidth: 720)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: player.isPlaying)
    }
}

struct PlayerView: View {
    private enum Route: Hashable { case queue }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var player: Playback { app.player }

    var body: some View {
        NavigationStack {
            if let episode = player.episode, let show = app.shows[episode.showID] {
                GeometryReader { geometry in
                    let edge = min(345, geometry.size.width * 0.73,
                                   max(145, min(geometry.size.height * 0.422, geometry.size.height - 403)))
                    ScrollView {
                        VStack(spacing: 0) {
                            Cover(show: show, radius: 22).frame(width: edge)
                                .shadow(color: .black.opacity(0.16), radius: 16, y: 10)
                                .scaleEffect(reduceMotion || player.isPlaying ? 1 : 0.94)
                                .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.18), value: player.isPlaying)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 12).padding(.bottom, 24)
                                .background { TideBackdrop() }
                            VStack(spacing: 0) {
                                heading(episode, show: show)
                                PlayerTimeline(player: player).id(player.seekSession).padding(.top, 16)
                                transport.padding(.vertical, 18)
                                footer(episode)
                                if let until = player.sleepUntil {
                                    Label {
                                        Text("Pauses at \(until, style: .time)")
                                    } icon: { Image(systemName: "moon.fill") }
                                    .font(.beach(.caption)).foregroundStyle(Color.lagoon).padding(.top, 12)
                                }
                                if !episode.summary.isEmpty {
                                    Divider().padding(.vertical, 24)
                                    Text(episode.summary).font(.reading()).foregroundStyle(Color.ink)
                                        .lineSpacing(5).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .frame(maxWidth: 470)
                            .padding(.horizontal, 24).padding(.bottom, 22)
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                }
                .background(Color.sand.ignoresSafeArea())
                .navigationTitle("Now Playing").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close player", systemImage: "chevron.down") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) { EpisodeMenu(episode: episode) }
                }
                .navigationDestination(for: Route.self) { _ in PlaylistView(id: app.library.queue.id) }
                .catalogDestinations(app)
            }
        }
        .tint(.lagoon)
        .presentationDragIndicator(.visible)
    }

    private func heading(_ episode: Episode, show: Podcast) -> some View {
        let saved = app.library.records[episode.id]?.saved == true
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title).font(.beach(.title)).foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                NavigationLink(value: DetailRoute(ShowSession(show))) {
                    HStack(spacing: 5) {
                        Text(show.title).font(.reading())
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }.frame(minHeight: 44)
                }.accessibilityLabel("View \(show.title)")
            }
            Spacer(minLength: 0)
            Button { app.bookmark(episode) } label: {
                CircleIcon(name: saved ? "bookmark.fill" : "bookmark")
            }.accessibilityLabel(saved ? "Remove from Saved" : "Save Episode")
        }
    }

    @ViewBuilder private var transport: some View {
        if typeSize >= .xxLarge {
            primaryControls
            HStack { speed; Spacer(); timer }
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
            Button { player.skip(-15) } label: {
                Image(systemName: "gobackward.15").frame(width: 48, height: 54).contentShape(Rectangle())
            }.accessibilityLabel("Back 15 seconds").disabled(player.seekSession == nil)
            Spacer(minLength: 5)
            Button { player.toggle() } label: {
                Image(systemName: player.controlIcon)
                    .font(.system(size: 27, weight: .bold)).foregroundStyle(Color.actionInk)
                    .offset(x: !player.isPlaying && player.startingID == nil ? 2 : 0)
                    .frame(width: 72, height: 72).background(Color.action, in: Circle())
            }.accessibilityLabel(player.controlLabel)
            .accessibilityIdentifier("Player play or pause")
            Spacer(minLength: 5)
            Button { player.skip(30) } label: {
                Image(systemName: "goforward.30").frame(width: 48, height: 54).contentShape(Rectangle())
            }.accessibilityLabel("Forward 30 seconds").disabled(player.seekSession == nil)
            Spacer(minLength: 0)
        }.buttonStyle(.plain).font(.system(size: 27, weight: .medium)).foregroundStyle(Color.ink)
    }

    private var speed: some View {
        Menu {
            Picker("Playback speed", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                ForEach(Playback.rates, id: \.self) { speed in Text(speed.formatted() + "×").tag(speed) }
            }
        } label: {
            Text(player.rate.formatted() + "×").font(.code(.subheadline))
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Playback speed").accessibilityValue(player.rate.formatted() + " times")
    }

    private var timer: some View {
        Menu {
            ForEach([5, 10, 15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) minutes") { player.setSleepTimer(minutes: minutes) }
            }
            if player.sleepUntil != nil {
                Button("Cancel Timer", role: .destructive) { player.setSleepTimer(minutes: nil) }
            }
        } label: {
            Image(systemName: player.sleepUntil == nil ? "moon" : "moon.fill")
                .font(.title3.weight(.semibold)).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Sleep timer")
        .accessibilityValue(player.sleepUntil?.formatted(date: .omitted, time: .shortened) ?? "Off")
        .disabled(player.startingID != nil)
    }

    @ViewBuilder private func footer(_ episode: Episode) -> some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            NavigationLink(value: TranscriptRoute(episode: episode)) {
                Label("Transcript", systemImage: "text.alignleft")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.seaGlass, in: Capsule())
            }
            NavigationLink(value: Route.queue) {
                Label("Up Next", systemImage: "list.bullet")
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.seaGlass, in: Capsule())
            }.accessibilityIdentifier("player.queue")
            AudioRoutePicker().frame(width: 46, height: 46).accessibilityLabel("Audio output")
        }.font(.beach(.subheadline))
        HStack(spacing: 20) {
            DownloadButton(episode: episode)
            Button { app.playNext() } label: {
                Image(systemName: "forward.end.fill").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(app.library.queue.episodeIDs.isEmpty || player.startingID != nil)
            .accessibilityLabel("Next episode")
        }.padding(.top, 8)
    }
}

private extension Playback {
    var controlLabel: String { startingID != nil ? "Cancel loading" : isPlaying ? "Pause" : "Play" }
    var controlIcon: String { startingID != nil ? "xmark" : isPlaying ? "pause.fill" : "play.fill" }
}

private struct PlayerTimeline: View {
    let player: Playback
    @State private var scrub: Double?

    var body: some View {
        let duration = player.duration
        let time = scrub.map { $0 * duration } ?? player.position
        VStack(spacing: 4) {
            if player.isBuffering {
                ProgressView(player.startingID == nil ? "Buffering…" : "Loading audio…")
            }
            if let session = player.seekSession {
                TideScrubber(fraction: min(1, time / duration), duration: duration,
                             scrub: $scrub, playing: player.isPlaying && !player.isBuffering,
                             value: "\(spokenTime(time.clockSeconds)) of \(spokenTime(duration.clockSeconds))") { fraction in
                    player.seek(to: fraction * duration, session: session)
                }
            } else if !player.isBuffering {
                Text(player.isPlaying ? "Seeking unavailable" : "Press Play to load audio")
            }
            let elapsed = Text(time.clock).accessibilityIdentifier("Elapsed time")
            let remaining = Text(duration > 0 ? "−" + (duration - time).clock : "Duration unknown")
                .accessibilityIdentifier("Remaining time")
            ViewThatFits(in: .horizontal) {
                HStack { elapsed; Spacer(); remaining }
                VStack(alignment: .leading) { elapsed; remaining }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.font(.code())
        }.font(.reading(.subheadline)).foregroundStyle(Color.mutedInk)
    }
}

private struct AudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = UIColor(Color.lagoon)
        view.activeTintColor = UIColor(Color.lagoon)
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
