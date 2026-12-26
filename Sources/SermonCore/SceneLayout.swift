import Foundation

public enum LayoutMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case single
    case pictureInPicture = "pip"
    case sideBySide = "side_by_side"
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .single: return "One picture"
        case .pictureInPicture: return "Picture in picture"
        case .sideBySide: return "Side by side"
        }
    }
}

public enum InsetCorner: String, Codable, CaseIterable, Identifiable, Sendable {
    case topLeft = "top_left", topRight = "top_right", bottomLeft = "bottom_left", bottomRight = "bottom_right"
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }
}

public enum InsetSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case small, medium, large
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
    var share: Double { self == .small ? 0.2 : self == .medium ? 0.28 : 0.38 }
}

public struct PixelRect: Equatable, Sendable {
    public var x, y, width, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) { self.x = x; self.y = y; self.width = width; self.height = height }
}

public struct PixelSize: Equatable, Sendable {
    public var width, height: Int
    public init(_ width: Int, _ height: Int) { self.width = width; self.height = height }
}

/// Which sources are shown, and how.
public struct SceneLayout: Codable, Equatable, Sendable {
    public var mode = LayoutMode.single
    public var main: UUID?
    /// The small picture, or the right-hand one when side by side.
    public var inset: UUID?
    public var corner = InsetCorner.bottomRight
    public var size = InsetSize.medium
    public init() {}

    /// The second source, if this layout shows one.
    public var visibleInset: UUID? { mode == .single || inset == main ? nil : inset }

    public mutating func swap() { (main, inset) = (inset ?? main, main) }

    /// Choosing a source that is already in the other position swaps the two.
    public mutating func setMain(_ id: UUID) {
        if id == inset { inset = main }
        main = id
    }
    public mutating func setInset(_ id: UUID) {
        if id == main { main = inset ?? main }
        inset = id
    }

    /// Repairs the layout after sources are added or removed.
    public mutating func normalize(sources: [UUID]) {
        if main.map({ !sources.contains($0) }) ?? true { main = sources.first { $0 != inset } ?? sources.first }
        if inset.map({ !sources.contains($0) || $0 == main }) ?? true { inset = sources.first { $0 != main } }
        if inset == nil { mode = .single }
    }

    /// Where each picture goes. Positions and sizes are even, as video requires, and pictures keep their shape.
    public func arrange(canvas: PixelSize, main: PixelSize, inset: PixelSize) -> (main: PixelRect, inset: PixelRect?) {
        switch mode {
        case .single:
            return (Self.fit(main, in: PixelRect(x: 0, y: 0, width: canvas.width, height: canvas.height)), nil)
        case .sideBySide:
            let half = Self.even(Double(canvas.width) / 2)
            return (Self.fit(main, in: PixelRect(x: 0, y: 0, width: half, height: canvas.height)),
                    Self.fit(inset, in: PixelRect(x: half, y: 0, width: canvas.width - half, height: canvas.height)))
        case .pictureInPicture:
            let whole = Self.fit(main, in: PixelRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
            // A tall picture, such as a phone held upright, is limited by height instead.
            let limit = PixelRect(x: 0, y: 0, width: Self.even(Double(canvas.width) * size.share), height: Self.even(Double(canvas.height) * size.share * 1.4))
            var small = Self.fit(inset, in: limit)
            let margin = Self.even(Double(canvas.width) * 0.025)
            small.x = corner == .topLeft || corner == .bottomLeft ? margin : canvas.width - margin - small.width
            small.y = corner == .topLeft || corner == .topRight ? margin : canvas.height - margin - small.height
            return (whole, small)
        }
    }

    private static func even(_ value: Double) -> Int { max(2, Int((value / 2).rounded()) * 2) }

    static func fit(_ picture: PixelSize, in area: PixelRect) -> PixelRect {
        let scale = min(Double(area.width) / Double(max(picture.width, 1)), Double(area.height) / Double(max(picture.height, 1)))
        let width = min(even(Double(picture.width) * scale), area.width), height = min(even(Double(picture.height) * scale), area.height)
        return PixelRect(x: area.x + (area.width - width) / 4 * 2, y: area.y + (area.height - height) / 4 * 2, width: width, height: height)
    }
}
