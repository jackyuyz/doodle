import DoodleKit
import PencilKit
import SwiftUI

private let jade = Color(red: 0.04, green: 0.43, blue: 0.36)

extension Page {
    var orderedAnnotations: [Annotation] {
        annotations.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Identical page-space layout for preview, Mac and iPad. Prefer an open
    /// strip beside the target. On a crowded page, leave a small tappable pin.
    func placements(including proposal: Annotation? = nil) -> [Placement] {
        guard proposal != nil || !annotations.isEmpty else { return [] }
        let surface = CGRect(x: 8, y: 8, width: Self.size.width - 16, height: Self.size.height - Self.textHeight - 16)
        var occupied = drawing.strokes.map { $0.renderBounds.insetBy(dx: -5, dy: -5) }
        var notes = annotations
        if let proposal { notes[proposal.id] = proposal }
        let groups = Dictionary(grouping: notes.values, by: \.sourceIDs)
        let regions = Set(notes.values.compactMap(\.pdfRegion).map(\.rect))
        occupied.append(contentsOf: regions)
        occupied.append(contentsOf: visibleBlocks.map(\.frame))
        return notes.values.sorted { $0.id.uuidString < $1.id.uuidString }.map { note in
            let anchor = note.anchor(in: self)
            let box = anchor ?? note.originalBounds
            func candidates(_ w: CGFloat, _ h: CGFloat) -> [CGRect] {
                let x = min(max(surface.minX, box.midX - w / 2), surface.maxX - w)
                let y = min(max(surface.minY, box.midY - h / 2), surface.maxY - h)
                var slots = [
                    CGRect(x: box.maxX + 16, y: y, width: w, height: h),
                    CGRect(x: box.minX - w - 16, y: y, width: w, height: h)
                ]
                let split = min(max(box.midX, surface.minX + w + 8), surface.maxX - w - 8)
                let origins = (groups[note.sourceIDs]?.count ?? 0) > 1
                    ? [split - w - 8, split + 8, x] : [x, split - w - 8, split + 8]
                for left in origins {
                    slots.append(CGRect(x: left, y: box.maxY + 16, width: w, height: h))
                    slots.append(CGRect(x: left, y: box.minY - h - 16, width: w, height: h))
                }
                return slots.filter { surface.contains($0) }
            }
            func free(_ rect: CGRect) -> Bool { !occupied.contains { $0.intersects(rect) } }
            let cards = note.pdfRegion == nil ? candidates(272, note.kind == .formula ? 112 : 148) : []
            let pins = candidates(48, 42)
            var frame = cards.first(where: free) ?? pins.first(where: free)
            if frame == nil {
                let start = min(max(box.midY, surface.minY), surface.maxY - 42)
                var edge = [CGRect]()
                for i in 0..<17 {
                    let y = surface.minY + CGFloat(i) * 51
                    edge.append(CGRect(x: surface.maxX - 48, y: y, width: 48, height: 42))
                    edge.append(CGRect(x: surface.minX, y: y, width: 48, height: 42))
                }
                edge.sort { abs($0.minY - start) < abs($1.minY - start) }
                frame = edge.first(where: free) ?? pins.first ?? edge[0]
            }
            let rect = frame ?? surface
            occupied.append(rect.insetBy(dx: -6, dy: -6))
            return Placement(note: note, anchor: anchor, rect: rect)
        }
    }
}

struct Placement: Identifiable {
    let note: Annotation
    let anchor: CGRect?
    let rect: CGRect
    var id: UUID { note.id }
    var collapsed: Bool { rect.width < 100 }

    var leader: Path {
        var path = Path()
        if let anchor {
            let start = CGPoint(x: min(max(rect.midX, anchor.minX), anchor.maxX),
                                y: min(max(rect.midY, anchor.minY), anchor.maxY))
            path.move(to: start)
            path.addLine(to: CGPoint(x: rect.midX, y: rect.midY))
        }
        return path
    }
}

extension Annotation {
    var title: String { kind == .formula ? "AI formula" : "AI explanation" }
}

struct AnnotationLayer: View {
    let editor: Editor

    var body: some View {
        let items = editor.page.placements()
        ZStack(alignment: .topLeading) {
            ForEach(items) { item in
                if let region = item.note.pdfRegion {
                    Path(roundedRect: region.rect, cornerRadius: 4)
                        .stroke(jade.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .allowsHitTesting(false)
                }
            }
            ForEach(items) { item in
                item.leader.stroke(jade.opacity(0.6), style: StrokeStyle(lineWidth: 1.4, dash: [4, 4]))
                    .allowsHitTesting(false)
            }
            ForEach(items) { item in
                let note = item.note
                Button {
                    editor.openAnnotation = note
                } label: {
                    VStack(spacing: 0) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                            if !item.collapsed {
                                Text(note.title).font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Image(systemName: item.anchor == nil ? "link.badge.plus" : "arrow.up.right")
                            }
                        }
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 34)
                        .foregroundStyle(jade)
                        if !item.collapsed {
                            AnswerView(source: note.content, formula: note.kind == .formula, compact: true)
                                .id(note.content).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .frame(width: item.rect.width, height: item.rect.height)
                    .background(Color(red: 0.91, green: 0.97, blue: 0.95))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(jade.opacity(0.38)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(note.title)
                .accessibilityIdentifier(note.kind == .formula ? "formulaNote" : "explanationNote")
                .position(x: item.rect.midX, y: item.rect.midY)
            }
        }.frame(width: Page.size.width, height: Page.size.height - Page.textHeight, alignment: .topLeading)
    }
}

/// Miniature of the ink surface, using the same frames as the notebook.
private struct PlacementMap: View {
    let page: Page
    let note: Annotation
    let background: PDFBackground?
    let folder: URL
    @State private var paper: CGImage?
    var body: some View {
        let size = CGSize(width: Page.size.width, height: Page.size.height - Page.textHeight)
        let items = page.placements(including: note)
        Canvas { context, viewport in
            context.scaleBy(x: viewport.width / size.width, y: viewport.height / size.height)
            let rect = CGRect(origin: .zero, size: size)
            if let paper { context.draw(Image(decorative: paper, scale: 1), in: rect) }
            #if os(iOS)
            let image = Image(uiImage: page.drawing.paperImage(from: rect, scale: 0.5))
            #else
            let image = Image(nsImage: page.drawing.paperImage(from: rect, scale: 0.5))
            #endif
            context.draw(image, in: rect)
            for item in items {
                let selected = item.id == note.id
                if selected, let anchor = item.anchor {
                    context.stroke(Path(anchor.insetBy(dx: -6, dy: -6)), with: .color(jade), lineWidth: 6)
                    context.stroke(item.leader, with: .color(jade), lineWidth: 6)
                }
                context.fill(Path(roundedRect: item.rect, cornerRadius: 12), with: .color(selected ? jade : .gray.opacity(0.4)))
            }
        }
        .aspectRatio(size.width / size.height, contentMode: .fit)
        .background(.white).overlay(Rectangle().stroke(.secondary.opacity(0.35)))
        .accessibilityLabel("Placement on page")
        .task(id: background) {
            guard let background else { return }
            let assets = folder
            paper = try? await Task.detached { try background.render(in: assets, scale: 0.5) }.value
        }
    }
}

struct InsertionReview: View {
    let editor: Editor
    let snapshot: InkSnapshot
    let kind: Annotation.Kind
    let choices: [String]
    let back: () -> Void
    let finish: () -> Void
    @State private var id = UUID()
    @State private var index = 0
    @State private var valid = false
    @State private var error: String?
    @State private var committing = false

    var body: some View {
        let source = choices[index]
        let note = snapshot.region.map {
            Annotation(id: id, pageID: snapshot.pageID, region: $0, kind: kind, content: source, model: OpenAI.model)
        } ?? Annotation(id: id, pageID: snapshot.pageID, source: snapshot.drawing,
                              kind: kind, content: source, model: OpenAI.model)
        let stale = !editor.pageVisible || !editor.available || !snapshot.canAttach(to: editor.page, background: editor.background)
        VStack(spacing: 0) {
            HStack {
                Button("Back", systemImage: "chevron.left", action: back)
                Spacer()
                Text("Preview").font(.headline)
                Spacer()
                Button("Cancel", action: finish)
            }.padding(20)
            Divider()
            HStack(spacing: 20) {
                PlacementMap(page: editor.page, note: note, background: editor.background, folder: editor.pdfFolder).frame(width: 120, height: 140)
                VStack(alignment: .leading, spacing: 8) {
                    Label(note.title, systemImage: "sparkles").font(.headline).foregroundStyle(jade)
                    Text("OpenAI · \(note.model)").font(.callout).foregroundStyle(.secondary)
                    if choices.count > 1 {
                        HStack {
                            Button("Previous formula", systemImage: "chevron.left") {
                                valid = false
                                index -= 1
                            }.disabled(index == 0)
                            Text("\(index + 1) of \(choices.count)").monospacedDigit()
                            Button("Next formula", systemImage: "chevron.right") {
                                valid = false
                                index += 1
                            }.disabled(index + 1 == choices.count)
                        }.labelStyle(.iconOnly)
                    }
                }
                Spacer()
            }.padding(18).background(jade.opacity(0.05))
            Divider()
            AnswerView(source: source, formula: kind == .formula) { formulas in
                if choices[index] == source { valid = kind == .explanation || formulas == [source] }
            }.id(source)
            Divider()
            if stale {
                Text(snapshot.staleMessage).foregroundStyle(.orange).padding()
            } else if let error {
                Text(error).foregroundStyle(.red).padding()
            }
            HStack {
                Text(editor.shared ? "Shared Page" : "Local page").foregroundStyle(.secondary)
                Spacer()
                Button("Add to Note") {
                    committing = true
                    Task {
                        do {
                            if let region = snapshot.region {
                                try await editor.apply(.insertPDF(note, reviewed: region, ink: snapshot.includesHandwriting ? snapshot.drawing : nil))
                                editor.tool = .pen
                            } else {
                                try await editor.apply(.insert(note, reviewed: snapshot.drawing))
                            }
                            finish()
                        } catch {
                            self.error = "Couldn’t add this item. Check the selection and try again."
                            committing = false
                        }
                    }
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("confirmInsertion")
                    .disabled(!note.isValid || stale || !valid || editor.saving)
            }.padding(20)
        }.disabled(committing).interactiveDismissDisabled(committing)
    }
}

struct AnnotationDetail: View {
    let editor: Editor
    let note: Annotation
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var preview = ""
    @State private var validated: String?
    @State private var confirmRemoval = false
    @State private var error: String?
    @State private var busy = false

    private func commit(_ edit: AnnotationEdit) {
        busy = true
        Task {
            do {
                try await editor.apply(edit)
                dismiss()
            } catch {
                self.error = "Couldn’t save this change. Reopen the item and try again."
                busy = false
            }
        }
    }

    var body: some View {
        let formula = note.kind == .formula
        let source = formula ? preview : note.content
        let changed = editor.page.annotations[note.id] != note
        let latex = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label(note.title, systemImage: "sparkles").font(.headline).foregroundStyle(jade)
                    Text("OpenAI · \(note.model)" + (note.edited ? " · Edited" : "")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("noteDone")
            }.padding(20)
            Divider()
            if note.anchor(in: editor.page) == nil {
                Text("The original handwriting is no longer available.").foregroundStyle(.secondary).padding()
            }
            if !source.isEmpty {
                AnswerView(source: source, formula: formula) { choices in
                    if source == preview { validated = choices == [source] ? source : "" }
                }.id(source)
            } else { Spacer() }
            if formula {
                VStack(alignment: .leading, spacing: 8) {
                    Text("LaTeX").font(.headline)
                    TextEditor(text: $draft).font(.body.monospaced()).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .frame(height: 105).padding(6)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.35)))
                        .accessibilityIdentifier("latexSource")
                    if latex.isEmpty || latex.utf8.count > 4096 || (preview == latex && validated == "") {
                        Text("Enter a valid formula without math delimiters (up to 4 KB).").foregroundStyle(.red)
                    }
                }.padding(20)
                .task(id: latex) {
                    if preview == latex { return }
                    do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
                    validated = nil
                    preview = latex.utf8.count <= 4096 ? latex : ""
                }
            }
            if changed {
                Text("This item changed on another device. Reopen it to see the latest version.").foregroundStyle(.orange).padding()
            } else if let error { Text(error).foregroundStyle(.red).padding() }
            Divider()
            HStack {
                Button("Remove from Note", role: .destructive) { confirmRemoval = true }
                Spacer()
                if formula {
                    Button("Save Changes") { commit(.revise(note, latex: latex)) }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("saveFormula")
                        .disabled(latex.isEmpty || latex == note.content || validated != latex || preview != latex)
                }
            }.padding(20).disabled(changed || editor.saving)
        }
        #if os(macOS)
        .frame(width: 540, height: 500)
        #endif
        .onAppear { draft = note.content; preview = note.content }
        .alert("Remove this item?", isPresented: $confirmRemoval) {
            Button("Remove", role: .destructive) { commit(.remove(note)) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(note.pdfRegion == nil ? "The original handwriting will stay on the page." : "The original PDF will stay on the page.") }
        .disabled(busy).interactiveDismissDisabled(busy)
        .tint(jade)
    }
}
