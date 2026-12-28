import DoodleKit
import SwiftUI
import UniformTypeIdentifiers

private let jade = Color(red: 0.04, green: 0.43, blue: 0.36)

private struct NamePrompt: Identifiable {
    let id = UUID()
    let label: String
    let initial: String
    let action: (String) -> Library.Edit
}

struct LibraryBrowser: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var trash = false
    @State private var prompt: NamePrompt?
    @State private var name = ""
    @State private var removal: Library.Item?
    @State private var failure: String?
    @State private var pickPDF = false
    @State private var importing = false
    @FocusState private var typing: Bool

    private var library: Library { editor.library }
    private var book: Library.Item? {
        let choice = selected ?? editor.currentBook
        return library.books.first { $0.id == choice } ?? library.books.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(editor.shared ? "Shared Library" : "Local Library",
                      systemImage: editor.shared ? "arrow.triangle.2.circlepath" : "books.vertical.fill")
                    .font(.title2.bold()).foregroundStyle(jade)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("closeLibrary")
            }.padding(20)
            Divider()
            GeometryReader { area in
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Notebooks").font(.headline).padding(.leading, 10)
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(library.books) { item in
                                    row(item, selected: !trash && item.id == book?.id) {
                                        trash = false
                                        selected = item.id
                                    }
                                }
                            }
                        }
                        Button { choosePDF() } label: {
                            Label("Import PDF", systemImage: "doc.badge.plus")
                        }.accessibilityIdentifier("importPDF").padding(10)
                        Button { newBook() } label: {
                            Label("New Notebook", systemImage: "plus")
                        }.accessibilityIdentifier("newNotebook").padding(10)
                        Divider()
                        Button { trash = true } label: {
                            HStack {
                                Label("Trash", systemImage: "trash")
                                Spacer()
                                Text("\(library.trash.count)").monospacedDigit().foregroundStyle(.secondary)
                            }.padding(10).background(trash ? jade.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 10))
                                .contentShape(Rectangle())
                        }.accessibilityIdentifier("libraryTrash")
                    }
                    .padding(12).frame(width: min(255, area.size.width * 0.39))
                    .background(jade.opacity(0.045))
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        if trash {
                            Text("Trash").font(.title2.bold())
                            if library.trash.isEmpty {
                                ContentUnavailableView("Trash is empty", systemImage: "trash")
                            } else {
                                ScrollView {
                                    LazyVStack(spacing: 6) {
                                        ForEach(library.trash) { item in
                                            HStack {
                                                Image(systemName: item.book == nil ? "book.closed" : "doc")
                                                VStack(alignment: .leading) {
                                                    Text(item.name).lineLimit(2)
                                                    Text(item.book.flatMap { library.items[$0]?.name } ?? "Notebook")
                                                        .font(.caption).foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                Button("Restore") { commit(.trash(item.id, false)) }
                                                    .accessibilityLabel("Restore \(item.name)")
                                            }.padding(.vertical, 8)
                                            Divider()
                                        }
                                    }
                                }
                            }
                        } else if let book {
                            HStack {
                                Text(book.name).font(.title2.bold()).lineLimit(2)
                                Spacer()
                                Button { newPage(in: book.id) } label: {
                                    Label("New Page", systemImage: "plus")
                                }.buttonStyle(.borderedProminent).accessibilityIdentifier("newPage")
                            }
                            let pages = library.pages(in: book.id)
                            if editor.shared && !pages.isEmpty {
                                offlineControls(book, pages: pages)
                            }
                            if pages.isEmpty {
                                ContentUnavailableView("No pages", systemImage: "doc")
                            } else {
                                ScrollView {
                                    LazyVStack(spacing: 5) {
                                        ForEach(Array(pages.enumerated()), id: \.element.id) { index, item in
                                            row(item, selected: editor.currentID == item.id, number: index + 1) {
                                                open(item.id)
                                            }
                                        }
                                    }
                                }
                            }
                        } else {
                            ContentUnavailableView("No notebooks", systemImage: "books.vertical")
                        }
                        Spacer(minLength: 0)
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(minWidth: 460, idealWidth: 760, minHeight: 370, idealHeight: 540)
        .background(.white)
        .buttonStyle(.plain)
        .tint(jade)
        .disabled(!editor.canNavigate || importing)
        .interactiveDismissDisabled(importing)
        .overlay {
            if importing {
                ProgressView("Importing PDF…").padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .fileImporter(isPresented: $pickPDF, allowedContentTypes: [.pdf]) { result in
            do { importFile(try result.get()) }
            catch { failure = error.localizedDescription }
        }
        .sheet(item: $prompt) { entry in
            VStack(alignment: .leading, spacing: 18) {
                Text(entry.label).font(.title2.bold())
                TextField("Name", text: $name).textFieldStyle(.roundedBorder).focused($typing)
                    .accessibilityIdentifier("libraryName").onSubmit { submit(entry) }
                HStack {
                    Button("Cancel") { prompt = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(entry.initial.isEmpty ? "Create" : "Save") { submit(entry) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("saveLibraryName")
                        .disabled(!validName)
                }
            }
            .padding(24).frame(idealWidth: 360, maxWidth: 420)
            .onAppear { typing = true }
            #if os(iOS)
            .presentationDetents([.height(200)])
            #endif
        }
        .confirmationDialog("Move \(removal?.name ?? "item") to Trash?",
                            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                            titleVisibility: .visible, presenting: removal) { item in
            Button("Move to Trash", role: .destructive) { commit(.trash(item.id, true)) }
            Button("Cancel", role: .cancel) { }
        } message: { item in
            Text(item.book == nil ? "You can restore the notebook and its pages from Trash." : "You can restore this page from Trash.")
        }
        .alert("Couldn’t Update Library", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private func choosePDF() {
        #if DEBUG && targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        if let test = environment["DOODLE_TEST_PAGE"], UUID(uuidString: test) != nil,
           let fixture = environment["DOODLE_TEST_PDF"], let bytes = Data(base64Encoded: fixture) {
            let url = URL.temporaryDirectory.appending(path: "Algebra-\(test).pdf")
            do {
                try bytes.write(to: url, options: .atomic)
                importFile(url)
            } catch { failure = error.localizedDescription }
            return
        }
        #endif
        pickPDF = true
    }

    private func importFile(_ url: URL) {
        importing = true
        Task {
            defer { importing = false }
            do { open(try await editor.importPDF(url)) }
            catch { failure = error.localizedDescription }
        }
    }

    private func offlineControls(_ book: Library.Item, pages: [Library.Item]) -> some View {
        let pinned = editor.offline.books.contains(book.id)
        let count = pages.filter(editor.offline.available).count
        return VStack(alignment: .leading, spacing: 6) {
            if pinned {
                HStack {
                    Label(count == pages.count ? "Available offline" : "\(count) of \(pages.count) offline",
                          systemImage: count == pages.count ? "checkmark.icloud" : "icloud.and.arrow.down")
                    Spacer()
                    Menu {
                        Button("Refresh Offline Copy") { editor.download(book.id, enabled: true) }
                        Button("Stop Auto-Download") { editor.download(book.id, enabled: false) }
                    } label: { Image(systemName: "ellipsis.circle").frame(width: 30, height: 26) }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Offline options")
                }
                if count < pages.count { ProgressView(value: Double(count), total: Double(pages.count)) }
            } else {
                Button { editor.download(book.id, enabled: true) } label: {
                    Label("Download for Offline", systemImage: "icloud.and.arrow.down")
                }.accessibilityIdentifier("downloadNotebook")
            }
        }.font(.subheadline).foregroundStyle(jade)
    }

    private func row(_ item: Library.Item, selected: Bool, number: Int? = nil,
                     action: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 9) {
                    if let number {
                        Text("\(number)").monospacedDigit().font(.caption.weight(.semibold))
                            .frame(width: 28, height: 34).background(.white, in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.gray.opacity(0.25)))
                    } else {
                        Image(systemName: "book.closed.fill").font(.title3).foregroundStyle(jade)
                    }
                    Text(item.name).font(.body.weight(selected ? .semibold : .regular)).lineLimit(2)
                    Spacer(minLength: 0)
                    if item.background != nil {
                        Text("PDF").font(.caption2.bold()).foregroundStyle(.secondary)
                    }
                    if number != nil && editor.shared && !editor.offline.available(item) {
                        Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary)
                    }
                    if number != nil && selected { Image(systemName: "checkmark").foregroundStyle(jade) }
                }.frame(minHeight: 42).contentShape(Rectangle())
            }.accessibilityLabel(item.name)
            Menu {
                Button("Rename", systemImage: "pencil") {
                    name = item.name
                    prompt = NamePrompt(label: item.book == nil ? "Rename Notebook" : "Rename Page",
                                        initial: item.name) { .rename(item.id, $0) }
                }
                let siblings = item.book.map { library.pages(in: $0) } ?? library.books
                Button("Move Up", systemImage: "arrow.up") { commit(.move(item.id, by: -1)) }
                    .disabled(siblings.first?.id == item.id)
                Button("Move Down", systemImage: "arrow.down") { commit(.move(item.id, by: 1)) }
                    .disabled(siblings.last?.id == item.id)
                Divider()
                Button("Move to Trash", systemImage: "trash", role: .destructive) { removal = item }
            } label: { Image(systemName: "ellipsis").frame(width: 28, height: 36).contentShape(Rectangle()) }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Options for \(item.name)")
        }
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(selected ? jade.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
    }

    private var validName: Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...100).contains(clean.count) && clean.utf8.count <= 1024 && clean.rangeOfCharacter(from: .controlCharacters) == nil
    }

    private func submit(_ entry: NamePrompt) {
        guard validName, prompt != nil else { return }
        let edit = entry.action(name)
        prompt = nil
        commit(edit)
    }

    private func newBook() {
        name = ""
        prompt = NamePrompt(label: "New Notebook", initial: "") {
            .newBook(id: UUID(), firstPage: UUID(), name: $0)
        }
    }

    private func newPage(in book: UUID) {
        name = ""
        prompt = NamePrompt(label: "New Page", initial: "") { .newPage(id: UUID(), book: book, name: $0) }
    }

    private func open(_ id: UUID) {
        dismiss()
        Task { await editor.navigate(to: id) }
    }

    private func commit(_ edit: Library.Edit) {
        Task {
            do {
                try await editor.editLibrary(edit)
                switch edit {
                case let .newBook(_, page, _), let .newPage(page, _, _): open(page)
                case let .trash(id, false):
                    trash = false
                    selected = library.items[id]?.book ?? id
                default: break
                }
            } catch { failure = error.localizedDescription }
        }
    }
}
