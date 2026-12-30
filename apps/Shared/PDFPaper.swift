import DoodleKit
import SwiftUI

/// The 2x base stays visible during a pinch and whenever a detail tile is pending.
private actor PDFRenderer {
    static let shared = PDFRenderer()

    func image(_ background: PDFBackground, folder: URL, scale: CGFloat = 2,
               region: CGRect = PDFBackground.surface) throws -> CGImage {
        try Task.checkCancellation()
        return try background.render(in: folder, scale: scale, region: region)
    }
}

struct PDFDetail: Hashable, Identifiable {
    let col: Int
    let row: Int
    let scale: Int
    var id: Self { self }
    var rect: CGRect { CGRect(x: col * 192, y: row * 224, width: 192, height: 224) }

    static func visible(in viewport: CGRect, scale: CGFloat) -> [Self] {
        guard scale > 2, !viewport.isEmpty else { return [] }
        let level = Int(ceil(min(scale, 6)))
        return (0..<16).compactMap { index in
            let tile = Self(col: index % 4, row: index / 4, scale: level)
            return tile.rect.intersection(viewport).isEmpty ? nil : tile
        }
    }
}

struct PDFPaper: View {
    let editor: Editor
    let background: PDFBackground
    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var error: String?

    var body: some View {
        let folder = editor.pdfFolder
        let tiles = PDFDetail.visible(in: editor.pdfViewport, scale: editor.zoom * displayScale)
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable()
                    .overlay(alignment: .topLeading) {
                        ForEach(tiles) { tile in
                            DetailImage(tile: tile, folder: folder, background: background)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("PDF page \(background.number) of \(background.source.pageCount)")
                    .accessibilityIdentifier("pdfBackground")
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle")
            } else {
                ProgressView("Opening PDF…")
            }
        }
        .frame(width: PDFBackground.surface.width, height: PDFBackground.surface.height)
        .allowsHitTesting(false)
        .task(id: background) {
            image = nil
            error = nil
            do {
                image = try await PDFRenderer.shared.image(background, folder: folder)
                #if PHASE0_BENCH
                ScanProbe.displayScale = displayScale
                ScanProbe.base = background
                #endif
            }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

private struct DetailImage: View {
    let tile: PDFDetail
    let folder: URL
    let background: PDFBackground
    @State private var image: CGImage?

    var body: some View {
        Color.clear.frame(width: tile.rect.width, height: tile.rect.height)
            .overlay {
                if let image { Image(decorative: image, scale: CGFloat(tile.scale)).resizable() }
            }
            .offset(x: tile.rect.minX, y: tile.rect.minY)
            .task(id: background) {
                do {
                    try await Task.sleep(for: .milliseconds(70))
                    image = try await PDFRenderer.shared.image(background, folder: folder,
                                                               scale: CGFloat(tile.scale), region: tile.rect)
                    #if PHASE0_BENCH
                    if ScanProbe.base == background { ScanProbe.tiles.insert(tile) }
                    #endif
                } catch { /* The base layer is still readable. */ }
            }
    }
}

/// The drag surface is inside the same zoomed view as the PDF. Round inward
/// so no extra strip outside the user's rectangle enters the request.
struct PDFRegionPicker: View {
    let editor: Editor
    let background: PDFBackground
    #if os(iOS)
    @State private var drag: CGRect?
    #else
    @GestureState private var drag: CGRect?
    #endif

    static func crop(from start: CGPoint, to end: CGPoint) -> CGRect {
        let left = ceil(min(start.x, end.x)), top = ceil(min(start.y, end.y))
        let right = floor(max(start.x, end.x)), bottom = floor(max(start.y, end.y))
        guard right > left, bottom > top else { return .zero }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
            .intersection(PDFBackground.surface)
    }

    var body: some View {
        let area = PDFBackground.surface
        let color = Color(red: 0.04, green: 0.43, blue: 0.36)
        Canvas { context, _ in
            guard let rect = drag ?? editor.pdfRegion?.rect, !rect.isEmpty else { return }
            var mask = Path(area)
            mask.addRect(rect)
            context.fill(mask, with: .color(.black.opacity(0.12)), style: FillStyle(eoFill: true))
            context.stroke(Path(rect), with: .color(.white), lineWidth: 3)
            context.stroke(Path(rect), with: .color(color), style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
        }
        .frame(width: area.width, height: area.height)
        .contentShape(Rectangle())
        #if os(iOS)
        .overlay { PDFDragInput(editor: editor, background: background, drag: $drag) }
        #else
        .gesture(DragGesture(minimumDistance: 1)
            .updating($drag) { value, state, _ in
                state = Self.crop(from: value.startLocation, to: value.location)
            }
            .onEnded { value in
                let rect = Self.crop(from: value.startLocation, to: value.location)
                editor.pdfRegion = PDFRegion(background: background, rect: rect)
            })
        .onTapGesture { editor.pdfRegion = nil }
        #endif
        .accessibilityElement().accessibilityLabel("Select a PDF region").accessibilityIdentifier("pdfPicker")
    }
}
