import SwiftUI

// Hide background cameos when a sheet or a second column takes precedence.
extension EnvironmentValues {
    @Entry var showsArchie = true
}

struct Archie: View {
    @Environment(\.showsArchie) private var visible
    let width: CGFloat

    var body: some View {
        if visible {
            Image(decorative: "archie-mascot")
                .resizable().scaledToFit().frame(width: width)
                .accessibilityHidden(true).allowsHitTesting(false)
        }
    }
}

// Keep this mounted across readiness changes. A new selection starts at its
// final frame, so changing scope can never look like completing a download.
struct TripFlair<Selection: Hashable>: View {
    @Environment(\.showsArchie) private var visible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    let selection: Selection
    let ready: Bool

    var body: some View {
        if visible {
            ZStack {
                if ready {
                    Image(decorative: "archie-mascot-flair")
                        .resizable().scaledToFit().frame(width: 70)
                        .padding(8).background(Color.navy, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityHidden(true).allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(ready && !reduceMotion && phase == .active ? .easeIn(duration: 0.2) : nil, value: ready)
            .id(selection)
        }
    }
}

struct CoverInitial: View {
    let title: String

    var body: some View {
        let initial = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
        let colors: [PostcardColor] = [.lightBaltic, .lightForest, .cream]
        let index = Int(initial.utf8.first ?? 0) % colors.count
        colors[index].color.overlay {
            Text(initial).font(.beach(.largeTitle)).lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(Color.navy).padding(3)
        }.accessibilityHidden(true)
    }
}

struct Horizon: View {
    var color: Color = .lagoon

    var body: some View {
        Canvas { context, size in
            let w = size.width, y = size.height / 2
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addCurve(to: CGPoint(x: w, y: y),
                          control1: CGPoint(x: w * 0.32, y: y - 14),
                          control2: CGPoint(x: w * 0.6, y: y + 14))
            line.move(to: CGPoint(x: w * 0.65, y: y - 1))
            line.addQuadCurve(to: CGPoint(x: w * 0.78, y: y - 1),
                              control: CGPoint(x: w * 0.7, y: y - 5))
            context.stroke(line, with: .color(color), lineWidth: 1.5)
        }
        .frame(height: 16).accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct HomeHeader: View {
    @Binding var settings: Bool
    var inset: CGFloat = 20

    var body: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    title.fixedSize()
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        gear
                        Archie(width: 76)
                    }
                }
                VStack(alignment: .trailing, spacing: 0) {
                    gear
                    title.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, inset)
            Horizon(color: PostcardColor.lightBaltic.color)
        }
        .foregroundStyle(PostcardColor.lightGray.color)
        .padding(.vertical, 8).background(Color.navy)
    }

    private var title: some View {
        Text("Related\nPodcasts")
            .font(.beach(.largeTitle)).fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Related Podcasts").accessibilityAddTraits(.isHeader)
    }

    private var gear: some View {
        Button { settings = true } label: {
            Image(systemName: "gearshape").font(.title3).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Settings")
    }
}
