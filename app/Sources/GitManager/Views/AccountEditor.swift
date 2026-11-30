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
    @State private var githubEmails: [String] = []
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

    var body: some View {
        VStack(spacing: 0) {
            if let pending = pendingKey {
                AddKeyToGitHub(pending: pending) { dismiss() }
            } else {
                form
            }
        }
        .frame(width: 520)
        .onAppear(perform: load)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isEdit ? "Edit \(original?.label ?? "account")" : "Add a GitHub account")
                .font(.system(size: 18, weight: .bold))
            Text(isEdit ? "Changes are applied to this account's folders right away."
                        : "Sign in, choose how your commits are signed, and Git Manager sets up the SSH key.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .padding(.top, 4)

            Form {
                if !isEdit {
                    Section("GitHub") {
                        SignInPanel(username: $username, token: $token) { user, emails, newToken in
                            token = newToken
                            username = user.login
                            if name.isEmpty || name == store.globalName { name = user.name ?? name }
                            githubEmails = emails
                            if email.isEmpty { email = emails.first ?? user.noreplyEmail }
                            if label.isEmpty { label = store.accounts.isEmpty ? "Personal" : user.login }
                        }
                    }
                }
                Section("Details") {
                    TextField("Name in the app", text: $label, prompt: Text("Personal, Work…"))
                    TextField("Your name on commits", text: $name, prompt: Text("Jane Appleseed"))
                    HStack {
                        TextField("Email on commits", text: $email, prompt: Text("you@example.com"))
                        if !githubEmails.isEmpty {
                            Menu {
                                ForEach(githubEmails, id: \.self) { e in Button(e) { email = e } }
                            } label: { Image(systemName: "chevron.down.circle") }
                            .menuStyle(.borderlessButton).fixedSize()
                        }
                    }
                    if isEdit || token == nil {
                        TextField("GitHub username", text: $username, prompt: Text("octocat"))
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
            .padding(.horizontal, -20)
            .frame(minHeight: isEdit ? 300 : 440)

            ErrorText(message: error)
            HStack {
                if let progress {
                    ProgressView().controlSize(.small)
                    Text(progress).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isEdit ? "Save" : "Add account") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave || working)
            }
            .padding(.top, 10)
        }
        .padding(24)
    }

    private var availableKeys: [SSHKey] {
        let used = Set(store.accounts.filter { $0.id != original?.id }.compactMap(\.keyPath))
        return keys.filter { !used.contains($0.path) }
    }

    private var keyHelp: String {
        switch keyChoice {
        case .new: return token != nil
            ? "A new ed25519 key is created in ~/.ssh and added to your GitHub account automatically."
            : "A new ed25519 key is created in ~/.ssh. You'll paste it into GitHub in the next step."
        case .existing: return "Git Manager checks with GitHub that this key belongs to the account."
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

        var account = original ?? Account(label: "", username: "", name: "", email: "")
        account.label = label.trimmingCharacters(in: .whitespaces)
        account.username = username.trimmingCharacters(in: .whitespaces)
        account.name = name.trimmingCharacters(in: .whitespaces)
        account.email = email.trimmingCharacters(in: .whitespaces)

        if !isEdit, store.accounts.contains(where: { $0.username.lowercased() == account.username.lowercased() }) {
            error = "\(account.username) is already in Git Manager."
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

            if let token { Keychain.setToken(token, for: account.username) }

            var needsManualUpload = false
            if let key = account.keyPath, let publicKey = SSH.publicKey(for: key) {
                progress = "Checking the key with GitHub…"
                var result = await Task.detached { SSH.test(key: key) }.value
                if case .denied = result, let token = token ?? account.token {
                    progress = "Adding the key to GitHub…"
                    let title = "Git Manager · \(Host.current().localizedName ?? "Mac")"
                    try await GitHubAPI.uploadKey(token: token, title: title, publicKey: publicKey)
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    result = await Task.detached { SSH.test(key: key) }.value
                }
                switch result {
                case .authenticated(let user) where user.lowercased() != account.username.lowercased():
                    if !createdKey {
                        error = "That key signs in to GitHub as \(user), not \(account.username). Pick another key."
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

/// When the key couldn't be uploaded automatically: copy it and paste it on GitHub.
private struct AddKeyToGitHub: View {
    let pending: AccountEditor.PendingKey
    var onDone: () -> Void
    @State private var status: String?
    @State private var checking = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One last step: add the key to GitHub").font(.system(size: 18, weight: .bold))
            Text("Copy this key, then paste it on GitHub (signed in as **\(pending.account.username)**) under SSH keys → New SSH key.")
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
                Button("Open GitHub SSH settings") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/settings/ssh/new")!)
                }
            }
            if let status { Text(status).font(.system(size: 12.5)).foregroundStyle(.secondary) }
            HStack {
                Button("Do it later") { onDone() }
                Spacer()
                Button(checking ? "Checking…" : "I've added it — check") { Task { await check() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(checking)
            }
            .padding(.top, 6)
        }
        .padding(24)
    }

    private func check() async {
        guard let key = pending.account.keyPath else { return }
        checking = true
        let result = await Task.detached { SSH.test(key: key) }.value
        checking = false
        switch result {
        case .authenticated(let user) where user.lowercased() == pending.account.username.lowercased():
            onDone()
        case .authenticated(let user):
            status = "GitHub says this key belongs to \(user). Add it to \(pending.account.username) instead."
        case .denied:
            status = "GitHub doesn't know this key yet. It can take a few seconds after saving."
        case .failed(let message):
            status = "Couldn't reach GitHub: \(message)"
        }
    }
}
