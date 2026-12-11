import SwiftUI
import LocalAuthentication

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// A screen that asks for a PIN. `action` receives the PIN and calls `done(nil)` on success
/// (the screen closes) or `done("message")` to show an error and stay open.
struct PinPromptView: View {
    let title: String
    let message: String
    var confirmNew = false
    let action: (String, @escaping (String?) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NavigationView {
            Form {
                Section(footer: Text(message)) {
                    SecureField("PIN", text: $pin).keyboardType(.numberPad)
                    if confirmNew {
                        SecureField("Repeat PIN", text: $confirm).keyboardType(.numberPad)
                    }
                }
                if let e = error {
                    Section { Text(e).foregroundColor(.red) }
                }
                Section {
                    Button(working ? "Working..." : "Confirm") { submit() }
                        .disabled(working || pin.isEmpty)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .themed()
    }

    private func submit() {
        error = nil
        if confirmNew {
            let digits = pin.allSatisfy { "0123456789".contains($0) }
            guard digits, pin.count >= 6, pin.count <= 12 else {
                error = "Use 6 to 12 digits (numbers only)."
                return
            }
            guard pin == confirm else {
                error = "The two PINs do not match."
                return
            }
        }
        working = true
        action(pin) { err in
            working = false
            if let err = err { error = err } else { dismiss() }
        }
    }
}

/// Shown before the private gallery opens when a PIN is set.
struct LockView: View {
    let onUnlock: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(Key.useTouchID) private var useTouchID = true
    @State private var pin = ""
    @State private var error: String?
    @State private var checking = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "lock.fill").font(.system(size: 48))
            Text("Private Gallery").font(.title2.bold())
            SecureField("PIN", text: $pin)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
            if let e = error { Text(e).foregroundColor(.red).font(.footnote) }
            Button(checking ? "Checking..." : "Unlock") { checkPIN() }
                .buttonStyle(.borderedProminent)
                .disabled(pin.isEmpty || checking)
            if useTouchID {
                Button("Use Touch ID") { tryBiometric() }
            }
            Spacer()
            Button("Close") { dismiss() }.padding(.bottom, 20)
        }
        .padding()
        .onAppear { if useTouchID { tryBiometric() } }
    }

    private func checkPIN() {
        checking = true
        error = nil
        VaultManager.shared.verifyPIN(pin) { ok in
            checking = false
            if ok { onUnlock() } else { error = "Wrong PIN"; pin = "" }
        }
    }

    private func tryBiometric() {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else { return }
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                           localizedReason: "Unlock your private gallery") { ok, _ in
            DispatchQueue.main.async { if ok { onUnlock() } }
        }
    }
}

/// Backup, restore, export and delete of the encrypted file.
struct BackupView: View {
    @ObservedObject private var vault = VaultManager.shared
    @ObservedObject private var store = GalleryStore.shared
    @Environment(\.dismiss) private var dismiss

    enum BackupSheet: String, Identifiable {
        case restore, delete, share
        var id: String { rawValue }
    }

    @State private var sheet: BackupSheet?
    @State private var message: String?

    private var pending: Int {
        store.items.filter { !vault.backedUp.contains($0.id) }.count
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Encrypted backup"),
                        footer: Text("The backup is one encrypted file stored inside the private gallery. It can only be opened or deleted with your PIN. Your normal gallery photos stay where they are.")) {
                    if !vault.hasPIN {
                        Text("Set a PIN in Settings > Security & backup first.")
                    } else if vault.hasVault {
                        Text("\(vault.backedUp.count) files, "
                             + ByteCountFormatter.string(fromByteCount: vault.backupBytes, countStyle: .file))
                    } else {
                        Text("No backup yet.")
                    }
                }

                if vault.hasPIN {
                    Section {
                        Button(vault.busy ? "Working..." : "Back up now (\(pending) new)") { backupNow() }
                            .disabled(vault.busy || pending == 0)
                        if vault.hasVault {
                            Button("Restore all files (needs PIN)") { sheet = .restore }
                                .disabled(vault.busy)
                            NavigationLink("Restore one file (needs PIN)") { RestoreOneView() }
                            Button("Export backup file") { sheet = .share }
                            Button("Delete backup (needs PIN)", role: .destructive) { sheet = .delete }
                                .disabled(vault.busy)
                        }
                    }
                }

                if let m = message {
                    Section { Text(m) }
                }
            }
            .navigationTitle("Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .restore:
                    PinPromptView(title: "Restore backup",
                                  message: "Enter your PIN to decrypt the backup and put all its files back in the gallery. Files already in the gallery are skipped.") { pin, done in
                        vault.restore(pin: pin) { count, err in
                            if let err = err {
                                done(err)
                            } else {
                                message = "Restored \(count) file(s)."
                                done(nil)
                            }
                        }
                    }
                case .delete:
                    PinPromptView(title: "Delete backup",
                                  message: "Enter your PIN to permanently delete the encrypted backup file.") { pin, done in
                        vault.deleteBackup(pin: pin) { err in
                            if err == nil { message = "Backup deleted." }
                            done(err)
                        }
                    }
                case .share:
                    ShareSheet(items: [vault.vaultURL])
                }
            }
        }
        .themed()
    }

    private func backupNow() {
        message = nil
        vault.backupAll { count, err in
            let checked = UserDefaults.standard.bool(forKey: Key.verifyBackup)
            let ok = "Backed up \(count) new file(s)" + (checked ? " and checked each one ✓" : ".")
            message = err ?? ok
        }
    }
}

/// Pick a single file out of the encrypted backup. The PIN is only kept while this screen is open.
struct RestoreOneView: View {
    @State private var pin = ""
    @State private var entries: [VaultEntry]?
    @State private var error: String?
    @State private var message: String?
    @State private var working = false

    var body: some View {
        Form {
            if let list = entries {
                Section(header: Text("Tap a file to restore it")) {
                    if list.isEmpty {
                        Text("The backup is empty.")
                    }
                    ForEach(list) { entry in
                        Button {
                            restore(entry)
                        } label: {
                            HStack {
                                Text(entry.name).lineLimit(1)
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                if let m = message {
                    Section { Text(m) }
                }
            } else {
                Section(footer: Text("Enter your PIN to see what is inside the backup.")) {
                    SecureField("PIN", text: $pin).keyboardType(.numberPad)
                    Button(working ? "Opening..." : "Open backup") { unlock() }
                        .disabled(pin.isEmpty || working)
                }
                if let e = error {
                    Section { Text(e).foregroundColor(.red) }
                }
            }
        }
        .navigationTitle("Restore one file")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            pin = ""
            entries = nil
        }
    }

    private func unlock() {
        working = true
        error = nil
        VaultManager.shared.listEntries(pin: pin) { list, err in
            working = false
            if let err = err { error = err } else { entries = list }
        }
    }

    private func restore(_ entry: VaultEntry) {
        message = nil
        VaultManager.shared.restoreOne(pin: pin, name: entry.name) { text in
            message = text
        }
    }
}
