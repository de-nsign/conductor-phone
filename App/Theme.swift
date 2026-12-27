import SwiftUI
import CoreText

enum Theme {
    static let bg = duo(0xFFFFFF, 0x0E0E0E)
    static let text = duo(0x211E1C, 0xFFFFFF)
    static let body = duo(0x2C2826, 0xCDCDCD)
    static let dim = duo(0x766F6B, 0xA8A8A8)
    static let faint = duo(0x8E8885, 0x6A6A6A)
    static let bubble = duo(0xF3F2F1, 0x262626)
    static let card = duo(0xF8F7F6, 0x1C1C1C)
    static let sheet = duo(0xF8F7F6, 0x171717)
    static let sheetCard = duo(0xFFFFFF, 0x262626)
    static let line = duo(0xEAE8E6, 0xFFFFFF, darkAlpha: 0.08)
    static let codeBg = ink(0.08)
    static let link = duo(0x2463EB, 0x6FB1FF)
    static let green = duo(0x16A249, 0x1DA34C)
    static let yellow = duo(0xB89900, 0xF7CC1D)
    static let red = duo(0xDC2828, 0xF25C54)
    static let purple = Color(hex: 0x707CF7)
    static let orange = Color(hex: 0xFF9500)

    static let row = duo(0x14100F, 0xFFFFFF, alpha: 0.6, darkAlpha: 0.6)
    static let rowNew = duo(0x14100F, 0xFFFFFF, alpha: 0.8, darkAlpha: 0.9)
    static let gridNew = duo(0x2C2826, 0xEAE8E6)
    static let idle = duo(0x14100F, 0xFFFFFF, alpha: 0.192, darkAlpha: 0.192)

    static let solid = duo(0x2C2826, 0xFFFFFF), onSolid = duo(0xFFFFFF, 0x000000)
    static let solidOff = duo(0xEAE8E6, 0x5A5A5A), onSolidOff = duo(0xA5A09C, 0x2A2A2A)

    static func ink(_ a: Double) -> Color { duo(0x14100F, 0xFFFFFF, alpha: a * 0.7, darkAlpha: a) }

    static func duo(_ light: UInt32, _ dark: UInt32, alpha: Double = 1, darkAlpha: Double = 1) -> Color {
        let l = UIColor(hex: light, alpha: alpha), d = UIColor(hex: dark, alpha: darkAlpha)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? l : d })
    }

    static func tone(_ used: Int?) -> Color {
        guard let used else { return dim }
        return used >= 90 ? red : used >= 70 ? yellow : text
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
    }
}

enum Fonts {
    static var mono = "Menlo"
    static var hasInter = false

    static func register() {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            guard let p = CGDataProvider(url: url as CFURL), let f = CGFont(p), let name = f.postScriptName as String? else { continue }
            if name.hasPrefix("Inter-") { hasInter = true }
            if name.lowercased().contains("mono") { mono = name }
        }
        let nav = UINavigationBar.appearance()
        if let big = UIFont(name: "Inter-Bold", size: 34) { nav.largeTitleTextAttributes = [.font: big] }
        if let small = UIFont(name: "Inter-SemiBold", size: 17) { nav.titleTextAttributes = [.font: small] }
    }
}

extension Font {
    static func ui(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font {
        guard Fonts.hasInter else { return .system(size: size, weight: w) }
        let name = switch w {
        case .bold, .heavy, .black: "Inter-Bold"
        case .semibold: "Inter-SemiBold"
        case .medium: "Inter-Medium"
        default: "Inter-Regular"
        }
        return .custom(name, size: size)
    }
    static func mono(_ size: CGFloat) -> Font { .custom(Fonts.mono, size: size) }
}

struct MatrixIcon: View {
    var state: TabState
    var unread = false
    var size: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Group {
            if state == .ask {
                Image("Question").renderingMode(.template).resizable().frame(width: size * 7 / 8, height: size * 7 / 8).foregroundStyle(Theme.row)
            } else if (state == .working || state == .waiting) && !still {
                TimelineView(.animation(minimumInterval: 1 / 20)) { t in
                    Canvas { ctx, sz in draw(&ctx, sz, t.date.timeIntervalSinceReferenceDate) }
                }
            } else {
                Canvas { ctx, sz in draw(&ctx, sz, nil) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel([state.text, unread ? "непрочитано" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func draw(_ ctx: inout GraphicsContext, _ sz: CGSize, _ now: Double?) {
        let u = sz.width / 16
        let base = state == .working ? Theme.text.opacity(0.16) : state == .waiting ? Theme.dim.opacity(0.3)
            : state == .error ? Theme.red.opacity(0.32) : unread ? Theme.gridNew : Theme.idle
        let hot: Set<Int> = [0, 3, 5, 6, 9, 10, 12, 15]
        for i in 0..<16 {
            let r = CGRect(x: (2.5 + Double(i % 4) * 3) * u, y: (2.5 + Double(i / 4) * 3) * u, width: 1.5 * u, height: 1.5 * u)
            ctx.fill(Path(r), with: .color(state == .error && hot.contains(i) ? Theme.red : base))
        }
        if state == .waiting {
            for i in 0..<16 {
                let row = i / 4
                var a = row == 1 ? 1.0 : 0
                if let now {
                    let late = Double((4 - row) % 4) * .pi / 2 / 3.2
                    a = Self.steep(Self.wave(((now + late) / 1.9635).truncatingRemainder(dividingBy: 1)), 0.45, 0.8)
                }
                let r = CGRect(x: (2.5 + Double(i % 4) * 3) * u, y: (2.5 + Double(row) * 3) * u, width: 1.5 * u, height: 1.5 * u)
                ctx.fill(Path(r), with: .color(Theme.text.opacity(a)))
            }
            return
        }
        guard state == .working else { return }
        let fixed: Set<Int> = [2, 8, 13, 17, 24, 31, 35, 40, 46]
        for e in 0..<49 {
            var a: Double
            if let now {
                let n = Double((e * 23 + 11) % 49) / 49, dur = 1.15 + Double((e * 17 + 5) % 13) / 13
                let ph = ((now / dur) + n).truncatingRemainder(dividingBy: 1)
                a = ph < 0.5 ? ph * 2 : (1 - ph) * 2
                a = Self.steep(a, 0.55, 0.8)
            } else { a = fixed.contains(e) ? 1 : 0 }
            if a < 0.03 { continue }
            let r = CGRect(x: (2.5 + Double(e % 7) * 1.5) * u, y: (2.5 + Double(e / 7) * 1.5) * u, width: 1.5 * u, height: 1.5 * u)
            ctx.fill(Path(r), with: .color(Theme.text.opacity(a)))
        }
    }
}

extension MatrixIcon {

    static func wave(_ p: Double) -> Double {
        let q = min(3, Int(p * 4)), t = p * 4 - Double(q)
        let e = (q % 2 == 0 ? UnitCurve.easeOut : UnitCurve.easeIn).value(at: t)
        let from = [0.5, 1, 0.5, 0][q], to = [1, 0.5, 0, 0.5][q]
        return from + (to - from) * e
    }

    static func steep(_ a: Double, _ lo: Double, _ hi: Double) -> Double {
        let x = min(1, max(0, (a - lo) / (hi - lo)))
        return x * x * (3 - 2 * x)
    }
}

struct WaitingDots: View {
    var size: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var still
    private static let peak: [Double] = [4, 16, 28, 88, 0, 40, 76, 64, 52], half: [Double] = [12, 16, 12, 16, 0, 16, 12, 16, 12]
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
            Canvas { ctx, sz in
                let u = sz.width / 240
                let f = (t.date.timeIntervalSinceReferenceDate * 60).truncatingRemainder(dividingBy: 96)
                for i in 0..<9 where i != 4 {
                    var k = 0.6
                    if !still {
                        var d = f - Self.peak[i]
                        if d > 48 { d -= 96 }; if d < -48 { d += 96 }
                        let x = d / Self.half[i]
                        if abs(x) >= 1 { continue }
                        k = x < 0 ? Self.up.value(at: 1 + x) : 1 - Self.down.value(at: x)
                    }
                    let w = 40 * k * u, cx = (50 + 70 * Double(i % 3)) * u, cy = (50 + 70 * Double(i / 3)) * u
                    ctx.fill(Path(ellipseIn: CGRect(x: cx - w / 2, y: cy - w / 2, width: w, height: w)), with: .color(Theme.dim))
                }
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
    private static let up = UnitCurve.bezier(startControlPoint: .init(x: 0.167, y: 0), endControlPoint: .init(x: 0.1, y: 1))
    private static let down = UnitCurve.bezier(startControlPoint: .init(x: 0.9, y: 0), endControlPoint: .init(x: 0.833, y: 1))
}

struct GlassCircle: View {
    var icon: String
    var size: CGFloat = 44
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.text)
                .frame(width: size, height: size)
        }
        .glassEffect(.regular.interactive(), in: .circle)
    }
}

struct ClaudeIcon: View {
    var size: CGFloat = 20
    var body: some View {
        Canvas { ctx, sz in
            let k = sz.width / 24
            var p = Path()
            let body: [(CGFloat, CGFloat)] = [(20.998, 10.949), (24, 10.949), (24, 14.051), (21, 14.051), (21, 17.079), (19.513, 17.079), (19.513, 20), (18, 20),
                (18, 17.079), (16.513, 17.079), (16.513, 20), (15, 20), (15, 17.079), (9, 17.079), (9, 20), (7.488, 20), (7.488, 17.079), (6, 17.079), (6, 20),
                (4.487, 20), (4.487, 17.079), (3, 17.079), (3, 14.05), (0, 14.05), (0, 10.95), (3, 10.95), (3, 5), (20.998, 5)]
            p.addLines(body.map { CGPoint(x: $0.0 * k, y: $0.1 * k) }); p.closeSubpath()
            p.addRect(CGRect(x: 6 * k, y: 8.102 * k, width: 1.488 * k, height: 2.847 * k))
            p.addRect(CGRect(x: 16.51 * k, y: 8.102 * k, width: 1.49 * k, height: 2.847 * k))
            ctx.fill(p, with: .color(Color(hex: 0xD97757)), style: FillStyle(eoFill: true))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
