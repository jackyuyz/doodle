import Foundation

/// One catalog per local library or pairing. The two virtual entries refer to
/// the pre-library notebook and its original file, without copying its ink.
public struct Library: Equatable, Sendable {
    public static let catalogID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    public static let firstBook = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
    public static let firstPage = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!

    public struct Item: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let book: UUID?
        public var name: String
        public var rank: Int
        public var trashed: Bool
        public internal(set) var background: PDFBackground?
    }

    public enum Edit: Sendable {
        case importPDF(book: UUID, name: String, source: PDFSource, pages: [UUID])
        case newBook(id: UUID, firstPage: UUID, name: String)
        case newPage(id: UUID, book: UUID, name: String)
        case rename(UUID, String)
        case trash(UUID, Bool)
        case move(UUID, by: Int)
    }

    public enum Problem: LocalizedError {
        case name, missing, invalid
        public var errorDescription: String? {
            switch self {
            case .name: "Enter a name with 1 to 100 characters."
            case .missing: "This item has changed. Open the library and try again."
            case .invalid: "The library could not be read."
            }
        }
    }

    public private(set) var items: [UUID: Item] = [:]
    public init() {
        items[Self.firstBook] = Item(id: Self.firstBook, book: nil, name: "My Notebook", rank: 0, trashed: false)
        items[Self.firstPage] = Item(id: Self.firstPage, book: Self.firstBook, name: "Page 1", rank: 0, trashed: false)
    }

    public var books: [Item] { ordered(in: nil) }
    public var trash: [Item] {
        items.values.filter { $0.trashed && ($0.book.flatMap { items[$0]?.trashed } != true) }
            .sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
    }
    public func pages(in book: UUID) -> [Item] { ordered(in: book) }
    public func visible(_ id: UUID) -> Bool {
        guard let page = items[id], let book = page.book else { return false }
        return !page.trashed && items[book]?.trashed == false
    }
    public var firstVisible: UUID? {
        for book in books {
            if let item = pages(in: book.id).first { return item.id }
        }
        return nil
    }

    private func ordered(in book: UUID?) -> [Item] {
        items.values.filter { $0.book == book && !$0.trashed }
            .sorted { ($0.rank, $0.id.uuidString) < ($1.rank, $1.id.uuidString) }
    }

    static func title(_ name: String) throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 100, clean.utf8.count <= 1024,
              clean.rangeOfCharacter(from: .controlCharacters) == nil else { throw Problem.name }
        return clean
    }

    /// Each field occupies a separate Automerge key. A simultaneous rename
    /// cannot undo a peer's deletion, membership or ordering change.
    mutating func apply(_ edit: Edit) throws -> [String: String] {
        var writes = [String: String]()
        func create(_ id: UUID, _ book: UUID?, _ name: String, _ library: inout Library, at position: Int? = nil) throws {
            guard id != Self.catalogID, library.items[id] == nil else { throw Problem.invalid }
            if let book {
                guard let parent = library.items[book], parent.book == nil, !parent.trashed else { throw Problem.missing }
            }
            let rank = position ?? ((library.ordered(in: book).last?.rank ?? -1) + 1)
            let title = try Self.title(name)
            library.items[id] = Item(id: id, book: book, name: title, rank: rank, trashed: false)
            writes["entry:\(id)"] = book?.uuidString ?? "book"
            writes["title:\(id)"] = title
            writes["rank:\(id)"] = String(rank)
        }
        switch edit {
        case let .importPDF(book, name, source, pages):
            guard pages.count == source.pageCount else { throw Problem.invalid }
            try create(book, nil, name, &self)
            writes["pdf:\(book)"] = source.descriptor
            for (offset, page) in pages.enumerated() {
                try create(page, book, "Page \(offset + 1)", &self, at: offset)
                items[page]?.background = PDFBackground(source: source, number: offset + 1)
                writes["pdfPage:\(page)"] = String(offset + 1)
            }
        case let .newBook(id, page, name):
            try create(id, nil, name, &self)
            try create(page, id, "Page 1", &self)
        case let .newPage(id, book, name):
            try create(id, book, name, &self)
        case let .rename(id, name):
            guard items[id]?.trashed == false else { throw Problem.missing }
            let title = try Self.title(name)
            guard title != items[id]?.name else { break }
            items[id]?.name = title
            writes["title:\(id)"] = title
        case let .trash(id, flag):
            guard let item = items[id], item.trashed != flag else { throw Problem.missing }
            items[id]?.trashed = flag
            writes["trash:\(id)"] = flag ? "1" : "0"
        case let .move(id, distance):
            guard let item = items[id], !item.trashed, distance == 1 || distance == -1 else { throw Problem.missing }
            var order = ordered(in: item.book)
            guard let from = order.firstIndex(where: { $0.id == id }),
                  order.indices.contains(from + distance) else { throw Problem.missing }
            order.swapAt(from, from + distance)
            for (rank, entry) in order.enumerated() where rank != entry.rank {
                items[entry.id]?.rank = rank
                writes["rank:\(entry.id)"] = String(rank)
            }
        }
        return writes
    }

    init(fields: [String: String]) throws {
        self.init()
        for (key, parent) in fields where key.hasPrefix("entry:") {
            guard let id = UUID(uuidString: String(key.dropFirst(6))), id != Self.catalogID,
                  items[id] == nil, parent == "book" || UUID(uuidString: parent) != nil else { throw Problem.invalid }
            items[id] = Item(id: id, book: UUID(uuidString: parent), name: "", rank: 0, trashed: false)
        }
        var sources = [UUID: PDFSource]()
        for (id, entry) in items where entry.book == nil {
            if let raw = fields["pdf:\(id)"] { sources[id] = try PDFSource(descriptor: raw) }
        }
        for (id, var entry) in items {
            if let parent = entry.book {
                guard let book = items[parent], book.book == nil else { throw Problem.invalid }
                if let raw = fields["pdfPage:\(id)"] {
                    guard let source = sources[parent], let number = Int(raw),
                          (1...source.pageCount).contains(number) else { throw Problem.invalid }
                    entry.background = PDFBackground(source: source, number: number)
                }
            }
            entry.name = try Self.title(fields["title:\(id)"] ?? entry.name)
            guard let rank = Int(fields["rank:\(id)"] ?? "0"), (0...Int.max/2).contains(rank) else { throw Problem.invalid }
            entry.rank = rank
            entry.trashed = fields["trash:\(id)"] == "1"
            items[id] = entry
        }
    }
}
