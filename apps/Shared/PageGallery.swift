import DoodleKit
import SwiftUI

private let jade = Color(red: 0.04, green: 0.43, blue: 0.36)

/// Only visible cells request thumbnails. A single queue bounds simultaneous
/// SQLite replays and PencilKit renders even when the user scrolls rapidly.
private actor ThumbnailRenderer {
    static let shared = ThumbnailRenderer()

    func preview(_ item: Library.Item, at location: LibraryLocation, active: Page?) throws -> CGImage {
        try Task.checkCancellation()
        let page = try active ?? location.snapshot(item.id)
        try Task.checkCancellation()
        let scale: CGFloat = 0.375
        guard let context = CGContext(data: nil, width: 288, height: 384, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw PDFSource.Problem.render
        }
        context.scaleBy(x: scale, y: scale)
        try PageArtwork.draw(page, item: item, folder: location.assets, context: context, scale: scale)
        guard let image = context.makeImage() else { throw PDFSource.Problem.render }
        return image
    }
}

private struct Thumbnail: View {
    let editor: Editor
    let item: Library.Item
    let index: Int
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        let selected = editor.currentID == item.id
        let ready = !editor.shared || editor.offline.available(item)
        VStack(spacing: 8) {
            Color.white.aspectRatio(0.75, contentMode: .fit)
                .overlay {
                    if !ready {
                        Image(systemName: "icloud.and.arrow.down").font(.title2).foregroundStyle(.secondary)
                    } else if let image {
                        Image(decorative: image, scale: 2).resizable()
                    } else if failed {
                        Image(systemName: "exclamationmark.triangle")
                    } else { ProgressView() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? jade : .gray.opacity(0.25),
                                                                 lineWidth: selected ? 3 : 1))
                .overlay(alignment: .bottomTrailing) {
                    Text("\(index + 1)").font(.caption.bold().monospacedDigit())
                        .foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 4)
                        .background(selected ? jade : Color.black.opacity(0.62), in: Capsule()).padding(6)
                }
            Text(item.name).lineLimit(1).font(.subheadline.weight(selected ? .bold : .regular))
                .foregroundStyle(selected ? jade : Color.primary)
        }
        .task(id: ready) {
            guard ready else { return }
            do {
                let result = try await ThumbnailRenderer.shared.preview(item, at: editor.location,
                                                                         active: selected ? editor.page : nil)
                try Task.checkCancellation()
                image = result
            } catch { if !Task.isCancelled { failed = true } }
        }
        .onDisappear { image = nil }
    }
}

struct PageGallery: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""

    var body: some View {
        let pages = editor.pages
        let number = Int(input.trimmingCharacters(in: .whitespaces))
        let valid = number.map { $0 > 0 && $0 <= pages.count } ?? false
        VStack(spacing: 0) {
            HStack {
                Label("Pages", systemImage: "square.grid.2x2.fill").font(.title2.bold()).foregroundStyle(jade)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(18)
            HStack(spacing: 10) {
                Text("Go to page")
                TextField("1–\(pages.count)", text: $input)
                    .textFieldStyle(.roundedBorder).frame(width: 96)
                    .accessibilityIdentifier("jumpNumber")
                    #if os(iOS)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(.go)
                    #endif
                    .onSubmit { if valid, let number { open(pages[number - 1].id) } }
                Text("of \(pages.count)").foregroundStyle(.secondary)
                Button("Go") { if valid, let number { open(pages[number - 1].id) } }
                    .buttonStyle(.borderedProminent).disabled(!valid).accessibilityIdentifier("jumpGo")
                Spacer()
            }.padding(.horizontal, 18).padding(.bottom, 16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 125, maximum: 185), spacing: 16)], spacing: 20) {
                        ForEach(Array(pages.enumerated()), id: \.element.id) { index, item in
                            Button { open(item.id) } label: {
                                Thumbnail(editor: editor, item: item, index: index)
                            }.buttonStyle(.plain).id(item.id)
                                .accessibilityLabel("Page \(index + 1), \(item.name)")
                                .accessibilityIdentifier("thumbnail\(index + 1)")
                        }
                    }.padding(20)
                }.background(jade.opacity(0.045))
                    .onAppear { proxy.scrollTo(editor.currentID, anchor: .center) }
            }
        }.frame(idealWidth: 700, idealHeight: 620).tint(jade).background(.white)
    }

    private func open(_ id: UUID) {
        guard editor.canNavigate else { return }
        dismiss()
        Task { await editor.navigate(to: id) }
    }
}
