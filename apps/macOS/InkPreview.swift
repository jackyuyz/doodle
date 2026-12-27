import DoodleKit
import PencilKit
import SwiftUI

struct InkPreview: View {
    let drawing: PKDrawing
    @State private var image: NSImage?

    var body: some View {
        let rect = CGRect(x: 0, y: 0, width: Page.size.width, height: Page.size.height - Page.textHeight)
        Color.clear
            .overlay {
                if let image { Image(nsImage: image).resizable() }
            }
            .task(id: drawing) {
                image = drawing.strokes.isEmpty ? nil : drawing.image(from: rect, scale: 2)
            }
    }
}
