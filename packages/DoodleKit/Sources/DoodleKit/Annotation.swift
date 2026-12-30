import Foundation
import PencilKit

/// Immutable identity and coordinates of the printed question. No image or ink
/// is stored in the annotation. The page journal itself supplies the page ID.
public struct PDFRegion: Codable, Equatable, Sendable {
    public let digest: String
    public let number: Int
    public let rect: CGRect

    public init?(background: PDFBackground, rect: CGRect) {
        self.digest = background.source.digest
        self.number = background.number
        self.rect = rect
        guard isValid, number <= background.source.pageCount else { return nil }
    }

    var isValid: Bool {
        digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            && (1...2000).contains(number) && rect.size.width >= 8 && rect.size.height >= 8
            && PDFBackground.surface.contains(rect) && rect.integral == rect
    }

    public func matches(_ background: PDFBackground?) -> Bool {
        digest == background?.source.digest && number == background?.number
    }
}

/// Source coordinates are relative to the ink surface, independent of viewport zoom.
public struct Annotation: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case explanation, formula }
    public let id: UUID
    public let pageID: UUID
    public let sourceIDs: [UUID]
    public let pdfRegion: PDFRegion?
    public let originalBounds: CGRect
    public let kind: Kind
    public let model: String
    public private(set) var content: String
    public private(set) var edited = false

    public init(id: UUID = UUID(), pageID: UUID, source: PKDrawing, kind: Kind, content: String, model: String) {
        self.id = id
        self.pageID = pageID
        self.sourceIDs = source.strokes.map(\.id)
        self.pdfRegion = nil
        self.originalBounds = source.bounds
        self.kind = kind
        self.content = content
        self.model = model
    }

    public init(id: UUID = UUID(), pageID: UUID, region: PDFRegion, kind: Kind, content: String, model: String) {
        self.id = id
        self.pageID = pageID
        self.sourceIDs = []
        self.pdfRegion = region
        self.originalBounds = region.rect
        self.kind = kind
        self.content = content
        self.model = model
    }

    // Separate root keys let earlier clients skip PDF notes without rejecting
    // the page for an empty stroke list.
    var storageKey: String { (pdfRegion == nil ? "ai:" : "pd:") + id.uuidString }
    static func isNoteKey(_ key: String) -> Bool { key.hasPrefix("ai:") || key.hasPrefix("pd:") }

    public func editingFormula(_ latex: String) -> Self {
        var copy = self
        copy.content = latex
        copy.edited = true
        return copy
    }

    public var isValid: Bool {
        let validSource = pdfRegion.map { $0.isValid && $0.rect == originalBounds && sourceIDs.isEmpty }
            ?? !sourceIDs.isEmpty
        return validSource && sourceIDs.count <= 4096 && Set(sourceIDs).count == sourceIDs.count
            && !originalBounds.isEmpty && originalBounds.width.isFinite && originalBounds.height.isFinite
            && originalBounds.minX.isFinite && originalBounds.minY.isFinite
            && !model.isEmpty && model.utf8.count <= 96
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && content.utf8.count <= (kind == .formula ? 4096 : 48000)
            && !content.contains("\0")
    }

    public func anchor(in page: Page) -> CGRect? {
        if let pdfRegion { return page.id == pageID ? pdfRegion.rect : nil }
        let ink = page.selection(Set(sourceIDs))
        return page.id == pageID && ink.strokes.count == sourceIDs.count ? ink.bounds : nil
    }
}

extension Page {
    public func ink(in region: PDFRegion) -> PKDrawing {
        guard drawing.bounds.intersects(region.rect) else { return PKDrawing() }
        return PKDrawing(strokes: drawing.strokes.filter { $0.renderBounds.intersects(region.rect) })
    }

    /// A printed rectangle stays fixed. Moving ink across its edge changes
    /// the reviewed image even if the whole stroke moved together.
    public func matches(_ reviewed: PKDrawing, in region: PDFRegion) -> Bool {
        ink(in: region).strokes.elementsEqual(reviewed.strokes) { $0.id == $1.id && $0.matches($1) }
    }

    /// Only translating the entire selection preserves the reviewed content.
    public func accepts(_ source: PKDrawing) -> Bool {
        let old = source.strokes
        let now = selection(Set(old.map(\.id))).strokes
        guard old.count == now.count, let a = old.first, let b = now.first else { return false }
        let dx = b.transform.tx - a.transform.tx
        let dy = b.transform.ty - a.transform.ty
        return zip(old, now).allSatisfy { prior, current in
            guard abs(current.transform.tx - prior.transform.tx - dx) < 0.001,
                  abs(current.transform.ty - prior.transform.ty - dy) < 0.001 else { return false }
            var original = prior
            var transform = prior.transform
            transform.tx = current.transform.tx
            transform.ty = current.transform.ty
            original.transform = transform
            return original.matches(current)
        }
    }
}

/// The reviewed drawing stays local and is never serialized into an annotation.
public enum AnnotationEdit: Sendable {
    case insert(Annotation, reviewed: PKDrawing)
    case insertPDF(Annotation, reviewed: PDFRegion, ink: PKDrawing? = nil)
    case revise(Annotation, latex: String)
    case remove(Annotation)

    func resolve(in page: Page, undo: Bool) throws -> (id: UUID, value: Annotation?) {
        let before: Annotation?
        let after: Annotation?
        let note: Annotation
        switch self {
        case let .insert(item, reviewed):
            guard undo || (item.sourceIDs == reviewed.strokes.map(\.id) && page.accepts(reviewed))
            else { throw PageError.staleEdit }
            note = item
            before = nil
            after = item
        case let .insertPDF(item, reviewed, ink):
            guard item.pdfRegion == reviewed, undo || (ink.map { page.matches($0, in: reviewed) } ?? true) else { throw PageError.staleEdit }
            note = item
            before = nil
            after = item
        case let .revise(item, latex):
            guard item.kind == .formula else { throw PageError.invalidDocument }
            note = item
            before = item
            after = item.editingFormula(latex)
        case let .remove(item):
            note = item
            before = item
            after = nil
        }
        guard note.pageID == page.id, page.annotations[note.id] == (undo ? after : before)
        else { throw PageError.staleEdit }
        let value = undo ? before : after
        guard value?.isValid != false else { throw PageError.invalidDocument }
        return (note.id, value)
    }
}
