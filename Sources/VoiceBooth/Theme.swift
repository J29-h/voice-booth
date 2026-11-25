import AppKit
import SwiftUI

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255,
                  opacity: 1)
    }
}

enum Theme {
    static let night = Color(hex: "#101020")
    static let night2 = Color(hex: "#1B1B36")
    static let purple = Color(hex: "#7928CA")
    static let pink = Color(hex: "#FF2D95")
    static let cyan = Color(hex: "#00E5FF")
    static let paper = Color(hex: "#FFF4DF")
    static let yellow = Color(hex: "#FFD84D")
    static let green = Color(hex: "#4ADE80")
    static let ink = Color(hex: "#0B0B14")

    /// Colours offered for characters (cycled for new ones).
    static let palette = ["#FF2D95", "#00E5FF", "#FFD84D", "#A78BFA", "#4ADE80", "#FF8A3D", "#F472B6", "#60A5FA"]

    private static let hasImpact = NSFont(name: "Impact", size: 12) != nil

    /// Chunky comic headline face (Impact ships with macOS; falls back to heavy rounded).
    static func title(_ size: CGFloat) -> Font {
        hasImpact ? .custom("Impact", size: size) : .system(size: size, weight: .black, design: .rounded)
    }

    /// Hand-lettered face for little notes.
    static func hand(_ size: CGFloat) -> Font { .custom("Marker Felt", size: size) }
}

/// Navy page with a faint halftone dot grid.
struct DotBackground: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 18
            var y: CGFloat = 0
            var row = 0
            while y < size.height + step {
                var x: CGFloat = row.isMultiple(of: 2) ? 0 : step / 2
                while x < size.width + step {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1.4, y: y - 1.4, width: 2.8, height: 2.8)),
                             with: .color(.white.opacity(0.06)))
                    x += step
                }
                y += step
                row += 1
            }
        }
        .background(Theme.night)
    }
}

/// A comic panel: flat fill, thick ink border and a hard offset shadow.
struct InkCard: ViewModifier {
    var fill: Color
    var shadow: Color = Theme.ink
    var radius: CGFloat = 14
    var offset: CGFloat = 6
    var line: CGFloat = 3

    func body(content: Content) -> some View {
        content.background(
            ZStack {
                RoundedRectangle(cornerRadius: radius).fill(shadow).offset(x: offset, y: offset)
                RoundedRectangle(cornerRadius: radius).fill(fill)
                RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.ink, lineWidth: line)
            }
        )
    }
}

extension View {
    func inkCard(_ fill: Color, shadow: Color = Theme.ink, radius: CGFloat = 14, offset: CGFloat = 6, line: CGFloat = 3) -> some View {
        modifier(InkCard(fill: fill, shadow: shadow, radius: radius, offset: offset, line: line))
    }
}

/// Chunky button that "presses into" its shadow.
struct ComicButtonStyle: ButtonStyle {
    var fill: Color
    var text: Color = Theme.ink
    var size: CGFloat = 15

    func makeBody(configuration: Configuration) -> some View {
        ComicButtonBody(configuration: configuration, fill: fill, text: text, size: size)
    }

    private struct ComicButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let fill: Color
        let text: Color
        let size: CGFloat
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let pressed = configuration.isPressed
            configuration.label
                .font(Theme.title(size))
                .foregroundStyle(text)
                .padding(.horizontal, size * 0.9)
                .padding(.vertical, size * 0.5)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 10).fill(Theme.ink)
                            .offset(x: pressed ? 1 : 4, y: pressed ? 1 : 4)
                        RoundedRectangle(cornerRadius: 10).fill(fill)
                        RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.ink, lineWidth: 2.5)
                    }
                )
                .offset(x: pressed ? 3 : 0, y: pressed ? 3 : 0)
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
    }
}

/// Small rotated "sticker" label.
struct Sticker: View {
    var text: String
    var fill: Color
    var textColor: Color = Theme.ink
    var angle: Double = -3

    var body: some View {
        Text(text)
            .font(Theme.title(14))
            .foregroundStyle(textColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .inkCard(fill, radius: 6, offset: 3, line: 2)
            .rotationEffect(.degrees(angle))
    }
}
