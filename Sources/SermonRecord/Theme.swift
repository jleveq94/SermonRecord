import AppKit
import SwiftUI

/// The colors and lettering of the logo. See brand/README.md.
enum Brand {
    static let maroon = Color(nsColor: rgb(0x681F36))
    static let gold = Color(nsColor: rgb(0xE8BD78))
    /// Lettering on maroon.
    static let cream = Color(nsColor: rgb(0xFFF6E8))

    // These follow the Mac's light or dark appearance.
    static let page = pair(0xF7F3E9, 0x2C171F)
    static let card = pair(0xFFFAF0, 0x3B222B)
    static let ink = pair(0x681F36, 0xFFF6E8)
    static let softInk = pair(0x6A4952, 0xD8C3C6)
    static let line = pair(0xDFC9CB, 0x5E3D48)
    /// For small highlighted text, such as "Skipped". Gold is too pale on a light page.
    static let highlight = pair(0x8A5A1E, 0xE8BD78)
    static let accent = pair(0x681F36, 0xB4778B) // the same as AccentColor in Resources/Assets.xcassets
    static let action = pair(0x681F36, 0x79364B)

    /// The lettering of the logo. Without the font, as in tests, the Mac's own is used.
    static func title(_ size: CGFloat, isItalic: Bool = false) -> Font {
        // These letters are smaller than those of other fonts of the same size.
        guard let font = NSFont(name: isItalic ? "CormorantGaramond-SemiBoldItalic" : "CormorantGaramond-SemiBold", size: size * 1.2) else { return .system(size: size, weight: .semibold) }
        // Its usual numbers are old-style, with a 1 that looks like the letter I.
        let lining = [NSFontDescriptor.FeatureKey.typeIdentifier: kNumberCaseType, .selectorIdentifier: kUpperCaseNumbersSelector]
        return Font((NSFont(descriptor: font.fontDescriptor.addingAttributes([.featureSettings: [lining]]), size: font.pointSize) ?? font) as CTFont)
    }
    /// For a few words in capitals, on the tabs and the record button.
    static func capitals(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }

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

/// The large button on the Record tab. Its double edge is that of the app icon.
struct RecordButtonStyle: ButtonStyle {
    let isRecording: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Brand.capitals(20)).tracking(2.5)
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

/// The steeple from brand/mark-on-dark.svg. The dot is the one of a record button.
struct LogoMark: View {
    var body: some View {
        ZStack {
            Steeple().stroke(style: StrokeStyle(lineWidth: 7 * Self.scale, lineCap: .round, lineJoin: .round))
            Dot().fill()
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }

    private static let scale: CGFloat = 0.31
    private static let size = CGSize(width: 125 * scale, height: 171 * scale)
    /// From the points of the drawing to those of the view.
    private static let place = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -217.5, y: -5)

    private struct Steeple: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.addLines([(221, 169), (221, 103), (251, 82), (251, 72), (280, 34), (309, 72), (309, 82), (339, 103), (339, 169)].map { CGPoint(x: $0.0, y: $0.1) })
            path.closeSubpath()
            path.addLines([CGPoint(x: 280, y: 34), CGPoint(x: 280, y: 12)])
            path.addLines([CGPoint(x: 269, y: 21), CGPoint(x: 291, y: 21)])
            return path.applying(LogoMark.place)
        }
    }
    private struct Dot: Shape {
        func path(in rect: CGRect) -> Path { Path(ellipseIn: CGRect(x: 260, y: 111, width: 40, height: 40)).applying(LogoMark.place) }
    }
}

/// The logo and the tabs, in place of the window's title bar.
struct HeaderBar: View {
    @Binding var tab: String
    static let tabs = [("record", "Record"), ("library", "Recordings"), ("schedule", "Schedule"), ("lighting", "Lighting")]

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            HStack(spacing: 12) {
                LogoMark().foregroundStyle(Brand.gold)
                HStack(spacing: 0) {
                    Text("Sermon").font(Brand.title(27))
                    Text("Record").font(Brand.title(27, isItalic: true))
                }
                .tracking(-0.8).lineLimit(1).fixedSize().foregroundStyle(Brand.cream)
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
        .background(Brand.maroon)
    }

    private func tabLabel(_ title: String, isSelected: Bool) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9)
        return Text(title.uppercased()).font(Brand.capitals(12)).tracking(1.2)
            .foregroundStyle(isSelected ? Brand.ink : Brand.cream)
            .padding(.horizontal, 16).frame(height: 40)
            .background(isSelected ? Brand.page : Brand.cream.opacity(0.1), in: shape)
            .overlay(alignment: .top) { if isSelected { Rectangle().fill(Brand.gold).frame(height: 3) } }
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
