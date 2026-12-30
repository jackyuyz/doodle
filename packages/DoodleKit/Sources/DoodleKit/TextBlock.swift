import Automerge
import Foundation

/// Coordinates share the ink surface origin. The legacy page heading remains independent.
public struct TextBlock: Identifiable, Equatable, Sendable {
    public struct Placement: Codable, Equatable, Sendable {
        public let x: CGFloat
        public let y: CGFloat
        public let width: CGFloat

        public init(x: CGFloat, y: CGFloat, width: CGFloat = 240) {
            let area = PDFBackground.surface
            self.width = min(area.width, max(144, width))
            self.x = min(area.width - self.width, max(0, x))
            self.y = min(area.height - 48, max(0, y))
        }
    }

    public let id: UUID
    public var placement: Placement
    public var text: String
    public var deleted: Bool

    public init(id: UUID = UUID(), placement: Placement, text: String, deleted: Bool = false) {
        self.id = id
        self.placement = placement
        self.text = text
        self.deleted = deleted
    }

    static let prefix = "box:"
    private var key: String { Self.prefix + id.uuidString }

    static func read(_ key: String, from doc: Document) throws -> Self {
        guard let id = UUID(uuidString: String(key.dropFirst(prefix.count))), key == prefix + id.uuidString,
              case let .Object(map, .Map) = try doc.get(obj: .ROOT, key: key),
              case let .Object(body, .Text) = try doc.get(obj: map, key: "body"),
              case let .Scalar(.Boolean(hidden)) = try doc.get(obj: map, key: "deleted"),
              case let .Scalar(.Bytes(bytes)) = try doc.get(obj: map, key: "placement"),
              let frame = try? JSONDecoder().decode(Placement.self, from: bytes),
              frame == Placement(x: frame.x, y: frame.y, width: frame.width)
        else { throw PageError.invalidDocument }
        return Self(id: id, placement: frame, text: try doc.text(obj: body), deleted: hidden)
    }

    /// Only write changed fields. A concurrent deletion hides the merged text
    /// until explicitly restored. Position and width always resolve together.
    func write(from prior: Self?, to doc: Document) throws {
        let map: ObjId, body: ObjId
        if prior == nil {
            guard try doc.get(obj: .ROOT, key: key) == nil else { throw PageError.staleEdit }
            map = try doc.putObject(obj: .ROOT, key: key, ty: .Map)
            body = try doc.putObject(obj: map, key: "body", ty: .Text)
        } else {
            guard case let .Object(existing, .Map) = try doc.get(obj: .ROOT, key: key),
                  case let .Object(content, .Text) = try doc.get(obj: existing, key: "body")
            else { throw PageError.staleEdit }
            map = existing
            body = content
        }
        if prior?.text != text { try doc.updateText(obj: body, value: text) }
        if prior?.placement != placement {
            try doc.put(obj: map, key: "placement", value: .Bytes(JSONEncoder().encode(placement)))
        }
        if prior?.deleted != deleted { try doc.put(obj: map, key: "deleted", value: .Boolean(deleted)) }
    }
}

extension Page {
    public var visibleBlocks: [TextBlock] {
        textBlocks.values.filter { !$0.deleted }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    public mutating func setBlock(_ block: TextBlock) {
        textBlocks[block.id] = block
    }
}
