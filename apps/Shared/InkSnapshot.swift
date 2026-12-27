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
    let drawing: PKDrawing
    let png: Data
    let preview: CGImage

    @MainActor init(page: Page, selected: Set<UUID>) throws {
        let ink = page.selection(selected)
        let rect = ink.bounds.insetBy(dx: -12, dy: -12).integral
        guard !selected.isEmpty, ink.strokes.count == selected.count, !rect.isEmpty,
              rect.width.isFinite, rect.height.isFinite else { throw AIError.crop }
        let scale = min(4, 2048 / max(rect.width, rect.height))
        let image = ink.image(from: rect, scale: scale)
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
        let bytes = NSMutableData()
        guard let opaque = context.makeImage(),
              let dest = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { throw AIError.crop }
        CGImageDestinationAddImage(dest, opaque, nil)
        guard CGImageDestinationFinalize(dest),
              let source = CGImageSourceCreateWithData(bytes, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw AIError.crop }
        pageID = page.id
        revision = page.revision
        bounds = rect
        drawing = ink
        png = bytes as Data
        preview = decoded
    }

    func canAttach(to page: Page) -> Bool {
        page.id == pageID && page.accepts(drawing)
    }

    func matches(_ page: Page) -> Bool {
        let current = page.selection(Set(drawing.strokes.map(\.id)))
        return page.id == pageID && current.strokes.elementsEqual(drawing.strokes, by: { $0.matches($1) })
    }
}
