import CoreText
import DoodleKit
import PencilKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum PDFExportError: LocalizedError {
    case missing, incomplete, failed
    var errorDescription: String? {
        switch self {
        case .missing: "Use Download for Offline in the library to get all pages before exporting."
        case .incomplete: "This page has unresolved changes or missing attachments. Check sync before exporting."
        case .failed: "Couldn’t create a complete PDF. No file was exported."
        }
    }
}

enum PageArtwork {
    static let sheet = CGRect(origin: .zero, size: Page.size)

    /// PDF contexts have a bottom-left origin. The ink surface occupies the
    /// bottom 896 points, with the same top margin as the interactive editor.
    @discardableResult static func draw(_ page: Page, item: Library.Item, folder: URL,
                                       context: CGContext, scale: CGFloat) throws -> [(String, Int)] {
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(sheet)
        try item.background?.draw(in: folder, context: context)
        let shown = text(page.text, in: CGRect(x: 39, y: 908, width: 690, height: 96), context: context)
        let bounds = PDFBackground.surface
        let region = page.drawing.bounds.integral.intersection(bounds)
        if !region.isEmpty {
            let native = page.drawing.paperImage(from: region, scale: scale)
            #if os(macOS)
            let pixels = native.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #else
            let pixels = native.cgImage
            #endif
            guard let pixels else { throw PDFExportError.failed }
            context.draw(pixels, in: CGRect(x: region.minX, y: bounds.height - region.maxY,
                                             width: region.width, height: region.height))
        }
        var overflow = [(page.text, shown)]
        for block in page.visibleBlocks {
            let used = text(block.text, in: boxRect(block), context: context, size: 18)
            if used < block.text.utf16.count { overflow.append((block.text, used)) }
        }
        for (index, placement) in page.placements().enumerated() {
            let center = CGPoint(x: placement.rect.midX, y: bounds.height - placement.rect.midY)
            context.saveGState()
            if let anchor = placement.anchor {
                context.setStrokeColor(red: 0.04, green: 0.43, blue: 0.36, alpha: 0.65)
                let start = CGPoint(x: min(max(center.x, anchor.minX), anchor.maxX),
                                    y: min(max(bounds.height - center.y, anchor.minY), anchor.maxY))
                if placement.note.pdfRegion != nil {
                    context.stroke(CGRect(x: anchor.minX, y: bounds.height - anchor.maxY,
                                          width: anchor.width, height: anchor.height))
                }
                context.move(to: CGPoint(x: start.x, y: bounds.height - start.y))
                context.addLine(to: center)
                context.strokePath()
            }
            let label = "AI \(index + 1)"
            let box = CGRect(x: center.x - 23, y: center.y - 12, width: 46, height: 24)
            context.setFillColor(red: 0.04, green: 0.43, blue: 0.36, alpha: 1)
            context.addPath(CGPath(roundedRect: box, cornerWidth: 10, cornerHeight: 10, transform: nil))
            context.fillPath()
            text(label, in: box.insetBy(dx: 6, dy: 4), context: context, size: 12, white: true)
            context.restoreGState()
        }
        return overflow
    }

    static func boxRect(_ block: TextBlock) -> CGRect {
        let frame = block.frame.insetBy(dx: 9, dy: 8)
        return CGRect(x: frame.minX, y: PDFBackground.surface.height - frame.maxY,
                      width: frame.width, height: frame.height)
    }

    @discardableResult static func text(_ value: String, in rect: CGRect, context: CGContext,
                                        size: CGFloat = 21, white: Bool = false) -> Int {
        guard !value.isEmpty else { return 0 }
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let string = NSAttributedString(string: value, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: white ? 1 : 0.12, alpha: 1)
        ])
        let setter = CTFramesetterCreateWithAttributedString(string)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: rect, transform: nil), nil)
        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
        return CTFrameGetVisibleStringRange(frame).length
    }
}

/// Capture order and local availability when the user starts an export. Read
/// one other journal at a time, without opening that page in the live editor.
struct PDFSelection: Sendable {
    let location: LibraryLocation
    let items: [Library.Item]
    let current: UUID
    let active: Page
    let start: Int

    @MainActor init(editor: Editor, whole: Bool) throws {
        guard editor.canNavigate, let index = editor.currentIndex else { throw PageError.staleEdit }
        let pages = editor.pages
        items = whole ? pages : [pages[index]]
        guard !editor.shared || items.allSatisfy(editor.offline.available) else { throw PDFExportError.missing }
        start = whole ? 1 : index + 1
        current = editor.currentID
        location = editor.location
        active = editor.page
    }

    func pdf(progress: @escaping @MainActor @Sendable (Int) -> Void = { _ in }) async throws -> Data {
        let writer = try PDFWriter()
        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            let page = try item.id == current ? active : location.snapshot(item.id)
            guard page.pendingAssets.isEmpty, page.hiddenConflicts.isEmpty else { throw PDFExportError.incomplete }
            let number = start + index
            try await writer.add(page, item: item, number: number, folder: location.assets)
            for (offset, note) in page.orderedAnnotations.enumerated() {
                try Task.checkCancellation()
                let heading = "Page \(number)    /    AI \(offset + 1)    ·    \(note.title)    ·    \(note.model)"
                let fragments = try await AnswerBrowser.printable(note)
                for data in fragments { try await writer.note(data, heading: heading) }
            }
            await progress(index + 1)
        }
        try Task.checkCancellation()
        return await writer.finish()
    }
}

private actor PDFWriter {
    private let data: NSMutableData
    private let context: CGContext

    init() throws {
        let bytes = NSMutableData()
        var rect = PageArtwork.sheet
        guard let consumer = CGDataConsumer(data: bytes), let pdf = CGContext(consumer: consumer, mediaBox: &rect, nil)
        else { throw PDFExportError.failed }
        data = bytes
        context = pdf
    }

    func add(_ page: Page, item: Library.Item, number: Int, folder: URL) throws {
        try autoreleasepool {
            context.beginPDFPage(nil)
            let sections: [(String, Int)]
            do {
                defer { context.endPDFPage() }
                sections = try PageArtwork.draw(page, item: item, folder: folder, context: context, scale: 2)
            }
            for (string, shown) in sections {
                try continuation(string, from: shown, number: number)
            }
        }
    }

    private func continuation(_ string: String, from shown: Int, number: Int) throws {
        var offset = shown
        let full = string as NSString
        while offset < full.length {
            try Task.checkCancellation()
            context.beginPDFPage(nil)
            defer { context.endPDFPage() }
            header("Page \(number)    /    Notes continued")
            let length = PageArtwork.text(full.substring(from: offset),
                in: CGRect(x: 48, y: 48, width: 672, height: 888), context: context)
            guard length > 0 else { throw PDFExportError.failed }
            offset += length
        }
    }

    private func header(_ title: String) {
        PageArtwork.text(title, in: CGRect(x: 48, y: 942, width: 672, height: 42), context: context, size: 16)
    }

    func note(_ data: Data, heading: String) throws {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
              let pdf = doc.page(at: 1) else { throw PDFExportError.failed }
        context.beginPDFPage(nil)
        defer { context.endPDFPage() }
        header(heading)
        let box = pdf.getBoxRect(.mediaBox)
        context.saveGState()
        context.translateBy(x: 48 - box.minX, y: 936 - box.maxY)
        context.drawPDFPage(pdf)
        context.restoreGState()
    }

    func finish() -> Data {
        context.closePDF()
        return data as Data
    }
}

extension AnswerBrowser {
    /// Reuse the offline Markdown and KaTeX renderer. Capture non-overlapping
    /// vertical slices, preferring line breaks and keeping formulas intact.
    @MainActor static func printable(_ note: Annotation) async throws -> [Data] {
        var failed = false
        let view = AnswerBrowser(source: note.content, fontSize: 18, formula: note.kind == .formula) { failed = true }
        view.frame = CGRect(x: 0, y: 0, width: 672, height: 888)
        for _ in 0..<250 {
            if view.rendered || failed { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard view.rendered else { throw PDFExportError.failed }
        let script = """
        await document.fonts.ready;
        const root = document.querySelector('#answer');
        for (const box of root.querySelectorAll('.formula,pre,table')) {
          if (box.scrollWidth > box.clientWidth) {
            const ratio = box.clientWidth / box.scrollWidth;
            box.style.maxWidth = 'none';
            box.style.width = box.scrollWidth + 'px';
            box.style.zoom = ratio;
          }
        }
        const range = document.createRange();
        range.selectNodeContents(root);
        const lines = Array.from(range.getClientRects()).filter(r => r.height > 0 && r.height < 100);
        for (const f of root.querySelectorAll('.formula')) lines.push(f.getBoundingClientRect());
        const end = Math.ceil(root.getBoundingClientRect().bottom);
        const cuts = [];
        let y = 0;
        while (y < end) {
          let cut = Math.min(end, y + 888);
          if (cut < end) {
            for (const r of lines) {
              if (r.top < cut && r.bottom > cut && r.top > y + 300) cut = Math.floor(r.top);
            }
          }
          cuts.push(cut);
          y = cut;
        }
        return cuts;
        """
        guard let cuts = try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
            as? [Int], !cuts.isEmpty else { throw PDFExportError.failed }
        var y = 0
        var result = [Data]()
        for end in cuts {
            try Task.checkCancellation()
            let config = WKPDFConfiguration()
            config.rect = CGRect(x: 0, y: y, width: 672, height: end - y)
            result.append(try await view.pdf(configuration: config))
            y = end
        }
        return result
    }
}

private struct PDFFile: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf]
    let bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw PDFExportError.failed }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

struct PDFExportPanel: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var whole = true
    @State private var completed = 0
    @State private var job: Task<Void, Never>?
    @State private var failure: String?
    @State private var document: PDFFile?
    @State private var saving = false
    @State private var name = ""

    var body: some View {
        let pages = editor.pages
        let count = whole ? pages.count : 1
        let missing = whole && editor.shared && !pages.allSatisfy(editor.offline.available)
        VStack(alignment: .leading, spacing: 18) {
            Text("Export PDF").font(.title2.bold())
            Picker("Pages", selection: $whole) {
                Text("Entire notebook").tag(true)
                Text("Current page").tag(false)
            }.pickerStyle(.segmented).disabled(job != nil)
            if missing {
                Text(PDFExportError.missing.localizedDescription).foregroundStyle(.secondary)
            } else if job != nil {
                ProgressView("Preparing \(completed) of \(count)", value: Double(completed), total: Double(count))
            } else {
                Text("Includes saved handwriting and text. Numbered AI notes follow their source page.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let failure { Text(failure).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { job?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Export…", action: start).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("savePDF")
                    .disabled(missing || job != nil || !editor.canNavigate)
            }
        }.padding(24).frame(idealWidth: 420, maxWidth: 500)
        .interactiveDismissDisabled(job != nil)
        .fileExporter(isPresented: $saving, document: document, contentType: .pdf, defaultFilename: name) { result in
            document = nil
            switch result {
            case .success: dismiss()
            case .failure(let error): failure = error.localizedDescription
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private func start() {
        failure = nil
        completed = 0
        let title = editor.library.items[whole ? editor.currentBook : editor.currentID]?.name ?? "Notebook"
        name = title.replacingOccurrences(of: "/", with: "-") + " - Annotated.pdf"
        job = Task {
            defer { job = nil }
            do {
                let selection = try PDFSelection(editor: editor, whole: whole)
                let data = try await selection.pdf { completed = $0 }
                try Task.checkCancellation()
                document = PDFFile(data)
                saving = true
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}
