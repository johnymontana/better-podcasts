import SwiftUI

struct TideBackdrop: View {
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

struct TideScrubber: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let fraction: Double
    let duration: Double
    @Binding var scrub: Double?
    let playing: Bool
    let value: String
    var seek: (Double) -> Void

    @GestureState private var preview: Double?
    private var scrubbing: Bool { scrub != nil }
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
            // Vertical drags scroll the sheet, especially at larger text sizes.
            .onTapGesture { point in seek(min(1, max(0, point.x / width))) }
            .simultaneousGesture(DragGesture(minimumDistance: 24)
                .updating($preview) { drag, preview, _ in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    preview = min(1, max(0, drag.location.x / width))
                }
                .onEnded { drag in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    seek(min(1, max(0, drag.location.x / width)))
                })
            .onChange(of: preview) { scrub = preview }
        }
        .frame(height: 46)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(min(1, fraction + 15 / duration))
            case .decrement: seek(max(0, fraction - 15 / duration))
            @unknown default: break
            }
        }
    }
}
