import DoodleKit
import PencilKit
import SwiftUI

/// Keep native ink compositing inside each tile. Cache images, never edits.
/// One actor per visible sheet serializes raster work away from Pencil input.
actor InkTileRenderer {
    struct Frame: Sendable {
        let pageID: UUID
        let version: UUID
        let images: [Int: CGImage]
        let count: Int
        let redrawn: Set<Int>
    }

    // A displayed frame owns all visible tiles. Bound references retained
    // across frames separately and mark evicted cells for reconstruction.
    private let budget: Int
    init(budget: Int = 12 * 1024 * 1024) { self.budget = budget }

    var retainedBytes: Int { images.values.reduce(0) { $0 + $1.bytesPerRow * $1.height } }

    func discard() {
        images.removeAll()
        pending.removeAll()
        grid = InkGrid()
        version = nil
        pageID = nil
    }

    private var grid = InkGrid()
    private var images = [Int: CGImage]()
    private var pending = Set<Int>()
    private var pageID: UUID?
    private var version: UUID?

    func selectionGrid(for expected: UUID) -> InkGrid? {
        version == expected ? grid : nil
    }

    func render(_ page: Page) throws -> Frame {
        try Task.checkCancellation()
        if page.id != pageID {
            images.removeAll()
            grid = InkGrid()
            pending.removeAll()
            pageID = page.id
        }
        // If SwiftUI cancels a frame, the next one must finish its dirty cells too.
        pending.formUnion(grid.update(page.drawing))
        version = page.inkVersion
        let changed = pending
        for cell in changed {
            try Task.checkCancellation()
            try autoreleasepool {
                let drawing = grid.tile(cell)
                if drawing.strokes.isEmpty {
                    images[cell] = nil
                } else {
                    let rect = InkGrid.rect(cell).insetBy(dx: -InkGrid.bleed, dy: -InkGrid.bleed)
                    let native = drawing.paperImage(from: rect, scale: 2)
                    #if os(macOS)
                    let image = native.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    #else
                    let image = native.cgImage
                    #endif
                    guard let image else { throw RenderError.missingBitmap }
                    images[cell] = image
                }
            }
            pending.remove(cell)
        }
        let frame = Frame(pageID: page.id, version: page.inkVersion, images: images,
                          count: grid.strokes.count, redrawn: changed)
        var bytes = retainedBytes
        if bytes > budget {
            for cell in images.keys.sorted() where bytes > budget {
                if let image = images.removeValue(forKey: cell) {
                    bytes -= image.bytesPerRow * image.height
                    pending.insert(cell)
                }
            }
        }
        return frame
    }

    private enum RenderError: Error { case missingBitmap }
}

struct TiledInk: View {
    let page: Page
    var selectionEditor: Editor? = nil
    var preview: CGImage? = nil
    var presented: ((UUID) -> Void)? = nil
    @Environment(\.scenePhase) private var phase
    @State private var renderer = InkTileRenderer()
    @State private var frame: InkTileRenderer.Frame?
    @State private var fallback: Image?

    var body: some View {
        ZStack {
            if let fallback {
                fallback.resizable()
            } else if frame == nil, let preview {
                Image(decorative: preview, scale: 1).resizable()
            } else {
                Canvas { context, _ in
                    guard let frame, frame.pageID == page.id else { return }
                    for (cell, image) in frame.images {
                        let rect = InkGrid.rect(cell)
                        var tile = context
                        tile.clip(to: Path(rect), style: FillStyle(antialiased: false))
                        tile.draw(Image(decorative: image, scale: 2), in:
                            rect.insetBy(dx: -InkGrid.bleed, dy: -InkGrid.bleed))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .onChange(of: frame?.version) { _, version in
            guard version == page.inkVersion, let frame else { return }
            presented?(frame.version)
            #if PHASE0_BENCH
            FrameProbe.shared.ready("ink", count: frame.count)
            #endif
        }
        .task(id: selectionEditor == nil ? nil : frame?.version) {
            guard let selectionEditor, let version = frame?.version,
                  let grid = await renderer.selectionGrid(for: version), !Task.isCancelled else { return }
            selectionEditor.reuseSelectionGrid(grid, version: version)
        }
        .task(id: phase == .background ? nil : page.inkVersion) {
            guard phase != .background else {
                frame = nil
                fallback = nil
                await renderer.discard()
                return
            }
            do {
                let next = try await renderer.render(page)
                try Task.checkCancellation()
                fallback = nil
                frame = next
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let rect = CGRect(x: 0, y: 0, width: Page.size.width, height: Page.size.height - Page.textHeight)
                #if os(macOS)
                fallback = Image(nsImage: page.drawing.paperImage(from: rect, scale: 2))
                #else
                fallback = Image(uiImage: page.drawing.paperImage(from: rect, scale: 2))
                #endif
                presented?(page.inkVersion)
            }
        }
    }
}
