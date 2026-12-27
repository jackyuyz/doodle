import DoodleKit
import PencilKit
import SwiftUI

struct InkCanvas: UIViewRepresentable {
    let editor: Editor

    func makeCoordinator() -> Coordinator { Coordinator(editor) }

    func makeUIView(context: Context) -> PKCanvasView {
        // Establish the full tile area before assigning an existing drawing.
        let size = CGSize(width: Page.size.width, height: Page.size.height - Page.textHeight)
        let view = PKCanvasView(frame: CGRect(origin: .zero, size: size))
        view.contentSize = size
        view.contentInsetAdjustmentBehavior = .never
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isScrollEnabled = false
        view.drawingPolicy = .anyInput
        // Assigning ink before the first window layout can leave the first
        // 512-point tile blank on cold launch. Wait for the canvas to attach.
        let coordinator = context.coordinator
        view.delegate = coordinator
        if editor.page.drawing.strokes.isEmpty {
            coordinator.loaded = true
        } else {
            view.isUserInteractionEnabled = false
            // A fully blank canvas may never send a rendering callback.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak view] in
                if let view { coordinator.loadIfNeeded(view) }
            }
        }
        return view
    }

    static func dismantleUIView(_ view: PKCanvasView, coordinator: Coordinator) {
        view.delegate = nil
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {
        // Observe the page even during initial loading so the first subsequent
        // programmatic change (import, undo or move) reaches the canvas.
        let drawing = editor.page.drawing
        if context.coordinator.loaded, view.drawing != drawing { view.drawing = drawing }
        guard context.coordinator.activeTool != editor.tool else { return }
        context.coordinator.activeTool = editor.tool
        switch editor.tool {
        case .pen: view.tool = PKInkingTool(.pen, color: .black, width: 3)
        case .erase: view.tool = PKEraserTool(.vector)
        case .lasso: break // The overlay owns selection in page coordinates.
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let editor: Editor
        var activeTool: Tool?
        var loaded = false
        init(_ editor: Editor) { self.editor = editor }

        func loadIfNeeded(_ canvas: PKCanvasView) {
            guard !loaded, canvas.delegate === self else { return }
            loaded = true
            canvas.drawing = editor.page.drawing
            canvas.isUserInteractionEnabled = true
        }

        func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) {
            #if PHASE0_BENCH
            FrameProbe.shared.ready("ink", count: canvasView.drawing.strokes.count)
            #endif
            guard !loaded else { return }
            DispatchQueue.main.async { self.loadIfNeeded(canvasView) }
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { editor.beginStroke() }
        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) { editor.endStroke() }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            if loaded { editor.changeInk(canvasView.drawing) }
        }

    }
}

/// Keep PencilKit coordinates constant. Only the containing viewport scales.
struct PadViewport: UIViewControllerRepresentable {
    let editor: Editor

    func makeUIViewController(context: Context) -> Viewport { Viewport(editor) }
    func updateUIViewController(_ controller: Viewport, context: Context) {
        controller.applyZoom(editor.zoom)
    }

    final class Viewport: UIViewController, UIScrollViewDelegate {
        let scroll = UIScrollView()
        let host: UIHostingController<Sheet>
        let editor: Editor

        init(_ editor: Editor) {
            self.editor = editor
            host = UIHostingController(rootView: Sheet(editor: editor))
            super.init(nibName: nil, bundle: nil)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            scroll.frame = view.bounds
            scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            scroll.delegate = self
            scroll.minimumZoomScale = 0.4
            scroll.maximumZoomScale = 3
            scroll.panGestureRecognizer.minimumNumberOfTouches = 2
            scroll.delaysContentTouches = false
            scroll.contentInsetAdjustmentBehavior = .never
            view.addSubview(scroll)
            addChild(host)
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.view.frame = CGRect(origin: .zero, size: Page.size)
            scroll.addSubview(host.view)
            host.didMove(toParent: self)
            scroll.contentSize = Page.size
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            centerPaper()
        }

        func applyZoom(_ zoom: Double) {
            guard !scroll.isZooming, abs(scroll.zoomScale - zoom) > 0.001 else { return }
            scroll.setZoomScale(zoom, animated: false)
        }

        private func centerPaper() {
            let x = max(12, (scroll.bounds.width - scroll.contentSize.width) / 2)
            let y = max(12, (scroll.bounds.height - scroll.contentSize.height) / 2)
            scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
            var offset = scroll.contentOffset
            if scroll.contentSize.width <= scroll.bounds.width { offset.x = -x }
            if scroll.contentSize.height <= scroll.bounds.height { offset.y = -y }
            if scroll.contentOffset != offset { scroll.contentOffset = offset }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { host.view }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPaper() }
        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            editor.zoom = scale
        }
    }
}

// Render from the committed drawing while selecting. A canvas may otherwise
// reuse a stale tile when the same stroke UUID receives a new transform.
struct SelectionSurface: View {
    let editor: Editor
    @State private var preview: UIImage?

    var body: some View {
        let drawing = editor.page.drawing
        ZStack {
            if let preview { Image(uiImage: preview).resizable() }
            LassoOverlay(editor: editor)
        }
        .task(id: drawing) {
            let rect = CGRect(x: 0, y: 0, width: Page.size.width, height: Page.size.height - Page.textHeight)
            preview = drawing.image(from: rect, scale: 2)
        }
    }
}

/// Native PKCanvasView selection can be dismissed by the system edit menu
/// during zoom. Own the lasso state independently of first-responder changes.
struct LassoOverlay: UIViewRepresentable {
    let editor: Editor
    func makeUIView(context: Context) -> LassoView { LassoView(editor) }
    func updateUIView(_ view: LassoView, context: Context) {
        view.updateSelection(editor.page.selection(editor.selected))
    }

    final class LassoView: UIView, UIGestureRecognizerDelegate {
        let editor: Editor
        private let outline = CAShapeLayer()
        private var region: CGRect = .null
        private var trace: UIBezierPath?
        private var origin = CGPoint.zero

        init(_ editor: Editor) {
            self.editor = editor
            super.init(frame: .zero)
            outline.strokeColor = UIColor.systemTeal.cgColor
            outline.fillColor = UIColor.systemTeal.withAlphaComponent(0.08).cgColor
            outline.lineDashPattern = [5, 4]
            outline.lineWidth = 1.5
            layer.addSublayer(outline)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(drag))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            addGestureRecognizer(pan)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(pick)))
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        func updateSelection(_ drawing: PKDrawing) {
            guard trace == nil else { return }
            region = drawing.strokes.isEmpty ? .null : drawing.bounds
            showRegion(region)
        }

        private func showRegion(_ box: CGRect) {
            outline.path = box.isNull ? nil : UIBezierPath(roundedRect: box.insetBy(dx: -8, dy: -8), cornerRadius: 8).cgPath
        }

        @objc private func pick(_ tap: UITapGestureRecognizer) {
            if let id = editor.page.stroke(at: tap.location(in: self), radius: 9 / editor.zoom) {
                editor.selected = [id]
            } else {
                editor.selected.removeAll()
            }
        }

        // UIPanGestureRecognizer can report zero translation at recognition
        // even after moving several points. Capture the original contact.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            origin = touch.location(in: self)
            return true
        }

        @objc private func drag(_ pan: UIPanGestureRecognizer) {
            let location = pan.location(in: self)
            let delta = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
            switch pan.state {
            case .began:
                editor.beginStroke()
                if region.isNull || !region.insetBy(dx: -12, dy: -12).contains(origin) {
                    trace = UIBezierPath()
                    trace?.move(to: origin)
                }
            case .changed, .ended:
                if let path = trace {
                    path.addLine(to: location)
                    outline.path = path.cgPath
                    if pan.state == .ended {
                        path.close()
                        trace = nil
                        editor.selected = editor.page.enclosed(by: path.cgPath)
                        updateSelection(editor.page.selection(editor.selected))
                    }
                } else if !region.isNull {
                    let x = max(-region.minX, min(delta.x, bounds.width - region.maxX))
                    let y = max(-region.minY, min(delta.y, bounds.height - region.maxY))
                    showRegion(region.offsetBy(dx: x, dy: y))
                    if pan.state == .ended {
                        editor.changeInk(editor.page.moving(editor.selected, by: CGSize(width: x, height: y)))
                    }
                }
                if pan.state == .ended { editor.endStroke() }
            default:
                editor.endStroke()
                trace = nil
                showRegion(region)
            }
        }
    }
}
