import AppKit
import SwiftUI

/// The colors and lettering of the logo. See brand/README.md.
enum Brand {
    static let burgundy = Color(nsColor: rgb(0x4A1F2B))
    static let cream = Color(nsColor: rgb(0xF8F2EA))
    static let honey = Color(nsColor: rgb(0xE3B27A))

    // These follow the Mac's light or dark appearance.
    static let page = pair(0xF8F2EA, 0x1E1215)
    static let card = pair(0xFFFDFA, 0x2D1B20)
    static let ink = pair(0x4A1F2B, 0xF8F2EA)
    static let softInk = pair(0x7A5A5F, 0xC9B4AE)
    static let line = pair(0xE2D3C8, 0x4B3238)
    /// For small highlighted text, such as "Skipped".
    static let highlight = pair(0x96582A, 0xE3B27A)
    static let accent = pair(0x7A2E42, 0xB4566E) // the same as AccentColor in Resources/Assets.xcassets
    static let action = pair(0x4A1F2B, 0x7A2E42)

    /// The lettering of "SERMON". Without the font, as in tests, the Mac's own is used.
    static func title(_ size: CGFloat) -> Font { .custom("Marcellus-Regular", fixedSize: size) }
    /// The lettering of "RECORD", for a few words in capitals.
    static func capitals(_ size: CGFloat) -> Font { .custom("JosefinSans-SemiBold", fixedSize: size) }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light) })
    }
}

extension View {
    /// The look of a whole window or sheet.
    func branded() -> some View {
        foregroundStyle(Brand.ink)
            .tint(Brand.accent)
            .buttonStyle(BrandButtonStyle())
            .scrollContentBackground(.hidden)
            .background(Brand.page)
    }

    /// Without this, a link would look like a button.
    func brandLink() -> some View { buttonStyle(.plain).foregroundStyle(Brand.highlight).underline() }

    func card() -> some View {
        background(Brand.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Brand.line) }
    }
}

struct BrandButtonStyle: ButtonStyle {
    var isMain = false
    @Environment(\.controlSize) private var size
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: size == .small ? 6 : 8)
        configuration.label
            .font(.system(size: size == .small ? 11 : 13, weight: .medium)).lineLimit(1)
            .foregroundStyle(isMain ? Brand.cream : configuration.role == .destructive ? Color.red : Brand.ink)
            .padding(.horizontal, size == .small ? 8 : size == .large ? 13 : 11)
            .padding(.vertical, size == .small ? 3 : size == .large ? 7 : 5)
            .background(isMain ? Brand.action : Brand.card, in: shape)
            .overlay { shape.strokeBorder(isMain ? Color.clear : Brand.line) }
            .overlay { if configuration.isPressed { shape.fill(.black.opacity(0.12)) } }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// The large button on the Record tab. Its double edge is that of the badge in the logo.
struct RecordButtonStyle: ButtonStyle {
    let isRecording: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Brand.capitals(21)).tracking(4)
            .foregroundStyle(isRecording ? Brand.ink : Brand.cream)
            .frame(width: 190, height: 68)
            .background(isRecording ? Brand.card : Brand.action, in: RoundedRectangle(cornerRadius: 14))
            .overlay { if isRecording { RoundedRectangle(cornerRadius: 14).strokeBorder(Brand.ink, lineWidth: 2) } }
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(isRecording ? Brand.ink.opacity(0.5) : Brand.cream.opacity(0.7), lineWidth: 1).padding(5) }
            .overlay { if configuration.isPressed { RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.15)) } }
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// A text field that is as wide as its space.
struct BrandField: View {
    let title: String
    @Binding var text: String
    @FocusState private var isFocused: Bool
    init(_ title: String, text: Binding<String>) {
        self.title = title
        _text = text
    }
    var body: some View {
        TextField(title, text: $text, prompt: Text(title).foregroundStyle(Brand.softInk))
            .textFieldStyle(.plain).font(.system(size: 14)).focused($isFocused)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Brand.card, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isFocused ? Brand.accent : Brand.line, lineWidth: isFocused ? 2 : 1) }
            .contentShape(Rectangle())
            .onTapGesture { isFocused = true }
    }
}

/// The badge from brand/mark-on-dark.svg, for a burgundy background.
struct LogoBadge: View {
    var body: some View {
        ZStack {
            Circle().strokeBorder(Brand.cream, lineWidth: 1)
            Circle().fill(Brand.cream).padding(2.5)
            BookAndCross().fill(Brand.burgundy, style: FillStyle(eoFill: false))
        }
        .accessibilityHidden(true)
    }
}

/// Drawn on a square of 300 points.
private struct BookAndCross: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        path.move(to: point(150, 240))
        path.addCurve(to: point(50, 223), control1: point(126, 221), control2: point(90, 216))
        path.addLine(to: point(50, 161))
        path.addCurve(to: point(58, 152), control1: point(50, 156), control2: point(53, 153))
        path.addCurve(to: point(150, 174), control1: point(92, 147), control2: point(127, 155))
        path.addCurve(to: point(242, 152), control1: point(173, 155), control2: point(208, 147))
        path.addCurve(to: point(250, 161), control1: point(247, 153), control2: point(250, 156))
        path.addLine(to: point(250, 223))
        path.addCurve(to: point(150, 240), control1: point(210, 216), control2: point(174, 221))
        path.closeSubpath()
        // The pages go around the other way, so they are left open.
        path.move(to: point(144, 222))
        path.addLine(to: point(144, 186))
        path.addCurve(to: point(62, 165), control1: point(122, 168), control2: point(94, 162))
        path.addLine(to: point(62, 209))
        path.addCurve(to: point(144, 222), control1: point(94, 205), control2: point(123, 210))
        path.closeSubpath()
        path.move(to: point(156, 222))
        path.addCurve(to: point(238, 209), control1: point(177, 210), control2: point(206, 205))
        path.addLine(to: point(238, 165))
        path.addCurve(to: point(156, 186), control1: point(206, 162), control2: point(178, 168))
        path.closeSubpath()
        var bars = Path()
        for bar in [CGRect(x: 144, y: 36, width: 12, height: 120), CGRect(x: 120, y: 62, width: 60, height: 12),
                    CGRect(x: 107, y: 100, width: 11, height: 38), CGRect(x: 182, y: 100, width: 11, height: 38),
                    CGRect(x: 80, y: 114, width: 11, height: 20), CGRect(x: 209, y: 114, width: 11, height: 20)] {
            bars.addRoundedRect(in: bar, cornerSize: CGSize(width: 5.5, height: 5.5))
        }
        // Joined rather than added, so that overlapping parts can't cancel out.
        let scale = CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 300, y: rect.height / 300)
        return path.union(bars).applying(scale)
    }
}

/// The logo and the tabs, in place of the window's title bar.
struct HeaderBar: View {
    @Binding var tab: String
    static let tabs = [("record", "Record"), ("library", "Recordings"), ("schedule", "Schedule"), ("lighting", "Lighting")]

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            HStack(spacing: 12) {
                LogoBadge().frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SERMON").font(Brand.title(23)).tracking(1.2).foregroundStyle(.white)
                    Text("RECORD").font(Brand.capitals(11)).tracking(5).foregroundStyle(Brand.honey)
                }
            }
            .frame(height: 78)
            .accessibilityElement(children: .ignore).accessibilityLabel("SermonRecord").accessibilityAddTraits(.isHeader)
            .allowsHitTesting(false)
            Spacer()
            // Below the strip at the top where macOS moves the window.
            ForEach(Self.tabs, id: \.0) { id, title in
                Button { tab = id } label: { tabLabel(title, isSelected: tab == id) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == id ? .isSelected : [])
            }
        }
        .padding(.leading, 88) // the window's own buttons
        .padding(.trailing, 20)
        .frame(height: 78)
        .background { WindowMover() }
        .background(Brand.burgundy)
    }

    private func tabLabel(_ title: String, isSelected: Bool) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9)
        return Text(title.uppercased()).font(Brand.capitals(13)).tracking(1.6)
            .foregroundStyle(isSelected ? Brand.ink : Brand.cream)
            .padding(.horizontal, 18).padding(.top, 3).frame(height: 40)
            .background(isSelected ? Brand.page : Brand.cream.opacity(0.1), in: shape)
            .overlay(alignment: .top) { if isSelected { Rectangle().fill(Brand.honey).frame(height: 3) } }
            .clipShape(shape)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
    }
}

/// Moves the window when its background is dragged, and zooms it after a double-click, as a title bar does.
private struct WindowMover: NSViewRepresentable {
    final class MoverView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> NSView { MoverView() }
    func updateNSView(_ view: NSView, context: Context) {}
}
