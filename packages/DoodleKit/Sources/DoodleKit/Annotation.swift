import Foundation
import PencilKit

/// Source coordinates are relative to the ink surface, independent of viewport zoom.
public struct Annotation: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case explanation, formula }
    public let id: UUID
    public let pageID: UUID
    public let sourceIDs: [UUID]
    public let originalBounds: CGRect
    public let kind: Kind
    public let model: String
    public private(set) var content: String
    public private(set) var edited = false

    public init(id: UUID = UUID(), pageID: UUID, source: PKDrawing, kind: Kind, content: String, model: String) {
        self.id = id
        self.pageID = pageID
        self.sourceIDs = source.strokes.map(\.id)
        self.originalBounds = source.bounds
        self.kind = kind
        self.content = content
        self.model = model
    }

    public func editingFormula(_ latex: String) -> Self {
        var copy = self
        copy.content = latex
        copy.edited = true
        return copy
    }

    public var isValid: Bool {
        !sourceIDs.isEmpty && sourceIDs.count <= 4096 && Set(sourceIDs).count == sourceIDs.count
            && !originalBounds.isEmpty && originalBounds.width.isFinite && originalBounds.height.isFinite
            && originalBounds.minX.isFinite && originalBounds.minY.isFinite
            && !model.isEmpty && model.utf8.count <= 96
            && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && content.utf8.count <= (kind == .formula ? 4096 : 48000)
            && !content.contains("\0")
    }

    public func anchor(in page: Page) -> CGRect? {
        let ink = page.selection(Set(sourceIDs))
        return page.id == pageID && ink.strokes.count == sourceIDs.count ? ink.bounds : nil
    }
}

extension Page {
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
