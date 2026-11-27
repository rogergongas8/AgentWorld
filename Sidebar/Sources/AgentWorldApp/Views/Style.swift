import AgentWorldArt
import AgentWorldKit
import AppKit
import SwiftUI
import TerminalUI

/// The app's look: a terminal at night. Dark surfaces, monospaced type,
/// the same accent colors as the terminal sidebar.
enum Palette {
    /// How see-through the window is, 0 (solid) to 1 (glass). Set from Settings; the surfaces
    /// below let the blurred desktop through in proportion, the larger ones the most so the
    /// cards and the text on them stay legible.
    nonisolated(unsafe) static var glass = 0.0
    /// Off by default: crisp vector studio marks. Turn on in Settings › Appearance for retro pixel characters.
    nonisolated(unsafe) static var showsPixelAvatars = false

    /// A surface of the solid look that, with glass, lets the desktop through and lifts toward
    /// white: frosted glass catches light, it doesn't just get darker. Nothing changes at 0.
    private static func surface(_ hex: UInt32, _ translucency: Double, lift: Double = 0) -> Color {
        let rgb = RGB(hex: hex)
        let mix = lift * glass
        func channel(_ value: UInt8) -> Double { (Double(value) + (255 - Double(value)) * mix) / 255 }
        return Color(.sRGB, red: channel(rgb.r), green: channel(rgb.g), blue: channel(rgb.b), opacity: 1 - translucency * glass)
    }

    static var background: Color { surface(0x0B0C10, 0.62) }
    static var panel: Color { surface(0x101218, 0.55, lift: 0.02) }
    static var raised: Color { surface(0x161922, 0.45, lift: 0.06) }
    static var hover: Color { surface(0x1D212C, 0.30, lift: 0.09) }
    static var selected: Color { surface(0x252A37, 0.25, lift: 0.13) }
    /// Hairlines: crisp translucent light edge, adapting cleanly to glass.
    static var border: Color { Color.white.opacity(0.08 + 0.08 * glass) }
    static var borderStrong: Color { Color.white.opacity(0.15 + 0.10 * glass) }
    /// Subtle specular top-to-bottom rim for cards and floating surfaces.
    static var cardRim: LinearGradient {
        LinearGradient(colors: [Color.white.opacity(0.12 + 0.08 * glass), Color.white.opacity(0.04 + 0.04 * glass)],
                       startPoint: .top, endPoint: .bottom)
    }
    static let terminalBackgroundRGB = RGB(hex: 0x090A0E)
    static var terminalBackground: Color { Color(rgb: terminalBackgroundRGB).opacity(terminalAlpha) }
    /// The terminal's background lets less through than the chrome: it carries the text you read most.
    static var terminalAlpha: Double { 1 - 0.5 * glass }

    static let text = Color(rgb: RGB(hex: 0xD2D7E0))
    static let cream = Color(rgb: RGB(hex: 0xF4F5F7))
    static let muted = Color(rgb: RGB(hex: 0x939CAC))
    static let faint = Color(rgb: RGB(hex: 0x6E7789))
    static let claude = Color(rgb: Theme.claude)
    /// The app's own highlight: the focus line, links, the selected tab. Provider-neutral blue unless
    /// you pick another in Settings.
    nonisolated(unsafe) static var accentChoice = Accent.blue
    static var accent: Color { Color(rgb: accentChoice.rgb) }
    static let live = Color(rgb: RGB(hex: 0x34D399))
    static let warning = Color(rgb: RGB(hex: 0xF5B041))
    static let error = Color(rgb: RGB(hex: 0xF87171))
    static let skill = Color(rgb: RGB(hex: 0xE879A8))
    static let agent = Color(rgb: RGB(hex: 0xF59E56))
    static let mcp = Color(rgb: RGB(hex: 0xA78BFA))
}

/// The highlight colors Settings offers.
enum Accent: String, CaseIterable, Identifiable {
    case blue, graphite, orange, green, violet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blue: "Blue"
        case .graphite: "Graphite"
        case .orange: "Copper"
        case .green: "Emerald"
        case .violet: "Violet"
        }
    }

    var rgb: RGB {
        switch self {
        case .blue: RGB(hex: 0x60A5FA)
        case .graphite: RGB(hex: 0xCBD5E1)
        case .orange: RGB(hex: 0xE5895C)
        case .green: RGB(hex: 0x34D399)
        case .violet: RGB(hex: 0xA78BFA)
        }
    }
}

extension Color {
    init(rgb: RGB) {
        self.init(.sRGB, red: Double(rgb.r) / 255, green: Double(rgb.g) / 255, blue: Double(rgb.b) / 255, opacity: 1)
    }
}

extension NSColor {
    convenience init(rgb: RGB) {
        self.init(srgbRed: CGFloat(rgb.r) / 255, green: CGFloat(rgb.g) / 255, blue: CGFloat(rgb.b) / 255, alpha: 1)
    }
}

extension Font {
    /// Interface text: the system's own face (a touch larger, it sets narrower), or the
    /// monospaced one of the terminal look. Set from Settings.
    nonisolated(unsafe) static var cleanInterface = true

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        cleanInterface ? .system(size: size + 0.5, weight: weight, design: .default) : .system(size: size, weight: weight, design: .monospaced)
    }

    /// Code, paths and anything measured in characters: monospaced whatever the look.
    static func code(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension TerminalSession.Status.Tone {
    var color: Color {
        switch self {
        case .busy: Palette.live
        case .needsYou: Palette.warning
        case .idle: Palette.faint
        case .ended: Palette.error.opacity(0.7)
        }
    }
}

// MARK: - Pixel art

extension PixelCanvas {
    /// The pixels as a crisp image, each pixel repeated `factor`×`factor`
    /// times so no scaling step can blur it (transparent where nothing is drawn).
    func cgImage(factor: Int = 1) -> CGImage? {
        guard width > 0, height > 0, factor > 0 else { return nil }
        let outWidth = width * factor, outHeight = height * factor
        var bytes = [UInt8](repeating: 0, count: outWidth * outHeight * 4)
        for y in 0..<outHeight {
            for x in 0..<outWidth {
                guard let color = self[x / factor, y / factor] else { continue }
                let i = (y * outWidth + x) * 4
                bytes[i] = color.r
                bytes[i + 1] = color.g
                bytes[i + 2] = color.b
                bytes[i + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: outWidth, height: outHeight, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: outWidth * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// A pixel canvas scaled up with hard edges.
struct PixelImage: View {
    let canvas: PixelCanvas
    /// Screen points per pixel.
    var scale: CGFloat = 3

    var body: some View {
        // Rendered at the screen's pixel size (2× on Retina), shown 1:1.
        if let image = canvas.cgImage(factor: max(1, Int((scale * 2).rounded()))) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: CGFloat(canvas.width) * scale, height: CGFloat(canvas.height) * scale)
        }
    }
}

/// A character's face, gently animated (idle breathing, waving when active,
/// working when busy).
struct FaceView: View {
    let figure: CharacterFigure
    var scale: CGFloat = 3
    var waving = false
    var busy = false
    var sleeping = false
    var seed = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.15)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let pose = busy ? Animator.pose(status: .running, elapsed: 1, t: t, seed: seed, recentError: false)
                : waving ? Animator.waving(t: t)
                : Animator.pose(status: .idle, elapsed: sleeping ? Animator.sleepAfter + 1 : 0, t: t, seed: seed, recentError: false)
            PixelImage(canvas: Face.render(figure, pose: pose), scale: scale)
        }
    }
}

/// A full-body portrait for profile headers.
struct PortraitView: View {
    let figure: CharacterFigure
    var scale: CGFloat = 5
    var busy = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.12)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let pose = busy ? Animator.pose(status: .running, elapsed: 1, t: t, seed: 1, recentError: false) : Animator.waving(t: t)
            PixelImage(canvas: Self.canvas(figure, pose: pose), scale: scale)
        }
    }

    static func canvas(_ figure: CharacterFigure, pose: Pose) -> PixelCanvas {
        let size = figure.size
        var pixels = PixelCanvas(width: size.width + 3, height: size.height + 3)
        CharacterPainter.draw(figure, on: &pixels, x: 1, ground: pixels.height - 1, pose: pose)
        return pixels
    }
}

extension CharacterFigure {
    var isClaude: Bool {
        if case .claude = self { return true }
        return false
    }
}

extension Provider {
    var swiftColor: Color { Color(rgb: color) }

    /// Crisp geometric SF Symbol representing each CLI in Studio Pro mode.
    var symbol: String {
        switch id {
        case "claude": "asterisk"
        case "codex": "hexagon"
        case "gemini": "sparkle"
        case "kimi": "moon.stars"
        case "grok": "bolt.horizontal"
        case "opencode": "chevron.left.forwardslash.chevron.right"
        case "cursor": "cursorarrow.rays"
        case "kiro": "cube"
        case "terminal": "terminal"
        default: "terminal"
        }
    }

    var monogram: String {
        switch id {
        case "claude": "CC"
        case "codex": "CX"
        case "gemini": "GM"
        case "kimi": "KM"
        case "grok": "GK"
        case "opencode": "OC"
        case "cursor": "CR"
        case "kiro": "KR"
        case "terminal": ">_"
        default: String(name.prefix(2)).uppercased()
        }
    }
}

/// Crisp vector identity mark for a CLI provider (or its pixel face if `showsPixelAvatars` is on).
struct ProviderMark: View {
    let provider: Provider
    var size: CGFloat = 14
    var busy = false
    var waving = false
    var sleeping = false
    var framed = false
    var seed = 0

    var body: some View {
        if Palette.showsPixelAvatars {
            FaceView(figure: provider.figure, scale: max(1.4, size / 5.5), waving: waving, busy: busy, sleeping: sleeping, seed: seed)
        } else {
            let tint: Color = sleeping ? Palette.faint : provider.swiftColor
            let glyph = Image(systemName: provider.symbol)
                .font(.system(size: framed ? size * 0.44 : size * 0.85, weight: .semibold))
                .foregroundStyle(framed ? tint : (waving ? Palette.cream : tint))
            if framed {
                glyph
                    .frame(width: size, height: size)
                    .background(
                        RoundedRectangle(cornerRadius: max(6, size * 0.23), style: .continuous)
                            .fill(tint.opacity(sleeping ? 0.06 : 0.11))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: max(6, size * 0.23), style: .continuous)
                            .stroke(tint.opacity(sleeping ? 0.14 : 0.28), lineWidth: 1)
                    )
            } else {
                glyph.frame(width: size + 2, height: size + 2)
            }
        }
    }
}

/// Crisp 2-letter uppercase monogram tile for a custom subagent (or its pixel face when enabled).
struct AgentMark: View {
    let name: String
    var size: CGFloat = 28
    var busy = false
    var waving = false
    var accent: Color = Palette.agent

    var body: some View {
        if Palette.showsPixelAvatars {
            FaceView(figure: .crew(CharacterLook(name: name)), scale: max(1.8, size / 11), waving: waving, busy: busy)
        } else {
            Text(Self.initials(for: name))
                .font(.code(max(8.5, size * 0.36), .semibold))
                .foregroundStyle(waving ? Palette.cream : accent)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: max(5, size * 0.25), style: .continuous).fill(accent.opacity(waving ? 0.20 : 0.12)))
                .overlay(RoundedRectangle(cornerRadius: max(5, size * 0.25), style: .continuous).stroke(accent.opacity(waving ? 0.45 : 0.24), lineWidth: 1))
        }
    }

    static func initials(for name: String) -> String {
        let parts = name.split { $0 == "-" || $0 == "_" || $0 == " " || $0 == "." }.filter { !$0.isEmpty }
        if parts.count >= 2 {
            return (String(parts[0].prefix(1)) + String(parts[1].prefix(1))).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }
}

// MARK: - Small building blocks

/// A section's title: plain words in the clean look, "── WORKSPACES ────" in the terminal one.
struct SectionTitle: View {
    let title: String
    var color: Color = Palette.muted
    var trailing: AnyView? = nil

    var body: some View {
        HStack(spacing: 8) {
            if Font.cleanInterface {
                Text(title)
                    .font(.mono(11.5, .semibold))
                    .foregroundStyle(color)
                Spacer(minLength: 0)
            } else {
                Text(title.uppercased())
                    .font(.mono(10.5, .semibold))
                    .foregroundStyle(color)
                    .tracking(1.2)
                Rectangle().fill(Palette.border).frame(height: 1)
            }
            if let trailing { trailing }
        }
    }
}

/// A rounded, hover-aware surface with subtle specular edge lighting.
struct HoverCard<Content: View>: View {
    var selected = false
    var accent: Color = Palette.accent
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        content
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Palette.selected : hovering ? Palette.hover : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? accent.opacity(0.7) : hovering ? Palette.borderStrong : Palette.border, lineWidth: 1))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

/// Motion tokens following Emil Kowalski's design-engineering criteria:
/// fast, crisp custom ease-out curves for UI feedback; never animate 100×/day keyboard shortcuts.
enum StudioMotion {
    /// Strong ease-out (`cubic-bezier(0.23, 1, 0.32, 1)`) for responsive UI transitions.
    static let easeOut = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.18)
    /// Tactile press / micro-state feedback.
    static let fast = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.12)
}

/// Tactile press feedback (`scale(0.975)` on active press) so buttons and interactive surfaces feel responsive.
struct StudioPressStyle: ButtonStyle {
    var scale: CGFloat = 0.975

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(StudioMotion.fast, value: configuration.isPressed)
    }
}

/// A crisp keyboard shortcut keycap chip.
struct Keycap: View {
    let text: String

    var body: some View {
        Text(text)
            .fixedSize()
            .font(.code(9.5, .medium))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
}

extension View {
    /// Unified elevated chrome for floating sheets (Palette, Map, Memory, Diff, Commit, Kit).
    func studioSheet(cornerRadius: CGFloat = 14) -> some View {
        background(Palette.panel)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(Palette.cardRim, lineWidth: 1))
            .shadow(color: .black.opacity(0.55), radius: 36, y: 14)
    }
}

/// Calm obsidian segmented control matching the studio palette instead of bright system-blue pills.
struct StudioSegment<Value: Hashable, Label: View>: View {
    let options: [(value: Value, label: () -> Label)]
    @Binding var selection: Value

    init(selection: Binding<Value>, options: [(Value, () -> Label)]) {
        self._selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let active = selection == option.value
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { selection = option.value }
                } label: {
                    option.label()
                        .font(.mono(11, active ? .semibold : .medium))
                        .foregroundStyle(active ? Palette.cream : Palette.muted)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(active ? Palette.selected : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7.5, style: .continuous).fill(Palette.background))
        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(Palette.border, lineWidth: 1))
    }
}

struct StatusDot: View {
    let tone: TerminalSession.Status.Tone
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(tone.color)
            .frame(width: 7, height: 7)
            .opacity(tone == .busy && pulse ? 0.35 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever()) { pulse = true }
            }
    }
}
