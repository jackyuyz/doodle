import DoodleKit
import SwiftUI

private let aiTint = Color(red: 0.04, green: 0.43, blue: 0.36)

/// Work belongs to the presented panel. Closing it cancels the in-flight task.
@MainActor @Observable
private final class AIActivity {
    var message: String?
    var failure: AIError?
    var busy: Bool { task != nil }
    private var task: Task<Void, Never>?

    func run(_ work: @escaping @MainActor () async throws -> String?) {
        guard !busy else { return }
        message = nil
        failure = nil
        task = Task {
            do {
                let text = try await work()
                if !Task.isCancelled { message = text }
            } catch {
                if !Task.isCancelled { failure = error as? AIError ?? .unavailable }
            }
            if !Task.isCancelled { task = nil }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

struct AISettings: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var keys: KeyList?
    @State private var value = ""
    @State private var name = ""
    @State private var adding = false
    @State private var remember = true
    @State private var confirmRemoval = false
    @State private var confirmSession = false
    @State private var activity = AIActivity()
    private let vault = DeviceKey.shared
    var provider: any InkExplainer = OpenAI()

    private func clearDraft() {
        value = ""
        name = ""
        remember = true
        activity.message = nil
        activity.failure = nil
    }

    private func change(_ change: DeviceKey.Change) {
        guard let keys else { return }
        activity.run {
            self.keys = try await vault.change(change, from: keys)
            clearDraft()
            adding = false
            return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("settingsDone")
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("OpenAI").font(.title3.bold())
                        Spacer()
                        if let keys, !keys.entries.isEmpty {
                            Button(adding ? "Cancel" : "Add Key") {
                                clearDraft()
                                adding.toggle()
                            }.accessibilityIdentifier("addKey")
                        }
                    }
                    if let keys {
                        controls(keys)
                    }
                    if activity.busy { ProgressView().controlSize(.small) }
                    if let message = activity.message {
                        Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(aiTint)
                    }
                    if let failure = activity.failure {
                        Text(failure.localizedDescription).foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(activity.busy)
                .padding(20)
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 500)
        #endif
        .tint(aiTint)
        .task {
            do { keys = try await vault.list() }
            catch { activity.failure = error as? AIError ?? .unavailable }
        }
        .alert("Remove “\(keys?.active?.name ?? "")”?", isPresented: $confirmRemoval) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { change(.remove) }
        } message: {
            Text("This removes the key from Doodle on this device. Revoke it separately in OpenAI if needed.")
        }
        .alert("Keep “\(keys?.active?.name ?? "")” for this session only?", isPresented: $confirmSession) {
            Button("Cancel", role: .cancel) {}
            Button("Use for Session", role: .destructive) { change(.remember(false)) }
        } message: {
            Text("Doodle will remove this key from this device’s Keychain. Make sure you have a copy before you quit.")
        }
        .onDisappear { activity.cancel(); clearDraft() }
        .onChange(of: phase) { _, phase in
            if phase == .background { value = ""; name = ""; activity.cancel() }
        }
    }

    @ViewBuilder private func controls(_ keys: KeyList) -> some View {
        let creating = adding || keys.entries.isEmpty
        if creating {
            TextField("Key name (optional)", text: $name)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .accessibilityIdentifier("keyName")
        } else {
            HStack {
                Text("Active key").font(.headline)
                Spacer()
                Menu {
                    ForEach(keys.entries) { entry in
                        Button {
                            change(.activate(entry.id))
                        } label: {
                            let title = entry.name + (entry.remembered ? "" : " · Session only")
                            if entry.id == keys.activeID { Label(title, systemImage: "checkmark") }
                            else { Text(verbatim: title) }
                        }
                    }
                } label: {
                    Text(verbatim: keys.active?.name ?? "Choose Key").lineLimit(1)
                }.accessibilityIdentifier("activeKey")
            }
        }
        if creating || keys.active != nil {
            SecureField(creating ? "OpenAI API key" : "New API key", text: $value)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .privacySensitive()
                .accessibilityIdentifier("apiKey")
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            let storage = creating ? $remember : Binding(
                get: { keys.active?.remembered == true },
                set: { enabled in
                    if enabled { change(.remember(true)) }
                    else { confirmSession = true }
                }
            )
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Remember API key on this device", isOn: storage)
                    .toggleStyle(.switch).accessibilityIdentifier("rememberKey")
                    .disabled(!creating && !value.isEmpty)
                Text(storage.wrappedValue ? "Stored in this device’s Keychain only." :
                     "Session only. This key disappears when Doodle quits.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                let title = remember ? (adding ? "Save & Activate" : "Save Key") : "Use for Session"
                Button(creating ? title : "Replace Key") {
                    change(creating ? .add(name: name, secret: value, remember: remember) : .replace(value))
                }
                .buttonStyle(.borderedProminent)
                .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if !creating {
                    Button("Remove Key", role: .destructive) { confirmRemoval = true }
                }
            }
        }
        Divider()
        Text("Test Connection sends “\(OpenAI.testPrompt)” to \(OpenAI.model) with the active key. No notes are included. API charges may apply.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Button("Test Connection") {
            activity.run {
                try await provider.testConnection(using: keys)
                return "Connected to OpenAI"
            }
        }.disabled(creating || keys.active == nil || !value.isEmpty)
    }
}

struct AskAI: View {
    private let selection: InkSnapshot
    @State private var includeInk = true
    private var snapshot: InkSnapshot { includeInk ? selection : selection.paperOnly }
    let editor: Editor
    let provider: any InkExplainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var question: String

    init(snapshot: InkSnapshot, editor: Editor, provider: any InkExplainer = OpenAI()) {
        self.selection = snapshot
        self.editor = editor
        self.provider = provider
        _question = State(initialValue: snapshot.region == nil
            ? "Explain this step in my handwriting. Show why it works."
            : "Solve the selected PDF problem step by step. Explain your reasoning and check the answer.")
    }
    @State private var activity = AIActivity()
    @State private var keys: KeyList?
    @State private var settings = false
    @State private var showOriginal = false
    @State private var review: Annotation.Kind?
    @State private var formulas: [String] = []

    private func checkKey() async {
        do { keys = try await DeviceKey.shared.list() }
        catch { keys = nil; activity.failure = error as? AIError ?? .unavailable }
    }

    var body: some View {
        let stale = !editor.pageVisible || !editor.available || !snapshot.canAttach(to: editor.page, background: editor.background)
        Group {
            if let review, let answer = activity.message {
                InsertionReview(editor: editor, snapshot: snapshot, kind: review,
                                choices: review == .formula ? formulas : [answer],
                                back: { self.review = nil }, finish: { dismiss() })
            } else {
                conversation(stale: stale)
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 590)
        #endif
        .tint(aiTint)
        .task {
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if let id = env["DOODLE_TEST_PAGE"], UUID(uuidString: id) != nil, let fixture = env["DOODLE_TEST_ANSWER"] {
                activity.message = fixture
            }
            #endif
            await checkKey()
        }
        .sheet(isPresented: $settings, onDismiss: {
            activity.failure = nil
            Task { await checkKey() }
        }) { AISettings() }
        .onDisappear { activity.cancel() }
        .onChange(of: phase) { _, phase in if phase == .background { activity.cancel() } }
    }

    private func conversation(stale: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                Label(activity.message == nil ? "Ask AI" : "OpenAI explanation", systemImage: "sparkles")
                    .font(.title2.bold()).foregroundStyle(aiTint)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("askDone")
            }.padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            if let answer = activity.message {
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Button {
                            showOriginal.toggle()
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: showOriginal ? "chevron.down" : "chevron.right")
                                    .font(.caption.bold()).foregroundStyle(aiTint)
                                Text(verbatim: question).font(.callout).lineLimit(showOriginal ? 4 : 2)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("showOriginal")
                            .accessibilityHint("Show or hide the selected image")
                        Button("Edit Question") {
                            showOriginal = false
                            formulas = []
                            activity.message = nil
                        }.font(.callout).fixedSize()
                    }
                    if showOriginal {
                        Image(decorative: snapshot.preview, scale: 1).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 124).padding(8)
                            .background(.white, in: RoundedRectangle(cornerRadius: 8))
                            .accessibilityElement().accessibilityLabel(snapshot.region == nil ? "Original handwriting" : "Original PDF region")
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(aiTint.opacity(0.055))
                if stale {
                    Text(snapshot.staleMessage)
                        .font(.callout).foregroundStyle(.orange).padding(.horizontal, 20)
                }
                Divider()
                AnswerView(source: answer) { choices in
                    if activity.message == answer { formulas = choices }
                }.accessibilityIdentifier("explanation")
                Divider()
                HStack {
                    Button("Attach Explanation", systemImage: "text.bubble") { review = .explanation }
                        .accessibilityIdentifier("attachExplanation")
                    Spacer()
                    if !formulas.isEmpty {
                        Button("Insert Formula", systemImage: "function") { review = .formula }
                            .buttonStyle(.borderedProminent).accessibilityIdentifier("insertFormula")
                    }
                }.padding(20).disabled(stale)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text(snapshot.region == nil ? "Selected ink" : "Selected PDF region").font(.headline)
                            Spacer()
                            Text("OpenAI · \(OpenAI.model)").font(.caption).foregroundStyle(.secondary)
                        }
                        Image(decorative: snapshot.preview, scale: 1)
                            .resizable().scaledToFit()
                            .frame(maxWidth: .infinity, minHeight: 88, maxHeight: 175)
                            .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.gray.opacity(0.22)))
                            .accessibilityElement().accessibilityLabel("Image to send").accessibilityIdentifier("inkPreview")
                        if selection.includesHandwriting {
                            Toggle("Include handwriting", isOn: $includeInk)
                                .toggleStyle(.switch).disabled(activity.busy)
                                .accessibilityIdentifier("includeInk")
                        }
                        if stale {
                            Text(snapshot.staleMessage)
                                .foregroundStyle(.orange)
                        }
                        Text("Question").font(.headline)
                        TextField("What would you like to understand?", text: $question, axis: .vertical)
                            .lineLimit(2...5).textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("question").disabled(activity.busy)
                        if question.count > 2000 { Text("Limit your question to 2,000 characters.").foregroundStyle(.red) }
                        Text("OpenAI receives this image, your question and the instructions below. API charges may apply.")
                            .foregroundStyle(.secondary)
                        DisclosureGroup("Tutor instructions") {
                            Text(OpenAI.instructions).font(.callout).foregroundStyle(.secondary)
                        }
                        if let failure = activity.failure { Text(failure.localizedDescription).foregroundStyle(.red) }
                    }
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                HStack {
                    if activity.busy {
                        ProgressView().controlSize(.small)
                        Text("Asking OpenAI…")
                        Spacer()
                        Button("Cancel") { activity.cancel() }
                    } else {
                        let title = keys?.active?.name ?? (keys?.entries.isEmpty == false ? "Choose Key" : "Add OpenAI Key")
                        Button(title, systemImage: "key") { settings = true }
                            .lineLimit(1).help("AI Settings")
                        Spacer()
                        Button("Send to OpenAI") {
                            guard let keys else { return }
                            let text = question
                            let png = snapshot.png
                            activity.run { try await provider.explain(png: png, question: text, using: keys) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(stale || keys?.active == nil || question.count > 2000 ||
                                  question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.padding(20)
            }
        }
    }
}
