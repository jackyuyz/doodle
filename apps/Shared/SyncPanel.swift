import DoodleKit
import SwiftUI
import UniformTypeIdentifiers

/// An invitation is scoped to one prototype relay. Keep it out of defaults,
/// the document journal, backups and all file exports.
enum Invitation {
    static let directory = URL.applicationSupportDirectory.appending(path: "Doodle")
    static let file = directory.appending(path: "Doodle.doodlepair")

    static func load() -> Pairing? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        // Apply the same protection to development invitations provisioned by Xcode.
        if (try? file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) != true {
            return try? save(text)
        }
        return try? Pairing(text)
    }

    static func updatedCode(in directory: URL, host: String, port: String) throws -> String {
        let url = directory.appending(path: "Doodle.doodlepair")
        let code = try String(contentsOf: url, encoding: .utf8)
        let current = try Pairing(code)
        let fields = code.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|")
        let updated = ([host.trimmingCharacters(in: .whitespacesAndNewlines), port] + fields.suffix(2)).joined(separator: "|")
        guard try Pairing(updated).room == current.room else { throw SyncError.invalidPairing }
        return updated
    }

    static func save(_ text: String, directory: URL = Invitation.directory) throws -> Pairing {
        let pairing = try Pairing(text)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory.appending(path: "Doodle.doodlepair")
        #if os(iOS)
        try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try Data(text.utf8).write(to: url, options: .atomic)
        #endif
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try url.setResourceValues(attributes)
        return pairing
    }
}

struct SyncPanel: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var invitation = ""
    @State private var error: String?
    @State private var importing = false
    @State private var editingAddress = false
    @State private var host = ""
    @State private var port = ""
    @State private var checking: Task<Void, Never>?
    @State private var confirmReplacement = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Page Sync").font(.title2.bold())
                Spacer()
                Button("Done") { checking?.cancel(); dismiss() }
            }
            Group {
                if editingAddress {
                    Text("Change Address").font(.headline)
                    HStack {
                        TextField("Host name or IP", text: $host)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif
                        TextField("Port", text: $port)
                            .frame(width: 80)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    }.textFieldStyle(.roundedBorder)
                    HStack {
                        Button("Back") { editingAddress = false; error = nil }
                        Spacer()
                        Button("Verify & Save") {
                            do {
                                verify(try Invitation.updatedCode(in: editor.location.root, host: host, port: port))
                            } catch { self.error = "Check the host name and port." }
                        }.buttonStyle(.borderedProminent).disabled(host.isEmpty || port.isEmpty)
                    }
                } else {
                    pairingOptions
                }
            }.disabled(checking != nil || !editor.canNavigate)
            if checking != nil { ProgressView("Checking relay…").controlSize(.small) }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(24)
        .frame(idealWidth: 440, maxWidth: 480)
        .onDisappear { checking?.cancel() }
        .alert("Switch shared libraries?", isPresented: $confirmReplacement) {
            Button("Cancel", role: .cancel) { invitation = "" }
            Button("Switch Library") { verify(invitation, replacingLibrary: true) }
        } message: {
            Text("This invitation belongs to another library. Keep your old invitation to return to it. Pending edits stay on this device.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 < 1024 else {
                    throw SyncError.invalidPairing
                }
                connect(try String(contentsOf: url, encoding: .utf8))
            } catch CocoaError.userCancelled {
                return
            } catch { self.error = "Choose the Doodle.doodlepair file from your Mac." }
        }
    }

    @ViewBuilder private var pairingOptions: some View {
        if let pairing = editor.pairing {
            HStack {
                Label("\(pairing.host):\(String(pairing.port))", systemImage: "network")
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Change Address") {
                    host = pairing.host
                    port = String(pairing.port)
                    error = nil
                    editingAddress = true
                }
            }
            if editor.shared {
                if editor.syncStatus == "History mismatch" {
                    Text("A journal differs from the relay. Keep your local copy and check the relay backup before retrying.")
                        .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Text(editor.syncStatus).foregroundStyle(.secondary)
                    Spacer()
                    if !editor.paused && editor.syncStatus != "Synced" {
                        Button("Retry") { editor.startSync() }
                    }
                    Button(editor.paused ? "Resume Sync" : "Work Offline") { editor.togglePause() }
                }
            }
            Button(editor.shared ? "Open Local Library" : "Open Shared Library") {
                Task {
                    await editor.switchPage(to: editor.shared ? nil : pairing)
                    dismiss()
                }
            }.buttonStyle(.borderedProminent)
            Divider()
        }
        Text("Connect to a relay").font(.headline)
        SecureField("Pairing code", text: $invitation).textFieldStyle(.roundedBorder)
        HStack {
            Button("Import Invitation…") { importing = true }
            Spacer()
            Button("Connect") { connect(invitation) }.disabled(invitation.isEmpty)
        }
    }

    private func connect(_ code: String) {
        guard let pair = try? Pairing(code) else {
            error = "Check the pairing code and try again."
            return
        }
        if let current = editor.pairing, pair.room != current.room {
            invitation = code
            confirmReplacement = true
        } else {
            verify(code)
        }
    }

    private func verify(_ code: String, replacingLibrary: Bool = false) {
        error = nil
        checking = Task {
            defer { checking = nil }
            do {
                try await editor.connectRelay(code, replacingLibrary: replacingLibrary)
                dismiss()
            } catch SyncError.historyMismatch {
                self.error = "The relay history differs from this device. Check the backup before reconnecting."
            } catch is CancellationError {
                return
            } catch {
                self.error = "Couldn’t verify or save this connection. Check the address, invitation and relay version."
            }
        }
    }
}
