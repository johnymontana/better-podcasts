import SwiftUI

extension UIColor {
    convenience init(rgb: Int) {
        self.init(red: CGFloat(rgb >> 16 & 255)/255, green: CGFloat(rgb >> 8 & 255)/255,
                  blue: CGFloat(rgb & 255)/255, alpha: 1)
    }
}

extension Color {
    private static func pair(_ day: Int, _ dusk: Int) -> Color {
        Color(uiColor: UIColor { UIColor(rgb: $0.userInterfaceStyle == .dark ? dusk : day) })
    }
    static let sand = pair(0xFFFAF0, 0x0A2229)
    static let foam = pair(0xFFFFFF, 0x16343B)
    static let ink = pair(0x092F38, 0xFFF7E7)
    static let mutedInk = pair(0x536564, 0xAAC5C4)
    static let lagoon = pair(0x006C66, 0x6EDACB)
    static let seaGlass = pair(0xD8F1E9, 0x173F43)
    static let sun = pair(0xFFBD60, 0xFFD38C)
    static let coral = pair(0xC5452D, 0xFF9376)
    static let action = Color(uiColor: UIColor(rgb: 0x006861))
}

extension Font {
    static func beach(_ style: Font.TextStyle) -> Font {
        .system(style, design: .serif, weight: .bold)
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
                    ZStack {
                        Color.lagoon.opacity(0.13)
                        Text(show.title.prefix(1)).font(.beach(.title2)).foregroundStyle(Color.lagoon)
                    }
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.7) }
            .task(id: show) {
                let image = await cachedOnly ? app.artwork.cachedCover(show) : app.artwork.image(for: show)
                if !Task.isCancelled { artwork = image.map { (show, $0) } }
            }
            .accessibilityHidden(true)
    }
}

struct CircleIcon: View {
    let name: String
    var body: some View {
        Image(systemName: name).font(.body.weight(.semibold))
            .frame(minWidth: 44, minHeight: 44).background(Color.seaGlass, in: Circle())
    }
}

extension Double {
    var clock: String {
        let value = isFinite ? Int(max(0, min(self, 31_536_000))) : 0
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
                    .foregroundStyle(.secondary).accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 14).padding(.trailing, 4).frame(minHeight: 50)
        .background(Color.foam, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.ink.opacity(0.12)).allowsHitTesting(false))
        .onSubmit { focused = false }
        .onDisappear { focused = false }
    }
}
