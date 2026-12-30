import CoreText
import DoodleKit
import SwiftUI

extension TextBlock {
    // Use the same page-space box for interaction, AI placement and printing.
    var frame: CGRect {
        let font = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
        let source = NSAttributedString(string: text + "\u{200B}", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font
        ])
        let measure = CTFramesetterSuggestFrameSizeWithConstraints(
            CTFramesetterCreateWithAttributedString(source), CFRange(), nil,
            CGSize(width: placement.width - 18, height: PDFBackground.surface.height), nil)
        return CGRect(x: placement.x, y: placement.y, width: placement.width,
                      height: min(PDFBackground.surface.height - placement.y, max(48, ceil(measure.height) + 22)))
    }
}

struct TextBlockLayer: View {
    let editor: Editor
    @State private var selection: UUID?
    @State private var draft: TextBlock?
    @State private var group = UUID()
    @State private var preview: TextBlock.Placement?
    @FocusState private var focused: Bool
    private let accent = Color(red: 0.04, green: 0.43, blue: 0.36)

    private var current: TextBlock? {
        guard let selection else { return nil }
        if let block = editor.page.textBlocks[selection] { return block.deleted ? nil : block }
        return draft?.id == selection ? draft : nil
    }

    private var displayed: TextBlock? {
        guard var block = current else { return nil }
        if let preview { block.placement = preview }
        return block
    }

    var body: some View {
        let active = editor.tool == .text
        let pageID = editor.page.id
        ZStack(alignment: .topLeading) {
            if active {
                Color.clear.contentShape(Rectangle()).onTapGesture { point in
                    if selection != nil { finish(); return }
                    let new = TextBlock(placement: .init(x: point.x - 9, y: point.y - 18), text: "")
                    draft = new
                    select(new)
                }
            }
            ForEach(editor.page.visibleBlocks) { block in
                if !active || selection != block.id {
                    let rect = block.frame
                    Text(verbatim: block.text)
                        .font(.custom("Helvetica", fixedSize: 18)).foregroundStyle(.black)
                        .padding(.horizontal, 9).padding(.vertical, 8)
                        .frame(width: rect.width, height: rect.height, alignment: .topLeading)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(active ? accent.opacity(0.5) : .clear,
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .contentShape(Rectangle()).onTapGesture { select(block) }
                        .accessibilityIdentifier("placedText")
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            if active, let block = displayed {
                editing(block, pageID: pageID)
            }
        }
        .frame(width: PDFBackground.surface.width, height: PDFBackground.surface.height, alignment: .topLeading)
        .coordinateSpace(name: "textSurface")
        .onChange(of: editor.tool) { _, _ in finish() }
        .onChange(of: current?.id) { _, id in if id == nil { finish() } }
    }

    private func select(_ block: TextBlock) {
        selection = block.id
        group = UUID()
        preview = nil
    }

    private func finish() {
        selection = nil
        draft = nil
        focused = false
        preview = nil
    }

    @ViewBuilder private func editing(_ block: TextBlock, pageID: UUID) -> some View {
        let rect = block.frame
        TextEditor(text: Binding(get: { editor.page.textBlocks[block.id]?.text ?? block.text }, set: { text in
            guard var value = current, value.id == block.id else { return }
            value.text = text
            editor.editBlock(value, on: pageID, group: group)
        }))
        .scrollContentBackground(.hidden)
        .font(.custom("Helvetica", fixedSize: 18))
        .padding(.horizontal, 4)
        .frame(width: rect.width, height: rect.height)
        .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(accent, lineWidth: 1.5))
        .accessibilityLabel("Text box").accessibilityIdentifier("textBoxEditor")
        .focused($focused).onAppear { focused = true }.id(block.id)
        .position(x: rect.midX, y: rect.midY)

        HStack(spacing: 0) {
            handle("arrow.up.and.down.and.arrow.left.and.right", label: "Move", resize: false, pageID: pageID)
            handle("arrow.left.and.right", label: "Resize", resize: true, pageID: pageID)
            Divider().frame(height: 18)
            Button {
                if var value = current, editor.page.textBlocks[value.id] != nil {
                    value.deleted = true
                    editor.editBlock(value, on: pageID)
                }
                finish()
            } label: { Image(systemName: "trash").frame(width: 42, height: 40) }
            .accessibilityLabel("Delete text box").accessibilityIdentifier("deleteBox")
            Button { finish() } label: { Image(systemName: "checkmark").frame(width: 42, height: 40) }
                .accessibilityLabel("Finish editing").accessibilityIdentifier("finishBox")
                .keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.plain).foregroundStyle(accent).font(.system(size: 16, weight: .medium))
        .background(.white, in: Capsule()).shadow(color: .black.opacity(0.16), radius: 5, y: 2)
        .position(x: min(676, max(92, rect.midX)), y: rect.minY >= 50 ? rect.minY - 26 : min(rect.maxY + 26, 872))
    }

    private func handle(_ icon: String, label: String, resize: Bool, pageID: UUID) -> some View {
        Image(systemName: icon)
            .frame(width: 42, height: 40).contentShape(Rectangle())
            .accessibilityLabel(label + " text box").accessibilityIdentifier(label + "Box")
            .help(label + " text box")
            .gesture(DragGesture(coordinateSpace: .named("textSurface"))
                .onChanged { drag in
                    guard let start = current?.placement else { return }
                    let delta = drag.translation
                    if resize {
                        preview = .init(x: start.x, y: start.y,
                                        width: min(PDFBackground.surface.width - start.x, start.width + delta.width))
                    } else {
                        preview = .init(x: start.x + delta.width, y: start.y + delta.height, width: start.width)
                    }
                }
                .onEnded { _ in
                    defer { preview = nil }
                    guard let preview, var value = current else { return }
                    value.placement = preview
                    if editor.page.textBlocks[value.id] == nil { draft = value }
                    else { editor.editBlock(value, on: pageID) }
                })
    }
}
