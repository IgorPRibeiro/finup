import XCTest
@testable import finup

final class FabPlacementTests: XCTestCase {
    private let phone = FabGeometry(container: CGSize(width: 390, height: 760))
    private let landscape = FabGeometry(container: CGSize(width: 780, height: 330))

    func testDefaultIsBottomTrailingAboveTabCapsule() {
        let center = phone.center(for: FabPlacement())
        XCTAssertEqual(center.x, 390 - 16 - 32)
        let bottom = center.y + FabGeometry.diameter / 2
        XCTAssertLessThanOrEqual(bottom, 760 - FabGeometry.tabBand - FabGeometry.margin)
    }

    func testSnapPicksNearestSideAndKeepsY() {
        let left = phone.snap(CGPoint(x: 100, y: 300))
        XCTAssertEqual(left.edge, .leading)
        XCTAssertEqual(phone.center(for: left).y, 300, accuracy: 0.5)
        let right = phone.snap(CGPoint(x: 250, y: 300))
        XCTAssertEqual(right.edge, .trailing)
        XCTAssertEqual(phone.center(for: right).x, phone.trailingX)
    }

    func testDropOnCapsuleBandIsPushedAbove() {
        let placement = phone.snap(CGPoint(x: 195, y: 750))
        XCTAssertEqual(placement.fraction, 1, accuracy: 1e-9)
        XCTAssertEqual(phone.center(for: placement).y, phone.maxY)
        XCTAssertLessThan(phone.maxY + FabGeometry.diameter / 2, 760 - FabGeometry.tabBand)
    }

    func testLimitsAreClampedToSafeMargins() {
        let top = phone.snap(CGPoint(x: 10, y: -500))
        XCTAssertEqual(top.fraction, 0)
        XCTAssertEqual(phone.center(for: top).y, FabGeometry.margin + FabGeometry.diameter / 2)
        let free = phone.clamp(CGPoint(x: -50, y: 9999))
        XCTAssertEqual(free.x, phone.leadingX)
        XCTAssertEqual(free.y, phone.maxY)
    }

    func testFractionSurvivesDifferentContainerSizes() {
        let placement = phone.snap(CGPoint(x: 350, y: 420))
        let tablet = FabGeometry(container: CGSize(width: 820, height: 1100))
        let relative = (tablet.center(for: placement).y - tablet.minY) / (tablet.maxY - tablet.minY)
        XCTAssertEqual(Double(relative), placement.fraction, accuracy: 1e-9)
        XCTAssertEqual(tablet.center(for: placement).x, tablet.trailingX)
    }

    func testStoredValuesAreSanitised() {
        XCTAssertEqual(FabPlacement(storedEdge: "bogus", fraction: .nan), FabPlacement())
        XCTAssertEqual(FabPlacement(storedEdge: "leading", fraction: 7).fraction, 1)
        XCTAssertEqual(FabPlacement(storedEdge: "leading", fraction: -3).fraction, 0)
    }

    func testAccessibilityMoves() {
        let start = FabPlacement(edge: .trailing, fraction: 0.5)
        XCTAssertEqual(start.moved(.left).edge, .leading)
        XCTAssertEqual(start.moved(.up).fraction, 0.25)
        XCTAssertEqual(FabPlacement(edge: .leading, fraction: 0.9).moved(.down).fraction, 1)
        XCTAssertEqual(FabPlacement(edge: .leading, fraction: 0.1).moved(.up).fraction, 0)
    }

    func testConstellationMirrorsByEdgeAndHalf() {
        let bottomRight = phone.bubbleOffsets(for: FabPlacement(edge: .trailing, fraction: 1))
        XCTAssertEqual(bottomRight[0], FabGeometry.bubbleOffsets[0])
        let bottomLeft = phone.bubbleOffsets(for: FabPlacement(edge: .leading, fraction: 1))
        XCTAssertEqual(bottomLeft[3].width, -FabGeometry.bubbleOffsets[3].width)
        XCTAssertEqual(bottomLeft[3].height, FabGeometry.bubbleOffsets[3].height)
        let topRight = phone.bubbleOffsets(for: FabPlacement(edge: .trailing, fraction: 0))
        XCTAssertEqual(topRight[2].height, -FabGeometry.bubbleOffsets[2].height)
    }

    func testBubblesStayInsideTheScreenInEveryPlacement() {
        for size in [CGSize(width: 390, height: 700), CGSize(width: 800, height: 300)] {
            let g = FabGeometry(container: size)
            for edge in [FabEdge.leading, .trailing] {
                for f in stride(from: 0.0, through: 1.0, by: 0.25) {
                    let p = FabPlacement(edge: edge, fraction: f)
                    let plus = g.center(for: p)
                    for (o, d) in zip(g.bubbleOffsets(for: p), FabGeometry.bubbleDiameters) {
                        XCTAssertGreaterThanOrEqual(plus.x + o.width - d / 2, 0)
                        XCTAssertLessThanOrEqual(plus.x + o.width + d / 2, size.width)
                        XCTAssertGreaterThanOrEqual(plus.y + o.height - d / 2, 0)
                        XCTAssertLessThanOrEqual(plus.y + o.height + d / 2, size.height)
                    }
                }
            }
        }
    }

    func testSwitchingEdgeKeepsFraction() {
        let right = FabPlacement(edge: .trailing, fraction: 0.4)
        XCTAssertEqual(right.moved(.left), FabPlacement(edge: .leading, fraction: 0.4))
    }
}
