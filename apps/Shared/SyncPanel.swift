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

    static func save(_ text: String) throws -> Pairing {
        let pairing = try Pairing(text)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = file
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

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Page Sync").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }
            }
            if let pairing = editor.pairing {
                Label(pairing.host, systemImage: "desktopcomputer")
                if editor.shared {
                    Text(editor.syncStatus).foregroundStyle(.secondary)
                    Button(editor.paused ? "Resume Sync" : "Work Offline") { editor.togglePause() }
                }
                Button(editor.shared ? "Open Local Page" : "Open Shared Page") {
                    Task {
                        await editor.switchPage(to: editor.shared ? nil : pairing)
                        dismiss()
                    }
                }.buttonStyle(.borderedProminent).disabled(editor.saving || editor.failure != nil)
                Divider()
            }
            Text("Connect to a Mac").font(.headline)
            Text("Use the same private invitation on both devices. Only the shared page syncs. Your local page stays on this device.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Pairing code", text: $invitation).textFieldStyle(.roundedBorder)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Import Invitation…") { importing = true }
                Spacer()
                Button("Connect") { connect(invitation) }
                    .disabled(invitation.isEmpty)
            }.disabled(editor.saving || editor.failure != nil)
        }
        .padding(24)
        .frame(idealWidth: 420, maxWidth: 480)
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

    private func connect(_ code: String) {
        do {
            let pair = try Invitation.save(code)
            Task {
                await editor.switchPage(to: pair)
                dismiss()
            }
        } catch { self.error = "Couldn’t save this invitation. Check the pairing code and try again." }
    }
}
