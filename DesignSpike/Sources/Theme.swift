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
    static let coral = pair(0xC5452D, 0xFF9376)
    static let sun = pair(0xFFBD60, 0xFFD38C)
}

extension Font {
    static func beach(_ style: Font.TextStyle) -> Font {
        .system(style, design: .serif, weight: .bold)
    }
}

struct PrimaryLabel: View {
    let text: String
    let icon: String
    init(_ text: String, icon: String) {
        self.text = text
        self.icon = icon
    }
    var body: some View {
        Label(text, systemImage: icon)
            .font(.headline).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color(uiColor: UIColor(rgb: 0x006861)), in: Capsule())
            .contentShape(Capsule())
    }
}

struct Cover: View {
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
        Image(uiImage: Self.artwork[episode.art] ?? UIImage(systemName: "waveform")!)
            .resizable().scaledToFill().frame(width: size, height: size)
            .clipShape(edge)
            .overlay { edge.strokeBorder(.black.opacity(0.09), lineWidth: 0.7) }
            .accessibilityHidden(true)
    }
}
