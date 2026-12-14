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

struct CoastArt: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas(opaque: true) { context, size in
            CoastPainter.paint(&context, size, night: scheme == .dark)
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

// A small travel poster built out of paths. Maintain a level horizon at every window size.
private enum CoastPainter {
    static func paint(_ context: inout GraphicsContext, _ size: CGSize, night: Bool) {
        let w = max(400, min(900, 272 * size.width / max(1, size.height)))
        context.scaleBy(x: size.width / w, y: size.height / 272)
        var seed: UInt64 = 952
        func random() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1
            return CGFloat(seed >> 42) / 4194304
        }
        func point(_ x: CGFloat,_ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func tone(_ day: Int, _ dark: Int) -> Color { Color(uiColor: UIColor(rgb: night ? dark : day)) }
        func shape(_ color: Color, _ x: CGFloat, _ y: CGFloat, _ draw: (inout Path) -> Void) {
            var p = Path()
            p.move(to: point(x,y)); draw(&p); p.closeSubpath()
            context.fill(p, with: .color(color))
        }
        func oval(_ color: Color, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: width, height: height)), with: .color(color))
        }
        func line(_ color: Color, _ x: CGFloat,_ y: CGFloat,_ x2: CGFloat,_ y2: CGFloat,_ thickness: CGFloat) {
            var p = Path()
            p.move(to: point(x,y)); p.addLine(to: point(x2,y2))
            context.stroke(p, with: .color(color), style: .init(lineWidth: thickness, lineCap: .round))
        }
        func gradient(_ colors: [Color], _ y: CGFloat, _ bottom: CGFloat) {
            let rect = CGRect(x: 0, y: y, width: w, height: bottom-y)
            context.fill(Path(rect), with: .linearGradient(.init(colors: colors), startPoint: point(0,y), endPoint: point(0,bottom)))
        }
        gradient([tone(0x92DCD9,0x0C2635),tone(0xFFE8B6,0x28506A),tone(0xFFBD86,0xE3826B)], 0, 198)
        let sunX = w * 0.672
        let cream = tone(0xFFF5DA,0xE1FDF9)
        let navy = tone(0x003F45,0x071D27)
        let surf = tone(0xFFFCDB,0xA3E6DC)
        oval(tone(0xFF754E,0xFFD488),sunX-41,112,82,82)
        if night {
            for _ in 0..<40 {
                let x = random()*w, y = random()*105
                oval(cream.opacity(random()*0.6), x, y, 1.6, 1.6)
            }
        }
        func cloud(_ x: CGFloat, _ y: CGFloat, _ k: CGFloat) {
            let c = cream.opacity(night ? 0.19 : 0.77)
            shape(c,x,y) { p in
                p.addQuadCurve(to: point(x+27*k,y-4*k), control:point(x+14*k,y-6*k))
                p.addCurve(to:point(x+62*k,y-9*k), control1:point(x+38*k,y-20*k), control2:point(x+56*k,y-19*k))
                p.addQuadCurve(to:point(x+87*k,y-4*k),control:point(x+80*k,y-14*k))
                p.addLine(to:point(x+123*k,y))
            }
            line(c,x+91*k,y+4,x+132*k,y+4,1.3)
        }
        cloud(sunX-40,148,0.78); cloud(114,56,0.61); cloud(-28,73,0.57)
        for i in 0..<3 {
            let x = sunX-41 + CGFloat(i)*16, y: CGFloat = [104,91,99][i]
            let a: CGFloat = [4.1,6,3.4][i]
            shape(navy,x-a,y-2) { p in
                p.addQuadCurve(to: point(x,y),control:point(x-a*0.25,y-2.5))
                p.addQuadCurve(to: point(x+a,y-3.3),control:point(x+a*0.35,y-3.9))
                p.addQuadCurve(to: point(x,y+2.2),control:point(x+1,y-1.9))
                p.addQuadCurve(to: point(x-a,y-2),control:point(x-1.2,y-1.2))
            }
        }
        // Several receding layers of headland.
        let horizon: CGFloat = 187
        shape(tone(0x72B5AD,0x27576B),w*0.36,189) { p in
            for i in 0...60 {
                let t = CGFloat(i)/60
                let h = 24*t + 10*sin(t*10)*t + 4*sin(t*27)*t + random()*1.7
                p.addLine(to:point(w*(0.36+0.64*t),189-h))
            }
            p.addLine(to:point(w,190))
        }
        shape(tone(0x21898A,0x143E50),w*0.65,189) { p in
            p.addCurve(to: point(w,137),control1:point(w*0.86,181),control2:point(w*0.86,132))
            p.addLine(to:point(w,191))
        }
        shape(tone(0x367F7C,0x123143),0,166) { p in
            p.addQuadCurve(to:point(w*0.28,188),control:point(w*0.065,170))
            p.addLine(to:point(0,190))
        }
        gradient([tone(0x00858B,0x174559),tone(0x33C7BB,0x136470),tone(0xA6E3C6,0x21757E)],horizon,253)
        for _ in 0..<185 {
            let x = random()*w, y = horizon + random()*62
            let glint = abs(x-sunX) < random()*43
            let color = glint ? tone(0xFFE19A,0xFAAF76) : (random()>0.6 ? navy : surf)
            line(color.opacity(glint ? 0.76 : random()*0.4), x, y, x+random()*21+1, y, random()*1.8+0.3)
        }
        // A tiny sloop.
        let b = w*0.535
        line(navy,b,153,b,196,1.25)
        shape(cream,b-1,154) { p in
            p.addQuadCurve(to:point(b-16,191),control:point(b-14,171))
            p.addLine(to:point(b-1,191))
        }
        shape(tone(0xFFAE60,0xEF7B62),b+2,164) { p in p.addLines([point(b+13,191),point(b+2,191)]) }
        shape(navy,b-19,193) { p in p.addLines([point(b+17,193),point(b+9,198),point(b-14,198)]) }
        line(cream,b-23,199,b+23,199,1.3)
        let beach = tone(0xFFFAF0,0x0A2229)
        for (offset,c) in [(CGFloat(-7),surf.opacity(0.7)),(-4,tone(0xF6BF75,0x143E46)),(0,tone(0xFFE1A2,0x15353D)),(12,beach)] {
            shape(c,0,245+offset) { p in
                p.addCurve(to:point(w*0.56,239+offset), control1: point(w*0.17,259+offset), control2: point(w*0.34,237+offset))
                p.addCurve(to:point(w,211+offset),control1:point(w*0.74,239+offset),control2:point(w*0.92,205+offset))
                p.addLine(to:point(w,273)); p.addLine(to:point(0,273))
            }
        }
        // Draw pinnate fronds with individually tapered leaflets along a curved rib.
        func palm(_ x: CGFloat,_ y: CGFloat,_ k: CGFloat) {
            func pt(_ i: CGFloat, _ j: CGFloat) -> CGPoint { point(x + i*k, y + j*k) }
            let trunk = tone(0x245455,0x081F2C)
            shape(trunk, x-4*k,y) { p in
                p.addQuadCurve(to:pt(42,174),control:pt(-1,102))
                p.addLine(to:pt(61,172)); p.addQuadCurve(to:pt(4,0),control:pt(6,104))
            }
            let leaves: [(CGFloat,CGFloat,CGFloat,CGFloat)] = [
                (-119,-9,-78,-56),(-75,-76,-24,-75),(-5,-98,-42,-71),(74,-76,22,-69),
                (113,-12,83,-48),(92,47,72,-3),(43,91,53,32),(-22,75,-40,39),
                (-95,53,-53,-8),(-73,10,-48,-28)
            ]
            for (i,leaf) in leaves.enumerated() {
                let (dx,dy,cx,cy) = leaf
                let shade = [navy, tone(0x006361,0x0B333D), tone(0x08736B,0x10414A)][i % 3]
                func rib(_ t: CGFloat) -> CGPoint {
                    pt(t*((1-t)*2*cx+t*dx),t*((1-t)*2*cy+t*dy))
                }
                var p = Path()
                p.move(to:pt(0,0)); p.addQuadCurve(to:pt(dx,dy),control:pt(cx,cy))
                context.stroke(p,with:.color(shade),lineWidth:k*2.7)
                for j in 0..<18 {
                    let t = CGFloat(j)/19
                    let a = rib(t), end = rib(t+0.12)
                    let length = hypot(end.x-a.x,end.y-a.y)
                    let nx = (end.y-a.y)/max(0.01,length), ny = (a.x-end.x)/max(0.01,length)
                    for side: CGFloat in [-1,1] {
                        let s = (0.72+random()*0.35)*k*(sin(.pi*CGFloat(j+2)/21)*14+4)*side
                        let tip = point(end.x + nx*s + (end.x-a.x)*0.36, end.y + ny*s + abs(s)*0.50)
                        shape(shade,a.x,a.y) { path in
                            path.addQuadCurve(to:tip,control:point(a.x+nx*s*0.83,a.y+ny*s*0.83))
                            path.addQuadCurve(to:rib(t+0.078),control:point(end.x+nx*s*0.55,end.y+ny*s*0.68))
                        }
                    }
                }
            }
        }
        palm(w-20,153,0.47)
        palm(w-55,74,0.94)
        for _ in 0..<21 {
            let x = w-random()*66
            let y = 216+0.018*(x-w+31)*(x-w+31)
            oval(navy,x,y-6,random()*20+9,12)
        }
        // Shore grasses beyond the right edge.
        for _ in 0..<55 {
            let x = w-random()*47, y: CGFloat=224+random()*10
            shape(random()<0.65 ? navy : tone(0x00827A,0x0A3D40), x,y) { p in
                let end = point(x+random()*55-25,y-12-random()*42)
                p.addQuadCurve(to:end,control:point(x,y-22))
                p.addQuadCurve(to:point(x+7,y),control:point(x+7,y-18))
            }
        }
    }
}
