import DoodleKit
import ImageIO
import PencilKit
import UniformTypeIdentifiers

/// Freeze the exact reviewed pixels. The provider gets no access to page state.
struct InkSnapshot: Identifiable {
    let id = UUID()
    let pageID: UUID
    let revision: Int
    let bounds: CGRect
    private(set) var drawing: PKDrawing
    let region: PDFRegion?
    private let inkVersion: UUID
    private(set) var png: Data
    private(set) var preview: CGImage
    private var original: (png: Data, preview: CGImage)?

    var includesHandwriting: Bool { original != nil }

    var paperOnly: Self {
        guard let original else { return self }
        var copy = self
        copy.drawing = PKDrawing()
        copy.png = original.png
        copy.preview = original.preview
        copy.original = nil
        return copy
    }

    @MainActor init(page: Page, selected: Set<UUID>) throws {
        let ink = page.selection(selected)
        let rect = ink.bounds.insetBy(dx: -12, dy: -12).integral
        guard !selected.isEmpty, ink.strokes.count == selected.count, !rect.isEmpty,
              rect.width.isFinite, rect.height.isFinite else { throw AIError.crop }
        let scale = min(4, 2048 / max(rect.width, rect.height))
        let image = ink.paperImage(from: rect, scale: scale)
        #if os(iOS)
        let pixels = image.cgImage
        #else
        let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
        guard let pixels, let context = CGContext(data: nil, width: pixels.width, height: pixels.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw AIError.crop }
        let frame = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.draw(pixels, in: frame)
        guard let opaque = context.makeImage() else { throw AIError.crop }
        try self.init(page: page, rect: rect, ink: ink, region: nil, pixels: opaque)
    }

    /// Render both choices locally. PencilKit clips crossing strokes to the
    /// same integer rectangle. Neither bitmap includes the editor UI or AI pins.
    init(page: Page, background: PDFBackground, folder: URL, region: PDFRegion) throws {
        guard region.matches(background) else { throw AIError.crop }
        let rect = region.rect
        let scale = min(4, floor(2048 / max(rect.width, rect.height)))
        let pixels = try background.render(in: folder, scale: scale, region: rect)
        let ink = page.ink(in: region)
        guard !ink.strokes.isEmpty else {
            try self.init(page: page, rect: rect, ink: ink, region: region, pixels: pixels)
            return
        }
        let image = ink.paperImage(from: rect, scale: scale)
        #if os(iOS)
        let strokes = image.cgImage
        #else
        let strokes = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
        guard let strokes, let context = CGContext(data: nil, width: pixels.width, height: pixels.height,
              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw AIError.crop }
        let frame = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        context.draw(pixels, in: frame)
        context.draw(strokes, in: frame)
        guard let composite = context.makeImage() else { throw AIError.crop }
        try self.init(page: page, rect: rect, ink: ink, region: region, pixels: composite)
        original = try Self.encode(pixels)
    }

    private init(page: Page, rect: CGRect, ink: PKDrawing, region: PDFRegion?, pixels: CGImage) throws {
        self.region = region
        inkVersion = page.inkVersion
        pageID = page.id
        revision = page.revision
        bounds = rect
        drawing = ink
        (png, preview) = try Self.encode(pixels)
    }

    private static func encode(_ pixels: CGImage) throws -> (Data, CGImage) {
        let bytes = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw AIError.crop }
        CGImageDestinationAddImage(dest, pixels, nil)
        guard CGImageDestinationFinalize(dest),
              let source = CGImageSourceCreateWithData(bytes, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw AIError.crop }
        return (bytes as Data, decoded)
    }

    func canAttach(to page: Page, background: PDFBackground? = nil) -> Bool {
        guard page.id == pageID else { return false }
        guard let region else { return page.accepts(drawing) }
        return region.matches(background) &&
            (!includesHandwriting || page.inkVersion == inkVersion || page.matches(drawing, in: region))
    }

    var staleMessage: String {
        region == nil ? "The ink changed. Select the handwriting again." : "The page changed. Select the PDF region again."
    }

    func matches(_ page: Page, background: PDFBackground? = nil) -> Bool {
        if region != nil { return canAttach(to: page, background: background) }
        let current = page.selection(Set(drawing.strokes.map(\.id)))
        return page.id == pageID && current.strokes.elementsEqual(drawing.strokes, by: { $0.matches($1) })
    }
}
