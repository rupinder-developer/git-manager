import SwiftUI

/// Add a new account or edit an existing one.
struct AccountEditor: View {
    enum Mode { case add, edit(Account) }

    @Environment(AccountStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let mode: Mode

    @State private var label = ""
    @State private var username = ""
    @State private var name = ""
    @State private var email = ""
    @State private var serviceEmails: [String] = []
    @State private var avatar: String?
    @State private var kind = ProviderKind.github
    @State private var server = ""
    @State private var token: String?
    @State private var keyChoice = KeyChoice.new
    @State private var keys: [SSHKey] = []

    @State private var working = false
    @State private var progress: String?
    @State private var error: String?
    @State private var pendingKey: PendingKey?

    enum KeyChoice: Hashable { case new, existing(String), none }

    struct PendingKey: Identifiable {
        let account: Account
        let publicKey: String
        var id: UUID { account.id }
    }

    private var isEdit: Bool { if case .edit = mode { return true } else { return false } }
    private var original: Account? { if case .edit(let a) = mode { return a } else { return nil } }
    private var provider: Provider { original?.provider ?? Provider(kind, host: server) }

    var body: some View {
        VStack(spacing: 0) {
            if let pending = pendingKey {
                AddKeyToService(pending: pending) { dismiss() }
            } else {
                form
            }
        }
        .frame(width: 560)
        .background(Theme.bg)
        .onAppear(perform: load)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isEdit ? "Edit \(original?.label ?? "account")" : "Add an account")
                .font(.system(size: 18, weight: .bold))
            Text(isEdit ? "Changes are applied to this account's folders right away."
                        : "Pick the service, sign in, and Git Manager sets up the SSH key and commit email.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .padding(.top, 4)

            Form {
                if !isEdit {
                    Section("Service") {
                        Picker("Service", selection: $kind) {
                            ForEach(ProviderKind.allCases) { Text($0.pickerName).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        if kind.allowsCustomHost {
                            TextField("Server", text: $server, prompt: Text(kind.defaultHost))
                            Text("Leave empty for \(kind.defaultHost). For a self-hosted server, type its address.")
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                    }
                    Section("Sign in") {
                        SignInPanel(provider: provider, onSignedIn: { user, newToken in
                            token = newToken
                            username = user.login
                            avatar = user.avatarURL
                            if name.isEmpty || name == store.globalName { name = user.name ?? name }
                            serviceEmails = user.emails
                            if email.isEmpty, let first = user.emails.first { email = first }
                            if label.isEmpty {
                                label = store.accounts.isEmpty ? "Personal"
                                    : store.accounts.contains(where: { $0.host == provider.host }) ? user.login : provider.name
                            }
                        }, onSignedOut: { token = nil })
                        .id(provider)
                    }
                }
                Section("Details") {
                    TextField("Name in the app", text: $label, prompt: Text("Personal, Work…"))
                    TextField("Your name on commits", text: $name, prompt: Text("Jane Appleseed"))
                    HStack {
                        TextField("Email on commits", text: $email, prompt: Text("you@example.com"))
                        if !serviceEmails.isEmpty {
                            Menu {
                                ForEach(serviceEmails, id: \.self) { e in Button(e) { email = e } }
                            } label: { Image(systemName: "chevron.down.circle") }
                            .menuStyle(.borderlessButton).fixedSize()
                        }
                    }
                    if isEdit || token == nil {
                        TextField("\(provider.name) username", text: $username, prompt: Text("octocat"))
                            .disabled(isEdit)
                    }
                }
                Section("SSH key") {
                    Picker("Key", selection: $keyChoice) {
                        if !isEdit || original?.keyPath == nil { Text("Create a new key for me").tag(KeyChoice.new) }
                        ForEach(availableKeys) { key in
                            Text(key.name + (key.comment.isEmpty ? "" : "  ·  \(key.comment)")).tag(KeyChoice.existing(key.path))
                        }
                        if isEdit && original?.keyPath != nil { Text("Create a new key for me").tag(KeyChoice.new) }
                    }
                    Text(keyHelp).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .onChange(of: provider) { _, _ in
                // A sign-in belongs to one server: start over when the service or server changes.
                guard !isEdit else { return }
                token = nil; username = ""; serviceEmails = []; avatar = nil
            }
            .padding(.horizontal, -20)
            .frame(height: isEdit ? 330 : 420)

            ErrorText(message: error)
            HStack {
                if let progress {
                    ProgressView().controlSize(.small)
                    Text(progress).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.pill)
                Button(isEdit ? "Save" : "Add account") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.pillPrimary)
                    .disabled(!canSave || working)
            }
            .padding(.top, 10)
        }
        .padding(24)
    }

    private var availableKeys: [SSHKey] {
        // One key can be on several services, but only on one account per server.
        let used = Set(store.accounts.filter { $0.id != original?.id && $0.host == provider.host }.compactMap(\.keyPath))
        return keys.filter { !used.contains($0.path) }
    }

    private var keyHelp: String {
        switch keyChoice {
        case .new: return token != nil
            ? "A new ed25519 key is created in ~/.ssh and added to your \(provider.name) account automatically."
            : "A new ed25519 key is created in ~/.ssh. You'll paste it into \(provider.name) in the next step."
        case .existing: return "Git Manager checks with \(provider.name) that this key belongs to the account."
        case .none: return ""
        }
    }

    private var canSave: Bool {
        !label.trimmingCharacters(in: .whitespaces).isEmpty
            && email.contains("@")
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func load() {
        keys = SSH.keys()
        if let a = original {
            label = a.label; username = a.username; name = a.name; email = a.email
            keyChoice = a.keyPath.map { .existing($0) } ?? .new
        } else {
            name = store.globalName ?? ""
        }
    }

    private func save() async {
        working = true
        error = nil
        defer { working = false; progress = nil }

        var account = original ?? Account(label: "", username: "", name: "", email: "", provider: provider)
        if !isEdit { account.avatar = kind == .github ? nil : avatar }
        account.label = label.trimmingCharacters(in: .whitespaces)
        account.username = username.trimmingCharacters(in: .whitespaces)
        account.name = name.trimmingCharacters(in: .whitespaces)
        account.email = email.trimmingCharacters(in: .whitespaces)

        if !isEdit, store.accounts.contains(where: { $0.isSame(as: account) }) {
            error = "\(account.username) on \(account.service) is already in Git Manager."
            return
        }

        do {
            var createdKey = false
            switch keyChoice {
            case .new:
                progress = "Creating SSH key…"
                let slug = account.slug, mail = account.email
                account.keyPath = try await Task.detached { try SSH.generateKey(slug: slug, email: mail) }.value
                createdKey = true
            case .existing(let path):
                account.keyPath = path
            case .none:
                account.keyPath = nil
            }

            if let token {
                Keychain.setToken(token, for: account.keychainKey, label: "Git Manager – \(account.service) (\(account.username))")
            }

            var needsManualUpload = false
            if let key = account.keyPath, let publicKey = SSH.publicKey(for: key) {
                let host = account.host, service = account.service
                progress = "Checking the key with \(service)…"
                var result = await Task.detached { SSH.test(key: key, host: host) }.value
                if case .denied = result, let token = token ?? account.token {
                    progress = "Adding the key to \(service)…"
                    let title = "Git Manager · \(Host.current().localizedName ?? "Mac")"
                    try await ProviderAPI.uploadKey(account.provider, token: token, title: title, publicKey: publicKey)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    result = await Task.detached { SSH.test(key: key, host: host) }.value
                }
                switch result {
                case .authenticated(let user?) where user.lowercased() != account.username.lowercased():
                    if !createdKey {
                        error = "That key signs in to \(service) as \(user), not \(account.username). Pick another key."
                        return
                    }
                case .denied:
                    needsManualUpload = true
                default:
                    break
                }
                if needsManualUpload {
                    if isEdit { try store.update(account) } else { try store.add(account) }
                    pendingKey = PendingKey(account: account, publicKey: publicKey)
                    return
                }
            }

            if isEdit { try store.update(account) } else { try store.add(account) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// When the key couldn't be uploaded automatically: copy it and paste it on the service's website.
private struct AddKeyToService: View {
    let pending: AccountEditor.PendingKey
    var onDone: () -> Void
    @State private var status: String?
    @State private var checking = false
    @State private var copied = false

    private var account: Account { pending.account }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One last step: add the key to \(account.service)").font(.system(size: 18, weight: .bold))
            Text("Copy this key, then paste it on \(account.service) (signed in as **\(account.username)**) under SSH keys.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            Text(pending.publicKey)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(3)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.05)))
            HStack {
                Button(copied ? "Copied ✓" : "Copy key") { Finder.copy(pending.publicKey); copied = true }
                Button("Open \(account.service) SSH settings") { NSWorkspace.shared.open(account.provider.sshKeySettingsURL) }
            }
            if let status { Text(status).font(.system(size: 12.5)).foregroundStyle(.secondary) }
            HStack {
                Button("Do it later") { onDone() }.buttonStyle(.pill)
                Spacer()
                Button(checking ? "Checking…" : "I've added it — check") { Task { await check() } }
                    .buttonStyle(.pillPrimary)
                    .disabled(checking)
            }
            .padding(.top, 6)
        }
        .padding(24)
    }

    private func check() async {
        guard let key = account.keyPath else { return }
        checking = true
        let host = account.host
        let result = await Task.detached { SSH.test(key: key, host: host) }.value
        checking = false
        switch result {
        case .authenticated where account.keyMatches(result):
            onDone()
        case .authenticated(let user):
            status = "\(account.service) says this key belongs to \(user ?? "another account"). Add it to \(account.username) instead."
        case .denied:
            status = "\(account.service) doesn't know this key yet. It can take a few seconds after saving."
        case .failed(let message):
            status = "Couldn't reach \(account.service): \(message)"
        }
    }
}
