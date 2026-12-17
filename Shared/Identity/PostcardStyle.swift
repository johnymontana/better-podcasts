import SwiftUI

// Keep the deck in one place. Use the semantic colors below outside fixed-color artwork.
enum PostcardColor: Int {
    case darkestBaltic = 0x002B43
    case midBaltic = 0x0A6190
    case lightBaltic = 0x8FE3E8
    case forest = 0x145439
    case lightForest = 0x90CB62
    case cream = 0xF2EAD4
    case lightGray = 0xFCF9F6
    case darkGray = 0x4F4E4D
    case black = 0x181414
    case highlight = 0xFAFF00

    var color: Color { Color(uiColor: uiColor) }

    fileprivate var uiColor: UIColor {
        UIColor(red: CGFloat(rawValue >> 16 & 255) / 255, green: CGFloat(rawValue >> 8 & 255) / 255,
                blue: CGFloat(rawValue & 255) / 255, alpha: 1)
    }
}

extension Color {
    private static func pair(_ light: PostcardColor, _ dark: PostcardColor) -> Color {
        Color(uiColor: UIColor { ($0.userInterfaceStyle == .dark ? dark : light).uiColor })
    }

    static let sand = pair(.lightGray, .black)
    static let foam = pair(.cream, .darkestBaltic)
    static let seaGlass = foam
    static let ink = pair(.darkestBaltic, .lightGray)
    static let mutedInk = pair(.darkGray, .cream)
    static let lagoon = pair(.midBaltic, .lightBaltic)
    static let action = pair(.darkestBaltic, .lightBaltic)
    static let actionInk = pair(.lightGray, .darkestBaltic)
    static let verified = pair(.forest, .lightForest)
    static let navy = PostcardColor.darkestBaltic.color
    static let sun = PostcardColor.highlight.color
}

extension Font {
    static func beach(_ style: TextStyle) -> Font {
        face("PublicSans-Bold", style: style, fallback: .system(style, weight: .bold))
    }

    static func reading(_ style: TextStyle = .body) -> Font {
        face("PublicSans-Regular", style: style, fallback: .system(style))
    }

    static func code(_ style: TextStyle = .footnote) -> Font {
        face("FiraCode-Regular", style: style, fallback: .system(style, design: .monospaced))
    }

    // Use native font cascading for individual missing glyphs. Scale once from the
    // default Dynamic Type size, including when a bundled face is unavailable.
    private static func face(_ name: String, style: TextStyle, fallback: Font) -> Font {
        let points: CGFloat = switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .callout: 16
        case .subheadline: 15
        case .footnote, .caption, .caption2: 13
        default: 17
        }
        guard UIFont(name: name, size: points) != nil else { return fallback }
        return .custom(name, size: points, relativeTo: style)
    }
}

enum PostcardAppearance: String, CaseIterable {
    case system, light, dark
    static let key = "appearance"

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

struct PostcardStyle: ViewModifier {
    @AppStorage(PostcardAppearance.key) private var appearance = PostcardAppearance.system

    func body(content: Content) -> some View {
        content.font(.reading()).tint(.lagoon)
            .background { WindowAppearance(style: appearance.style).frame(width: 0, height: 0) }
    }
}

// Resetting preferredColorScheme to nil can leave an open sheet in its previous
// style. Override only the hosting window, including its current presentations.
private struct WindowAppearance: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    final class Anchor: UIView {
        var style: UIUserInterfaceStyle = .unspecified {
            didSet { apply() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            if let window, window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) { view.style = style }
}

struct AppearancePicker: View {
    @AppStorage(PostcardAppearance.key) private var appearance = PostcardAppearance.system
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Picker("Appearance", selection: $appearance) {
            ForEach(PostcardAppearance.allCases, id: \.self) { choice in
                Text(choice.rawValue.capitalized).tag(choice)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier(scheme == .light ? "appearance.light" : "appearance.dark")
    }
}
