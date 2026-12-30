import DoodleKit
import PencilKit
import SwiftUI

#if PHASE0_BENCH
struct InkPreview: View {
    let drawing: PKDrawing
    @State private var image: NSImage?

    var body: some View {
        let rect = CGRect(x: 0, y: 0, width: Page.size.width, height: Page.size.height - Page.textHeight)
        Color.clear
            .overlay {
                if let image { Image(nsImage: image).resizable() }
            }
            #if PHASE0_BENCH
            .onChange(of: image) { _, _ in FrameProbe.shared.ready("ink", count: drawing.strokes.count) }
            #endif
            .task(id: drawing) {
                image = drawing.strokes.isEmpty ? nil : drawing.paperImage(from: rect, scale: 2)
            }
    }
}

#endif

struct MacLasso: View {
    let editor: Editor
    @State private var trace: [CGPoint] = []

    var body: some View {
        Canvas { context, _ in
            let outline: Path
            if trace.count > 1 {
                outline = Path { path in path.addLines(trace); path.closeSubpath() }
            } else if !editor.selected.isEmpty {
                let bounds = editor.inkGrid.selection(editor.selected).bounds.insetBy(dx: -8, dy: -8)
                outline = Path(roundedRect: bounds, cornerRadius: 8)
            } else { return }
            context.fill(outline, with: .color(.teal.opacity(0.08)))
            context.stroke(outline, with: .color(.teal), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { event in
                if trace.isEmpty { trace.append(event.startLocation) }
                trace.append(event.location)
            }
            .onEnded { event in
                defer { trace.removeAll() }
                let contour = CGMutablePath()
                contour.addLines(between: trace)
                contour.closeSubpath()
                let box = contour.boundingBox
                if max(box.width, box.height) < 5 {
                    editor.selected = editor.inkGrid.stroke(at: event.location, radius: 9 / editor.zoom).map { [$0] } ?? []
                } else {
                    editor.selected = editor.inkGrid.enclosed(by: contour)
                }
            })
    }
}
