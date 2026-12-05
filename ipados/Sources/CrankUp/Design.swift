import SwiftUI
import UIKit

// CrankUp's own look: warm paper, ink, and one sea-green accent.
// Typography mixes the system face for names with monospaced labels and readouts.
extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
    init(css: String) { self.init(hex: UInt32(css.dropFirst(), radix: 16) ?? 0x999999) }
}

/// Every colour has a light and a dark value; the trait collection picks one.
/// The same tokens drive the Windows and macOS apps.
enum Palette {
    static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: Double = 1) -> Color {
        func ui(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
    static let paper = dynamic(0xECE8E0, 0x171716)
    static let surface = dynamic(0xF8F6F1, 0x1F1F1D)
    static let raised = dynamic(0xFFFFFF, 0x2A2A27)
    static let well = dynamic(0xE4DFD5, 0x2E2E2B)
    static let line = dynamic(0xD6D0C4, 0x363531)
    static let ink = dynamic(0x1C1B19, 0xEDEAE3)
    static let ink2 = dynamic(0x5F5B53, 0xABA79E)
    static let ink3 = dynamic(0x9C968A, 0x78756D)
    static let accent = dynamic(0x0C7F79, 0x3DBDB3)          // sea green
    static let accentSoft = dynamic(0xD4ECE9, 0x16302E)
    static let clip = dynamic(0xD3301F, 0xF0553F)
    static let onInk = dynamic(0xFBF8F3, 0x171716)           // text on ink-filled buttons
    static let onAccent = dynamic(0xFFFFFF, 0x0D1F1D)        // text on accent-filled buttons
    static let disc = dynamic(0xF8F6F1, 0x2C2C29)            // knob face
    static let discEdge = dynamic(0xCFC8BB, 0x4A4943)
    static let shadow = dynamic(0x1C1B19, 0x000000)
    static let glyph = Color(hex: 0x1C1B19)                  // effect glyphs sit on pastel squares in both modes
    static let knob = dynamic(0xFFFFFF, 0xF2EFE9)            // switch knobs stay light in both modes
}

extension Font {
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .monospaced) }
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

/// Small monospaced uppercase label used across the interface.
/// Labels and readouts are sea green across the interface.
struct Caps: View {
    let text: String
    var color = Palette.accent
    var size: CGFloat = 14
    init(_ text: String, color: Color = Palette.accent, size: CGFloat = 14) { self.text = text; self.color = color; self.size = size }
    var body: some View { Text(text.uppercased()).font(.mono(size, .semibold)).tracking(0.9).foregroundStyle(color) }
}

/// Renders without UIKit-backed containers when the window is captured off screen.
struct SnapshotKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var snapshot: Bool { get { self[SnapshotKey.self] } set { self[SnapshotKey.self] = newValue } } }

/// Sheet sizes on iPadOS 18 and later; iPadOS 17 keeps the form sheet.
enum SheetSize { case page, form }
extension View {
    @ViewBuilder func sheetSizing(_ size: SheetSize) -> some View {
        if #available(iOS 18.0, *) {
            if size == .page { presentationSizing(.page) } else { presentationSizing(.form) }
        } else { self }
    }
}

// MARK: Buttons

/// Capsule buttons. Heights follow the 44-point touch guideline closely without changing the look.
struct Pill: ButtonStyle {
    enum Kind { case primary, ink, plain, quiet }
    var kind: Kind = .plain
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, kind: kind, compact: compact)
    }
    private struct PillBody: View {
        let configuration: ButtonStyle.Configuration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false
        var body: some View {
            let lit = hover || configuration.isPressed
            let fill: Color = switch kind {
            case .primary: Palette.accent
            case .ink: Palette.ink
            case .plain: lit ? Palette.well : Palette.surface
            case .quiet: lit ? Palette.well : .clear
            }
            let text: Color = kind == .primary ? Palette.onAccent : kind == .ink ? Palette.onInk : Palette.ink
            configuration.label
                .font(.ui(compact ? 13 : 14, .semibold))
                .foregroundStyle(text)
                .padding(.horizontal, compact ? 12 : 18).frame(minWidth: compact ? 34 : 40, minHeight: compact ? 34 : 40)
                .background(Capsule().fill(fill))
                .overlay(Capsule().strokeBorder(kind == .plain ? Palette.line : .clear, lineWidth: 1))
                .opacity(enabled ? (configuration.isPressed && (kind == .primary || kind == .ink) ? 0.75 : 1) : 0.35)
                .contentShape(Capsule())
                .onHover { hover = $0 }
        }
    }
}

// MARK: Shapes

/// SVG path data from the catalogue (M L H V Q T C S Z, absolute), fitted into the frame.
struct Glyph: Shape {
    let data: String
    func path(in rect: CGRect) -> Path {
        let raw = Glyph.parse(data)
        let b = raw.boundingRect
        guard b.width > 0 || b.height > 0 else { return raw }
        let s = min(rect.width / max(b.width, 0.001), rect.height / max(b.height, 0.001))
        let t = CGAffineTransform(translationX: rect.midX - b.midX * s, y: rect.midY - b.midY * s).scaledBy(x: s, y: s)
        return raw.applying(t)
    }
    static func parse(_ d: String) -> Path {
        var tokens: [String] = [], number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for ch in d {
            if ch.isLetter { flush(); tokens.append(String(ch)) }
            else if ch == "," || ch == " " { flush() }
            else if ch == "-" && !number.isEmpty && !number.hasSuffix("e") { flush(); number = "-" }
            else if ch == "." && number.contains(".") { flush(); number = "." }
            else { number.append(ch) }
        }
        flush()
        var path = Path(), i = 0, cmd = "M", cur = CGPoint.zero, start = CGPoint.zero, ctrl: CGPoint?
        func n() -> CGFloat { defer { i += 1 }; return CGFloat(Double(tokens[i]) ?? 0) }
        func pt() -> CGPoint { let x = n(); return CGPoint(x: x, y: n()) }
        func hasNumber() -> Bool { i < tokens.count && Double(tokens[i]) != nil }
        while i < tokens.count {
            if !hasNumber() { cmd = tokens[i]; i += 1; if cmd == "Z" || cmd == "z" { path.closeSubpath(); cur = start; ctrl = nil; continue } }
            guard hasNumber() else { continue }
            switch cmd {
            case "M": cur = pt(); start = cur; path.move(to: cur); cmd = "L"; ctrl = nil
            case "L": cur = pt(); path.addLine(to: cur); ctrl = nil
            case "H": cur.x = n(); path.addLine(to: cur); ctrl = nil
            case "V": cur.y = n(); path.addLine(to: cur); ctrl = nil
            case "Q": let c = pt(); cur = pt(); path.addQuadCurve(to: cur, control: c); ctrl = c
            case "T":
                let c = ctrl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                cur = pt(); path.addQuadCurve(to: cur, control: c); ctrl = c
            case "C": let c1 = pt(), c2 = pt(); cur = pt(); path.addCurve(to: cur, control1: c1, control2: c2); ctrl = c2
            case "S":
                let c1 = ctrl.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let c2 = pt(); cur = pt(); path.addCurve(to: cur, control1: c1, control2: c2); ctrl = c2
            default: i += 1
            }
        }
        return path
    }
}

/// The effect's colour square with its glyph in ink.
struct Swatch: View {
    let type: EffectType
    var size: CGFloat = 30
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(Color(css: type.color))
            .overlay(Glyph(data: type.icon).stroke(Palette.glyph, style: StrokeStyle(lineWidth: max(1.3, size / 20), lineCap: .round, lineJoin: .round))
                .padding(size * 0.24))
            .frame(width: size, height: size)
    }
}

/// The CrankUp mark: a guitar cable that draws a C and ends in a jack plug with a sea-green tip.
struct LogoMark: View {
    var ink = Palette.ink
    var body: some View {
        Canvas { ctx, size in
            // Drawn in the 245 x 169 box of brand/crankup-mark.svg.
            let s = min(size.width / 245, size.height / 169)
            ctx.translateBy(x: (size.width - 245 * s) / 2, y: (size.height - 169 * s) / 2)
            ctx.scaleBy(x: s, y: s)
            var cable = Path()
            let center = CGPoint(x: 78, y: 78), r = 62.0, from = -50.0 * Double.pi / 180
            cable.move(to: CGPoint(x: center.x + r * cos(from), y: center.y + r * sin(from)))
            cable.addArc(center: center, radius: r, startAngle: .radians(from), endAngle: .radians(Double.pi / 2), clockwise: true)
            cable.addLine(to: CGPoint(x: 110, y: 140))
            ctx.stroke(cable, with: .color(ink), style: StrokeStyle(lineWidth: 30, lineCap: .round, lineJoin: .round))
            // The plug: grip, collar, sleeve, insulating ring and tip.
            ctx.fill(Path(roundedRect: CGRect(x: 106, y: 112.4, width: 55.2, height: 55.2), cornerRadius: 8.4), with: .color(ink))
            ctx.fill(Path(roundedRect: CGRect(x: 158.8, y: 120.8, width: 12, height: 38.4), cornerRadius: 2.4), with: .color(ink))
            ctx.fill(Path(CGRect(x: 169.6, y: 129.2, width: 43.2, height: 21.6)), with: .color(Palette.accent))
            ctx.fill(Path(CGRect(x: 211.6, y: 129.2, width: 7.2, height: 21.6)), with: .color(ink))
            var tip = Path()
            tip.move(to: CGPoint(x: 217.6, y: 129.2))
            tip.addLine(to: CGPoint(x: 228.4, y: 129.2))
            tip.addQuadCurve(to: CGPoint(x: 244, y: 140), control: CGPoint(x: 240.4, y: 129.2))
            tip.addQuadCurve(to: CGPoint(x: 228.4, y: 150.8), control: CGPoint(x: 240.4, y: 150.8))
            tip.addLine(to: CGPoint(x: 217.6, y: 150.8))
            tip.closeSubpath()
            ctx.fill(tip, with: .color(Palette.accent))
        }
        .accessibilityHidden(true)
    }
}

// MARK: Controls

/// Flat knob: a sea-green value arc around a paper disc with an ink pointer.
/// Drag up or down; slide the finger sideways while dragging for finer steps.
/// Double-tap restores the default; arrow keys work with a hardware keyboard.
struct Knob: View {
    static let size: CGFloat = 90
    let dial: Dial
    let value: Double
    let set: (Double) -> Void
    /// The unsnapped knob position and the last finger height, while dragging.
    @State private var drag: (position: Double, y: CGFloat)?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 10) {
            Text(dial.name.uppercased()).font(.mono(11, .semibold)).tracking(0.8).foregroundStyle(Palette.accent)
                .multilineTextAlignment(.center).lineLimit(2).frame(height: 28, alignment: .bottom)
            Canvas { ctx, size in Knob.draw(ctx, size: size, fraction: dial.normal(value), focused: focused || drag != nil) }
                .frame(width: Knob.size, height: Knob.size)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    var state = drag ?? (dial.normal(value), g.startLocation.y)
                    // A full turn takes 160 points; moving away sideways makes it up to ten times finer.
                    let sideways = min(540, abs(g.location.x - g.startLocation.x))
                    let scale = 160 * (1 + Double(sideways) / 60)
                    state.position = min(1, max(0, state.position + Double(state.y - g.location.y) / scale))
                    state.y = g.location.y
                    drag = state
                    set(dial.actual(state.position))
                }.onEnded { _ in drag = nil })
                .simultaneousGesture(TapGesture(count: 2).onEnded { set(dial.defaultValue) })
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(.upArrow) { set(value + dial.step); return .handled }
                .onKeyPress(.rightArrow) { set(value + dial.step); return .handled }
                .onKeyPress(.downArrow) { set(value - dial.step); return .handled }
                .onKeyPress(.leftArrow) { set(value - dial.step); return .handled }
                .accessibilityElement().accessibilityLabel(dial.name).accessibilityValue(dial.number(value) + " " + dial.unit)
                .accessibilityAdjustableAction { $0 == .increment ? set(value + dial.step) : set(value - dial.step) }
                .help("Drag up or down. Slide sideways for fine steps. Double-tap: default value.")
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(dial.number(value)).font(.mono(17, .semibold)).foregroundStyle(Palette.accent)
                Text(dial.unit).font(.mono(11.5, .medium)).foregroundStyle(Palette.accent)
            }
            .lineLimit(1).fixedSize()
        }
        .frame(width: 112)
    }

    static func draw(_ ctx: GraphicsContext, size: CGSize, fraction: Double, focused: Bool) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - 4
        func arc(_ to: Double) -> Path {
            var p = Path()
            let a0 = 135.0 * .pi / 180, sweep = 270.0 * .pi / 180 * to
            p.addArc(center: c, radius: r, startAngle: .radians(a0), endAngle: .radians(a0 + sweep), clockwise: false)
            return p
        }
        let stroke = StrokeStyle(lineWidth: 4.5, lineCap: .round)
        ctx.stroke(arc(1), with: .color(Palette.line), style: stroke)
        if fraction > 0.002 { ctx.stroke(arc(min(1, fraction)), with: .color(Palette.accent), style: stroke) }
        let disc = Path(ellipseIn: CGRect(x: c.x - r + 12, y: c.y - r + 12, width: 2 * (r - 12), height: 2 * (r - 12)))
        var shadow = ctx
        shadow.addFilter(.shadow(color: Palette.shadow.opacity(0.22), radius: 4, x: 0, y: 3))
        shadow.fill(disc, with: .color(Palette.disc))
        ctx.stroke(disc, with: .color(focused ? Palette.ink : Palette.discEdge), lineWidth: focused ? 1.5 : 1)
        let a = CGFloat((135 + 270 * fraction) * .pi / 180), inner = r - 12
        var pointer = Path()
        pointer.move(to: CGPoint(x: c.x + cos(a) * inner * 0.25, y: c.y + sin(a) * inner * 0.25))
        pointer.addLine(to: CGPoint(x: c.x + cos(a) * inner * 0.78, y: c.y + sin(a) * inner * 0.78))
        ctx.stroke(pointer, with: .color(Palette.ink), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }
}

/// Segmented level meter from -60 to 0 dBFS.
struct Meter: View {
    let label: String
    let db: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Caps(label)
                Spacer()
                Text(db <= -60 ? "−∞ dB" : String(format: "%.1f dB", db).replacingOccurrences(of: "-", with: "−"))
                    .font(.mono(11.5)).foregroundStyle(Palette.accent)
            }
            Canvas { ctx, size in
                let count = 32, gap: CGFloat = 2
                let w = (size.width - gap * CGFloat(count - 1)) / CGFloat(count)
                for k in 0..<count {
                    let threshold = -60 + 60 * Double(k) / Double(count - 1)
                    let lit = db >= threshold && db > -60
                    let color: Color = !lit ? Palette.line : threshold >= -1 ? Palette.clip : threshold >= -9 ? Palette.accent : Palette.ink
                    ctx.fill(Path(roundedRect: CGRect(x: CGFloat(k) * (w + gap), y: 0, width: w, height: size.height), cornerRadius: 1.5), with: .color(color))
                }
            }
            .frame(height: 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) level")
        .accessibilityValue(db <= -60 ? "Silent" : String(format: "%.0f decibels", db))
    }
}

/// Horizontal fader for the master level. It moves with the finger from where the drag starts,
/// so a stray touch never jumps the level.
struct Fader: View {
    let value: Double, range: ClosedRange<Double>
    let set: (Double) -> Void
    @State private var origin: Double?
    var body: some View {
        GeometryReader { geo in
            let thumb: CGFloat = 22
            let span = range.upperBound - range.lowerBound
            let f = (value - range.lowerBound) / span
            let x = CGFloat(f) * (geo.size.width - thumb) + thumb / 2
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.line).frame(height: 4)
                Capsule().fill(Palette.ink).frame(width: x, height: 4)
                Circle().fill(Palette.surface).overlay(Circle().strokeBorder(Palette.ink, lineWidth: 2))
                    .frame(width: thumb, height: thumb).offset(x: x - thumb / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let start = origin ?? value
                if origin == nil { origin = start }
                let moved = Double(g.translation.width / max(1, geo.size.width - thumb)) * span
                set(min(range.upperBound, max(range.lowerBound, start + moved)))
            }.onEnded { _ in origin = nil })
        }
        .frame(height: 32)
        .accessibilityElement()
        .accessibilityLabel("Master")
        .accessibilityValue(String(format: "%.1f decibels", value))
        .accessibilityAdjustableAction { set(value + ($0 == .increment ? 0.5 : -0.5)) }
    }
}

/// Rounded switch: a light knob that slides onto the accent track when on, in both appearances.
struct Switch: View {
    let on: Bool
    let label: String
    let toggle: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                ZStack(alignment: on ? .trailing : .leading) {
                    Capsule().fill(on ? Palette.accent : hover ? Palette.line : Palette.well)
                        .overlay(Capsule().strokeBorder(on ? Palette.accent : Palette.line, lineWidth: 1))
                        .frame(width: 50, height: 28)
                    Circle().fill(Palette.knob).frame(width: 22, height: 22)
                        .shadow(color: .black.opacity(0.28), radius: 1.5, y: 1)
                        .padding(3)
                }
                Text(label).font(.ui(14, .semibold)).foregroundStyle(on ? Palette.ink : Palette.ink2)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: on)
        .accessibilityValue(on ? "On" : "Bypassed")
    }
}

/// A small "i" that shows a description in a popover.
struct InfoButton: View {
    let text: String
    var help = "About this effect"
    @State private var shown = false
    @State private var hover = false
    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info").font(.system(size: 12, weight: .bold))
                .foregroundStyle(shown || hover ? Palette.ink : Palette.ink2)
                .frame(width: 28, height: 28)
                .background(Circle().fill(shown ? Palette.well : hover ? Palette.well.opacity(0.6) : .clear))
                .overlay(Circle().strokeBorder(shown || hover ? Palette.ink2 : Palette.ink3, lineWidth: 1.5))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-8)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
        .popover(isPresented: $shown, arrowEdge: .top) {
            Text(text).font(.ui(14)).foregroundStyle(Palette.ink).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(18)
                .presentationCompactAdaptation(.popover)
                .presentationBackground(Palette.paper)
        }
    }
}
