//
//  FabPlacement.swift
//  finup
//

import CoreGraphics

enum FabEdge: String { case leading, trailing }

enum FabDirection { case left, right, up, down }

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
    /// "Constelação" menu, designed for a "+" at the bottom-right: bubble
    /// diameters and centers relative to the "+", in the order
    /// Gasto, Receita, Voz, Importar.
    static let bubbleDiameters: [CGFloat] = [64, 56, 52, 48]
    static let bubbleOffsets: [CGSize] = [
        CGSize(width: -17, height: -98), CGSize(width: -97, height: -26),
        CGSize(width: -89, height: -154), CGSize(width: -161, height: -75),
    ]
    static let ringDiameters: [CGFloat] = [200, 356]
    /// Room kept below a bubble for its label, and the gap to the screen edge.
    static let bubbleLabelRoom: CGFloat = 20
    static let bubbleInset: CGFloat = 8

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

    /// Bubble centers relative to the "+": mirrored horizontally on the left
    /// edge and vertically in the upper half, then pulled inside the screen.
    func bubbleOffsets(for placement: FabPlacement) -> [CGSize] {
        let plus = center(for: placement)
        let flipX: CGFloat = placement.edge == .leading ? -1 : 1
        let flipY: CGFloat = plus.y <= container.height / 2 ? -1 : 1
        return zip(Self.bubbleOffsets, Self.bubbleDiameters).map { offset, diameter in
            let r = diameter / 2 + Self.bubbleInset
            let x = plus.x + flipX * offset.width
            let y = plus.y + flipY * offset.height
            let cx = min(max(x, r), max(r, container.width - r))
            let cy = min(max(y, r), max(r, container.height - r - Self.bubbleLabelRoom))
            return CGSize(width: cx - plus.x, height: cy - plus.y)
        }
    }
}
