//
//  FabPlacement.swift
//  finup
//

import CoreGraphics

enum FabEdge: String { case leading, trailing }

enum FabDirection { case left, right, up, down }

/// Where the "+" menu unfolds from the button.
enum FabMenuLayout: Equatable {
    case above, below
    /// Not enough height (landscape): items go in a row toward the screen center.
    case inward
}

/// What is remembered between launches: an edge and a vertical fraction, so
/// it survives rotation and other screen sizes.
struct FabPlacement: Equatable {
    var edge: FabEdge
    /// 0 = highest allowed spot, 1 = lowest (just above the tab capsule).
    var fraction: Double

    static let step = 0.25

    init(edge: FabEdge = .trailing, fraction: Double = 1) {
        self.edge = edge
        self.fraction = fraction.isFinite ? min(max(fraction, 0), 1) : 1
    }

    /// From `@AppStorage` values; anything unrecognised falls back to the default.
    init(storedEdge: String, fraction: Double) {
        self.init(edge: FabEdge(rawValue: storedEdge) ?? .trailing, fraction: fraction)
    }

    /// VoiceOver "move" actions: sides switch edge, up/down move by `step`.
    func moved(_ direction: FabDirection) -> FabPlacement {
        switch direction {
        case .left: FabPlacement(edge: .leading, fraction: fraction)
        case .right: FabPlacement(edge: .trailing, fraction: fraction)
        case .up: FabPlacement(edge: edge, fraction: fraction - Self.step)
        case .down: FabPlacement(edge: edge, fraction: fraction + Self.step)
        }
    }
}

/// Pure geometry for the floating "+". `container` is the safe-area rectangle,
/// so all coordinates are relative to it and the button never reaches the
/// status bar, home indicator or the tab capsule band at the bottom.
struct FabGeometry {
    static let diameter: CGFloat = 64
    static let margin: CGFloat = 16
    /// Tab capsule (64pt) plus its bottom padding (8pt).
    static let tabBand: CGFloat = 72
    static let menuItem: CGFloat = 56
    static let menuGap: CGFloat = 14
    static let menuCount = 4
    static var menuHeight: CGFloat {
        CGFloat(menuCount) * menuItem + CGFloat(menuCount - 1) * menuGap
    }

    let container: CGSize

    private var radius: CGFloat { Self.diameter / 2 }
    var leadingX: CGFloat { Self.margin + radius }
    var trailingX: CGFloat { container.width - Self.margin - radius }
    var minY: CGFloat { Self.margin + radius }
    var maxY: CGFloat { max(minY, container.height - Self.tabBand - Self.margin - radius) }

    func center(for placement: FabPlacement) -> CGPoint {
        CGPoint(
            x: placement.edge == .leading ? leadingX : trailingX,
            y: minY + CGFloat(placement.fraction) * (maxY - minY)
        )
    }

    /// While dragging: free movement inside the allowed rectangle.
    func clamp(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, leadingX), max(leadingX, trailingX)), y: min(max(point.y, minY), maxY))
    }

    /// On release: nearest side edge, same height (kept off the tab capsule).
    func snap(_ point: CGPoint) -> FabPlacement {
        let clamped = clamp(point)
        let span = maxY - minY
        return FabPlacement(
            edge: point.x < container.width / 2 ? .leading : .trailing,
            fraction: span > 0 ? Double((clamped.y - minY) / span) : 1
        )
    }

    /// Up from the lower half, down from the upper half; sideways when
    /// neither direction has room for the four items.
    func menuLayout(for placement: FabPlacement) -> FabMenuLayout {
        let y = center(for: placement).y
        let needed = radius + Self.menuGap + Self.menuHeight
        let fitsAbove = y - needed >= Self.margin
        let fitsBelow = y + needed <= container.height - Self.tabBand
        let preferAbove = y > container.height / 2
        if preferAbove { return fitsAbove ? .above : (fitsBelow ? .below : .inward) }
        return fitsBelow ? .below : (fitsAbove ? .above : .inward)
    }
}
