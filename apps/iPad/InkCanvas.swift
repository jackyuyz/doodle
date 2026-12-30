import DoodleKit
import PencilKit
import SwiftUI

/// A large pen page only needs recent live strokes in PKCanvasView. Erasing
/// still uses the entire native drawing so vector eraser semantics are unchanged.
struct WritingSurface: View {
    let editor: Editor
    @State private var dense: Bool
    @State private var presented: UUID?

    private static var threshold: Int {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["DOODLE_TEST_PAGE"] != nil, env["DOODLE_TEST_OVERLAY"] == "1" { return 1 }
        #endif
        return 2048
    }

    init(editor: Editor) {
        self.editor = editor
        _dense = State(initialValue: editor.strokeCount >= Self.threshold)
    }

    var body: some View {
        let overlay = (editor.tool.isBrush || editor.tool == .pdf || editor.tool == .text) && (editor.strokeActive ? dense : editor.strokeCount >= Self.threshold)
        ZStack {
            if overlay {
                TiledInk(page: editor.page, preview: editor.initialInk) {
                    presented = $0
                    editor.finishPreview()
                }
            }
            InkCanvas(editor: editor, overlay: overlay, presented: presented)
                .id(overlay)
        }
        // Never replace the active pen surface while PencilKit is sampling.
        .onChange(of: editor.strokeActive ? nil : editor.strokeCount, initial: true) { _, count in
            if let count { dense = count >= Self.threshold }
        }
    }
}

struct InkCanvas: UIViewRepresentable {
    let editor: Editor
    let overlay: Bool
    let presented: UUID?

    func makeCoordinator() -> Coordinator { Coordinator(editor, overlay: overlay) }

    func makeUIView(context: Context) -> PKCanvasView {
        // Establish the full tile area before assigning an existing drawing.
        let size = CGSize(width: Page.size.width, height: Page.size.height - Page.textHeight)
        let view = AttachedCanvas(frame: CGRect(origin: .zero, size: size))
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
        if overlay || editor.strokeCount == 0 {
            coordinator.displayed = editor.page.inkVersion
            coordinator.loaded = true
        } else {
            view.isUserInteractionEnabled = false
            // A newly mounted eraser must accept the first gesture, even when
            // an empty native canvas never sends an initial render callback.
            view.attached = { [weak coordinator] canvas in
                coordinator?.loadIfNeeded(canvas)
            }
        }
        return view
    }

    private final class AttachedCanvas: PKCanvasView {
        var attached: ((PKCanvasView) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, attached != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.layoutIfNeeded()
                self.attached?(self)
                self.attached = nil
            }
        }
    }

    static func dismantleUIView(_ view: PKCanvasView, coordinator: Coordinator) {
        view.delegate = nil
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {
        // Observe the page even during initial loading so the first subsequent
        // programmatic change (import, undo or move) reaches the canvas.
        let page = editor.page
        let coordinator = context.coordinator
        if overlay {
            // Wait for the matching frame and the final pressure samples.
            if !editor.strokeActive, coordinator.base != nil,
               presented == page.inkVersion || coordinator.displayed != page.inkVersion {
                coordinator.clearOverlay(view)
            }
        } else if coordinator.loaded, coordinator.displayed != page.inkVersion {
            coordinator.displayed = page.inkVersion
            view.drawing = page.drawing
        }
        let tool = editor.tool
        let brush = editor.brushes[tool]
        guard !editor.strokeActive, coordinator.activeTool != tool || coordinator.activeBrush != brush else { return }
        coordinator.activeTool = tool
        coordinator.activeBrush = brush
        switch tool {
        case .pen, .highlighter:
            if let brush { view.tool = brush.inkingTool(for: tool) }
        case .erase: view.tool = PKEraserTool(.vector)
        case .lasso, .pdf, .text: break // The overlay owns selection in page coordinates.
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let editor: Editor
        var activeTool: Tool?
        var activeBrush: BrushStyle?
        var loaded = false
        var displayed: UUID?
        let overlay: Bool
        var base: PKDrawing?
        init(_ editor: Editor, overlay: Bool) {
            self.editor = editor
            self.overlay = overlay
        }

        func clearOverlay(_ canvas: PKCanvasView) {
            base = nil
            displayed = editor.page.inkVersion
            canvas.drawing = PKDrawing()
        }

        func loadIfNeeded(_ canvas: PKCanvasView) {
            guard !loaded, canvas.delegate === self else { return }
            loaded = true
            displayed = editor.page.inkVersion
            canvas.drawing = editor.page.drawing
            canvas.isUserInteractionEnabled = true
        }

        func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) {
            #if PHASE0_BENCH
            if !overlay { FrameProbe.shared.ready("ink", count: canvasView.drawing.strokes.count) }
            #endif
            guard !loaded else { return }
            DispatchQueue.main.async { self.loadIfNeeded(canvasView) }
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            if overlay && base != nil && displayed != editor.page.inkVersion { clearOverlay(canvasView) }
            editor.beginStroke()
        }
        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) { editor.endStroke() }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            // A local edit is already on screen. Never reinstall a snapshot in
            // response to a save, status change or a native Pencil callback.
            guard loaded, canvasView.delegate === self else { return }
            if overlay {
                let live = canvasView.drawing
                guard !live.strokes.isEmpty else { return }
                if base == nil { base = editor.page.drawing }
                guard let base else { return }
                editor.changeInk(base.appending(live))
            } else {
                editor.changeInk(canvasView.drawing)
            }
            displayed = editor.page.inkVersion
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
            updatePDFViewport()
        }

        private func updatePDFViewport() {
            guard editor.background != nil, !scroll.bounds.isEmpty else { return }
            let visible = host.view.convert(scroll.bounds, from: scroll)
            editor.pdfViewport = visible.offsetBy(dx: 0, dy: -Page.textHeight)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) { updatePDFViewport() }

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
            updatePDFViewport()
        }
    }
}

/// Prepare the moving ink and replacements for its original tiles once per
/// selection. The renderer's committed cache stays intact for cancellation.
private struct LiftedInk: Sendable {
    let image: UIImage
    let rect: CGRect
    let origin: CGPoint
    let background: [Int: CGImage]
}

private extension InkTileRenderer {
    func lift(_ ids: Set<UUID>, from frame: Frame) throws -> LiftedInk? {
        guard !ids.isEmpty, let grid = selectionGrid(for: frame.version) else { return nil }
        let drawing = grid.selection(ids)
        guard !drawing.strokes.isEmpty else { return nil }
        let sheet = CGRect(x: 0, y: 0, width: Page.size.width, height: Page.size.height - Page.textHeight)
        let rect = drawing.bounds.integral.insetBy(dx: -2, dy: -2).intersection(sheet)
        guard !rect.isNull, !rect.isEmpty else { return nil }
        let image = drawing.paperImage(from: rect, scale: 2)
        var background = frame.images
        for cell in frame.images.keys {
            try Task.checkCancellation()
            let area = InkGrid.rect(cell).insetBy(dx: -InkGrid.bleed, dy: -InkGrid.bleed)
            guard area.intersects(rect) else { continue }
            let strokes = grid.tile(cell).strokes
            let kept = strokes.filter { !ids.contains($0.id) }
            guard kept.count != strokes.count else { continue }
            if kept.isEmpty {
                background[cell] = nil
            } else {
                guard let bitmap = PKDrawing(strokes: kept).paperImage(from: area, scale: 2).cgImage else { return nil }
                background[cell] = bitmap
            }
        }
        return LiftedInk(image: image, rect: rect, origin: drawing.bounds.origin, background: background)
    }
}

/// The outline and lifted ink share the same page coordinates and transaction.
/// Keep the last preview until the committed tiles at the drop position arrive.
struct SelectionSurface: UIViewRepresentable {
    let editor: Editor
    func makeUIView(context: Context) -> LassoView { LassoView(editor) }
    func updateUIView(_ view: LassoView, context: Context) {
        view.updateSelection(page: editor.page, ids: editor.selected)
    }
    static func dismantleUIView(_ view: LassoView, coordinator: ()) {
        view.cancel()
    }

    final class LassoView: UIView, UIGestureRecognizerDelegate {
        let editor: Editor
        private let renderer = InkTileRenderer()
        private var renderTask: Task<Void, Never>?
        private var committed: InkTileRenderer.Frame?
        private var fallback: UIImage?
        private var requestedVersion: UUID?
        private var selection = Set<UUID>()
        private var lifted: LiftedInk?
        private let floating = CALayer()
        private let outline = CAShapeLayer()
        private var translation: CGSize?
        private var dragging = false
        private var region: CGRect = .null
        private var trace: UIBezierPath?
        private var origin = CGPoint.zero

        init(_ editor: Editor) {
            self.editor = editor
            super.init(frame: .zero)
            isOpaque = false
            layer.addSublayer(floating)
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

        func cancel() {
            renderTask?.cancel()
            if dragging || trace != nil { editor.endStroke() }
        }

        func updateSelection(page: Page, ids: Set<UUID>) {
            guard page.inkVersion != requestedVersion || ids != selection else { return }
            if ids != selection {
                lifted = nil
                translation = nil
                displayInk()
            }
            requestedVersion = page.inkVersion
            selection = ids
            renderTask?.cancel()
            region = ids.isEmpty ? .null : editor.inkGrid.selection(ids).bounds
            if !dragging, translation != nil { translation = .zero }
            if trace == nil && !dragging { showRegion(region) }
            let current = committed
            renderTask = Task { [weak self, renderer] in
                do {
                    let frame: InkTileRenderer.Frame
                    if let current, current.version == page.inkVersion {
                        frame = current
                    } else {
                        frame = try await renderer.render(page)
                    }
                    try Task.checkCancellation()
                    if let grid = await renderer.selectionGrid(for: frame.version), !Task.isCancelled {
                        self?.editor.reuseSelectionGrid(grid, version: frame.version)
                    }
                    let preview = try await renderer.lift(ids, from: frame)
                    try Task.checkCancellation()
                    guard let self else { return }
                    let changed = committed?.version != frame.version
                    fallback = nil
                    committed = frame
                    lifted = preview
                    if !dragging { translation = nil }
                    displayInk()
                    if changed { setNeedsDisplay() }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    fallback = page.drawing.paperImage(from: bounds, scale: 2)
                    committed = nil
                    lifted = nil
                    displayInk()
                    setNeedsDisplay()
                }
            }
        }

        override func draw(_ rect: CGRect) {
            guard let committed else {
                fallback?.draw(in: bounds)
                return
            }
            let tiles = translation == nil ? committed.images : lifted?.background ?? committed.images
            guard let context = UIGraphicsGetCurrentContext() else { return }
            for (cell, image) in tiles {
                let area = InkGrid.rect(cell)
                context.saveGState()
                context.clip(to: area)
                UIImage(cgImage: image).draw(in: area.insetBy(dx: -InkGrid.bleed, dy: -InkGrid.bleed))
                context.restoreGState()
            }
        }

        private func displayInk() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if let translation, let lifted {
                if floating.contents == nil { setNeedsDisplay() }
                floating.contents = lifted.image.cgImage
                // A second drag can start before the previous drop finishes rendering.
                floating.frame = lifted.rect.offsetBy(dx: region.minX - lifted.origin.x + translation.width,
                                                      dy: region.minY - lifted.origin.y + translation.height)
                if trace == nil { showRegion(region.offsetBy(dx: translation.width, dy: translation.height)) }
            } else {
                if floating.contents != nil { setNeedsDisplay() }
                floating.contents = nil
            }
        }

        private func showRegion(_ box: CGRect) {
            outline.path = box.isNull ? nil : UIBezierPath(roundedRect: box.insetBy(dx: -8, dy: -8), cornerRadius: 8).cgPath
        }

        @objc private func pick(_ tap: UITapGestureRecognizer) {
            if let id = editor.inkGrid.stroke(at: tap.location(in: self), radius: 9 / editor.zoom) {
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
                } else {
                    dragging = true
                }
                fallthrough
            case .changed, .ended:
                if let path = trace {
                    path.addLine(to: location)
                    outline.path = path.cgPath
                    if pan.state == .ended {
                        path.close()
                        trace = nil
                        editor.selected = editor.inkGrid.enclosed(by: path.cgPath)
                        updateSelection(page: editor.page, ids: editor.selected)
                        showRegion(region)
                    }
                } else if !region.isNull {
                    let x = max(-region.minX, min(delta.x, bounds.width - region.maxX))
                    let y = max(-region.minY, min(delta.y, bounds.height - region.maxY))
                    let delta = CGSize(width: x, height: y)
                    translation = delta
                    displayInk()
                    if pan.state == .ended {
                        dragging = false
                        if delta != .zero {
                            editor.changeInk(editor.page.moving(selection, by: delta))
                        } else {
                            translation = nil
                            displayInk()
                        }
                    }
                }
                if pan.state == .ended { editor.endStroke() }
            default:
                editor.endStroke()
                trace = nil
                dragging = false
                translation = nil
                displayInk()
                showRegion(region)
            }
        }
    }
}

/// Keep the native canvas mounted under this transparent input surface. The
/// scroll view still owns two-finger pan and pinch. A single Pencil contact,
/// finger, or pointer drag creates the selection in unscaled paper coordinates.
struct PDFDragInput: UIViewRepresentable {
    let editor: Editor
    let background: PDFBackground
    @Binding var drag: CGRect?

    func makeUIView(context: Context) -> Surface { Surface(self) }
    func updateUIView(_ view: Surface, context: Context) { view.input = self }

    final class Surface: UIView, UIGestureRecognizerDelegate {
        var input: PDFDragInput
        private var origin: CGPoint = .zero

        init(_ input: PDFDragInput) {
            self.input = input
            super.init(frame: .zero)
            isOpaque = false
            backgroundColor = .clear
            let pan = UIPanGestureRecognizer(target: self, action: #selector(selectBox))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            addGestureRecognizer(pan)
            let tap = UITapGestureRecognizer(target: self, action: #selector(clear))
            tap.require(toFail: pan)
            addGestureRecognizer(tap)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            origin = touch.location(in: self)
            return true
        }

        @objc private func clear() { input.editor.pdfRegion = nil }

        @objc private func selectBox(_ pan: UIPanGestureRecognizer) {
            let rect = PDFRegionPicker.crop(from: origin, to: pan.location(in: self))
            switch pan.state {
            case .began, .changed:
                input.drag = rect
            case .ended:
                input.drag = nil
                input.editor.pdfRegion = PDFRegion(background: input.background, rect: rect)
            default:
                input.drag = nil
            }
        }
    }
}
