import SwiftUI

extension View {
    func primaryAction() -> some View {
        font(.beach(.headline)).foregroundStyle(Color.actionInk)
            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.action)
    }
}

struct PostcardTitle: View {
    let title: String

    var body: some View {
        Text(title).font(.beach(.largeTitle)).foregroundStyle(Color.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

extension EnvironmentValues {
    @Entry var cachedArtworkOnly = false
}

struct Cover: View {
    @Environment(\.cachedArtworkOnly) private var cachedOnly
    @Environment(\.activeDestination) private var active
    @Environment(AppModel.self) private var app
    let show: Podcast
    var radius: CGFloat = 14
    @State private var artwork: (show: Podcast, image: UIImage)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let artwork, artwork.show == show {
                    Image(uiImage: artwork.image).resizable().scaledToFill()
                } else {
                    CoverInitial(title: show.title)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.7) }
            .task(id: show) {
                guard active, !Task.isCancelled else { return }
                let image = await cachedOnly ? app.artwork.cachedCover(show) : app.artwork.image(for: show)
                if !Task.isCancelled { artwork = image.map { (show, $0) } }
            }
            .accessibilityHidden(true)
    }
}

struct CircleIcon: View {
    let name: String
    var body: some View {
        Image(systemName: name).font(.body.weight(.semibold)).foregroundStyle(Color.lagoon)
            .frame(minWidth: 44, minHeight: 44).background(Color.seaGlass, in: Circle())
    }
}

extension Double {
    var clockSeconds: Int { isFinite ? Int(max(0, min(self, 31_536_000))) : 0 }

    var clock: String {
        let value = clockSeconds
        let minutes = value / 60
        if minutes >= 60 { return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, value % 60) }
        return String(format: "%d:%02d", minutes, value % 60)
    }

    var listeningTime: String {
        let minutes = isFinite ? Int(ceil(max(0, min(self, 31_536_000)) / 60)) : 0
        if minutes >= 60 {
            return "\(minutes / 60) hr" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min")
        }
        return "\(minutes) min"
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.mutedInk).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .focused($focused).autocorrectionDisabled().submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                    .foregroundStyle(Color.mutedInk).accessibilityLabel("Clear search")
            }
        }
        .font(.reading()).foregroundStyle(Color.ink)
        .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: 50)
        .background(Color.foam, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.ink.opacity(0.12)).allowsHitTesting(false))
        .onSubmit { focused = false }
        .onDisappear { focused = false }
    }
}
