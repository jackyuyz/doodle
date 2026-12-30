import Foundation
import PencilKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// A fixed heading above the shared ink and text box surface.
public struct Page: Sendable {
    public static let size = CGSize(width: 768, height: 1024)
    public static let textHeight: CGFloat = 128
    public var id: UUID
    // Value copies share this token until a drawing mutation, including writeback
    // through drawing.strokes. Typing never needs to inspect the stroke array.
    public private(set) var inkVersion = UUID()
    public var drawing: PKDrawing {
        didSet { inkVersion = UUID() }
    }
    public var text: String
    public internal(set) var textBlocks = [UUID: TextBlock]()
    public var revision: Int
    public internal(set) var annotations: [UUID: Annotation] = [:]
    public internal(set) var pendingAssets = Set<String>()
    public internal(set) var hiddenConflicts = Set<UUID>()
    public internal(set) var library = Library()
    var frontier = Data()

    public init(id: UUID = UUID(), drawing: PKDrawing = .init(), text: String = "", revision: Int = 0) {
        self.id = id
        self.drawing = drawing
        self.text = text
        self.revision = revision
    }

    public func selection(_ ids: Set<UUID>) -> PKDrawing {
        guard !ids.isEmpty else { return PKDrawing() }
        return PKDrawing(strokes: drawing.strokes.filter { ids.contains($0.id) })
    }
}

/// Synthetic y = x² for cross-platform checks without private notes.
public enum SampleInk {
    public static func parabola() -> PKDrawing {
        func line(_ positions: [(Double, Double)], graph: Bool = false) -> PKStroke {
            let points = positions.enumerated().map { i, xy in
                PKStrokePoint(location: CGPoint(x: xy.0, y: xy.1), timeOffset: Double(i) * 0.01,
                              size: .init(width: 3, height: 3), opacity: 1, force: 0.7,
                              azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen, color: graph ? .systemTeal : .black),
                            path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }
        let curve: [(Double, Double)] = (-80...80).map { i in
            let t = Double(i) / 80
            return (384 + 180 * t, 392 - 245 * t * t)
        }
        return PKDrawing(strokes: [
            line([(80, 50), (85, 75), (102, 68), (106, 51), (93, 94), (78, 98), (76, 90)]),
            line([(120, 60), (148, 59)]), line([(119, 70), (147, 69)]),
            line([(165, 51), (186, 78)]), line([(186, 50), (163, 78)]),
            line([(190, 38), (197, 30), (209, 35), (188, 53), (209, 51)]),
            line([(128, 392), (640, 392)]), line([(625, 384), (640, 392), (625, 400)]),
            line([(384, 448), (384, 104)]), line([(376, 120), (384, 104), (392, 120)]),
            line(curve, graph: true),
        ])
    }
}

extension Page {
    /// Hit test the transformed curve, including the interior of long straight strokes.
    public func stroke(at point: CGPoint, radius: CGFloat) -> UUID? {
        let area = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
        return drawing.strokes.reversed().first { stroke in
            guard stroke.renderBounds.intersects(area) else { return false }
            return stroke.hits(point, radius: radius)
        }?.id
    }

    public func enclosed(by contour: CGPath) -> Set<UUID> {
        let box = contour.boundingBoxOfPath
        return Set(drawing.strokes.compactMap { stroke -> UUID? in
            guard box.intersects(stroke.renderBounds) else { return nil }
            return stroke.enclosed(by: contour) ? stroke.id : nil
        })
    }

    public func moving(_ ids: Set<UUID>, by offset: CGSize) -> PKDrawing {
        let move = CGAffineTransform(translationX: offset.width, y: offset.height)
        let moved = drawing.strokes.map { stroke in
            guard ids.contains(stroke.id) else { return stroke }
            var copy = stroke
            copy.transform = stroke.transform.concatenating(move)
            return copy
        }
        return PKDrawing(strokes: moved)
    }
}

extension PKDrawing {
    /// PencilKit adapts black ink to the current appearance. A background
    /// render has no window traits, but Doodle paper and PDF crops are white.
    #if os(iOS)
    public func paperImage(from rect: CGRect, scale: CGFloat) -> UIImage {
        var result: UIImage!
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            result = image(from: rect, scale: scale)
        }
        return result
    }
    #elseif os(macOS)
    public func paperImage(from rect: CGRect, scale: CGFloat) -> NSImage {
        guard let light = NSAppearance(named: .aqua) else { return image(from: rect, scale: scale) }
        var result: NSImage!
        light.performAsCurrentDrawingAppearance {
            result = image(from: rect, scale: scale)
        }
        return result
    }
    #endif
}
