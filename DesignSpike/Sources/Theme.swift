import SwiftUI

struct PrimaryLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let text: String
    let icon: String
    init(_ text: String, icon: String) {
        self.text = text
        self.icon = icon
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 18 : 28)
        Group {
            if typeSize.isAccessibilitySize { Text(text) }
            else { Label(text, systemImage: icon) }
        }
        .font(.beach(.headline)).foregroundStyle(Color.actionInk)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14).padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(Color.action, in: shape)
        .contentShape(shape)
    }
}

struct Cover: View {
    @Environment(Demo.self) private var demo
    let episode: Episode
    let size: CGFloat
    // Use explicit file URLs for the standalone JPEGs bundled with the prototype.
    private static let artwork: [String: UIImage] = {
        var all: [String: UIImage] = [:]
        for ep in Episode.samples where all[ep.art] == nil {
            guard let url = Bundle.main.url(forResource: ep.art, withExtension: "jpg") else { continue }
            all[ep.art] = UIImage(contentsOfFile: url.path)
        }
        return all
    }()
    var body: some View {
        let edge = RoundedRectangle(cornerRadius: min(24, size * 0.125), style: .continuous)
        Group {
            if !demo.firstRun, let image = Self.artwork[episode.art] {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                CoverInitial(title: episode.show)
            }
        }
        .frame(width: size, height: size)
        .clipShape(edge)
        .overlay { edge.strokeBorder(.black.opacity(0.09), lineWidth: 0.7) }
        .accessibilityHidden(true)
    }
}
