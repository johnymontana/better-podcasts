import SwiftUI

extension Color {
    static let signal = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.40, blue: 0.22, alpha: 1)
            : UIColor(red: 0.92, green: 0.255, blue: 0.09, alpha: 1)
    })
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemBackground
            : UIColor(red: 0.989, green: 0.985, blue: 0.976, alpha: 1)
    })
    static let chip = Color.primary.opacity(0.062)
}

struct SoundMark: View {
    var body: some View {
        HStack(spacing: 2.8) {
            ForEach([10, 20, 31, 23, 13], id: \.self) { height in
                Capsule().frame(width: 4.7, height: CGFloat(height))
            }
        }
        .foregroundStyle(Color.signal)
        .accessibilityHidden(true)
    }
}

actor ArtworkCache {
    static let shared = ArtworkCache()
    private let images = NSCache<NSURL, UIImage>()
    private let services: AppServices

    init(services: AppServices = .current) {
        self.services = services
        images.totalCostLimit = 36 * 1024 * 1024
        try? FileManager.default.createDirectory(at: services.artworkDirectory, withIntermediateDirectories: true)
    }

    func image(for podcast: Podcast) async -> UIImage? {
        let url = podcast.artwork
        if let cached = images.object(forKey: url as NSURL) { return cached }
        let file = services.artworkDirectory.appending(component: podcast.id)
        let image: UIImage
        if let data = try? Data(contentsOf: file), let cached = UIImage(data: data) {
            image = cached
        } else {
            guard let data = try? await services.artworkData(from: url),
                  let result = UIImage(data: data) else { return nil }
            image = result
            try? data.write(to: file, options: .atomic)
        }
        let prepared = await image.byPreparingForDisplay() ?? image
        images.setObject(prepared, forKey: url as NSURL, cost: Int(image.size.width * image.size.height) * 4)
        return prepared
    }
}

struct Cover: View {
    let show: Podcast
    var radius: CGFloat = 14
    @State private var artwork: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let artwork {
                    Image(uiImage: artwork).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.signal.opacity(0.13)
                        Text(show.title.prefix(1)).font(.title2.bold()).foregroundStyle(Color.signal)
                    }
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.7) }
            .task(id: show.artwork) {
                artwork = nil
                let image = await ArtworkCache.shared.image(for: show)
                if !Task.isCancelled { artwork = image }
            }
            .accessibilityHidden(true)
    }
}

struct CircleIcon: View {
    let name: String
    var body: some View {
        Image(systemName: name).font(.system(size: 17, weight: .semibold))
            .frame(width: 40, height: 40).background(Color.chip, in: Circle())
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
    var focusOnAppear = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .focused($focused).autocorrectionDisabled().submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.secondary).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 42)
        .background(Color.chip, in: RoundedRectangle(cornerRadius: 13))
        .onAppear { if focusOnAppear { focused = true } }
    }
}
