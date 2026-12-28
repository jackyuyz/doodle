import Foundation
import PencilKit

/// A transient index in page coordinates. Each bin stores offsets in paint order.
/// Cells have a small overlap so coverage at a tile boundary survives clipping.
public struct InkGrid: Sendable {
    public static let edge: CGFloat = 128
    public static let bleed: CGFloat = 2
    private static let columns = Int(ceil(Page.size.width / edge))
    private static let rows = Int(ceil((Page.size.height - Page.textHeight) / edge))
    private static let count = columns * rows
    public private(set) var strokes: [PKStroke] = []
    private var bins = Array(repeating: [Int](), count: count)
    private var positions: [UUID: Int] = [:]

    public init() {}

    public static func rect(_ cell: Int) -> CGRect {
        CGRect(x: CGFloat(cell % columns) * edge, y: CGFloat(cell / columns) * edge,
               width: edge, height: edge)
    }

    private static func visit(_ bounds: CGRect, _ body: (Int) -> Void) {
        let rect = bounds.insetBy(dx: -bleed, dy: -bleed)
            .intersection(CGRect(origin: .zero, size: CGSize(width: Page.size.width,
                                                            height: Page.size.height - Page.textHeight)))
        guard !rect.isNull, !rect.isEmpty else { return }
        let right = min(columns - 1, Int(rect.maxX / edge))
        let bottom = min(rows - 1, Int(rect.maxY / edge))
        for y in Int(rect.minY / edge)...bottom {
            for x in Int(rect.minX / edge)...right { body(y * columns + x) }
        }
    }

    private mutating func add(_ offset: Int) {
        let stroke = strokes[offset]
        positions[stroke.id] = offset
        Self.visit(stroke.renderBounds) { bins[$0].append(offset) }
    }

    /// Appends extend the index. For edits that change offsets, rebuild the
    /// order and compare each cell independently, including old and new bounds.
    @discardableResult
    public mutating func update(_ drawing: PKDrawing) -> Set<Int> {
        let next = drawing.strokes
        let oldCount = strokes.count
        if next.count >= oldCount && strokes.indices.allSatisfy({ strokes[$0].matches(next[$0]) }) {
            strokes = next
            var dirty = Set<Int>()
            for i in oldCount..<next.count {
                positions[next[i].id] = i
                Self.visit(next[i].renderBounds) { bins[$0].append(i); dirty.insert($0) }
            }
            return dirty
        }

        var replacement = InkGrid()
        replacement.strokes = next
        for i in next.indices { replacement.add(i) }
        var dirty = Set<Int>()
        for cell in bins.indices {
            let a = bins[cell], b = replacement.bins[cell]
            if a.count != b.count || !a.indices.allSatisfy({ strokes[a[$0]].matches(next[b[$0]]) }) {
                dirty.insert(cell)
            }
        }
        self = replacement
        return dirty
    }

    public func tile(_ cell: Int) -> PKDrawing {
        PKDrawing(strokes: bins[cell].map { strokes[$0] })
    }

    public func selection(_ ids: Set<UUID>) -> PKDrawing {
        PKDrawing(strokes: ids.compactMap { positions[$0] }.sorted().map { strokes[$0] })
    }

    public func candidates(in area: CGRect) -> [PKStroke] {
        guard !area.isNull else { return [] }
        var indices = Set<Int>()
        Self.visit(area) { indices.formUnion(bins[$0]) }
        return indices.sorted().compactMap { strokes[$0].renderBounds.intersects(area) ? strokes[$0] : nil }
    }

    public func stroke(at point: CGPoint, radius: CGFloat) -> UUID? {
        let area = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        return candidates(in: area).reversed().first { $0.hits(point, radius: radius) }?.id
    }

    public func enclosed(by path: CGPath) -> Set<UUID> {
        Set(candidates(in: path.boundingBoxOfPath).compactMap { $0.enclosed(by: path) ? $0.id : nil })
    }
}

extension PKStroke {
    func hits(_ point: CGPoint, radius: CGFloat) -> Bool {
        path.interpolatedPoints(by: .distance(2)).contains { sample in
            let p = sample.location.applying(transform)
            return hypot(point.x - p.x, point.y - p.y) <= radius
        }
    }

    func enclosed(by contour: CGPath) -> Bool {
        var inside = 0
        var total = 0
        for point in path.interpolatedPoints(by: .distance(3)) {
            total += 1
            if contour.contains(point.location.applying(transform), using: .evenOdd) { inside += 1 }
        }
        return inside > 0 && inside * 2 >= total
    }
}
