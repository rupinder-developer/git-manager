import SwiftUI

/// Sign in to a Git service with a personal access token, or (GitHub) the GitHub CLI's existing login.
struct SignInPanel: View {
    let provider: Provider
    var onSignedIn: (RemoteUser, String) -> Void
    var onSignedOut: () -> Void = {}

    @Environment(AccountStore.self) private var store
    @State private var signedInUser: RemoteUser?
    @State private var pasted = ""
    @State private var atlassianEmail = ""
    @State private var ghLogins: [String] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let user = signedInUser {
                HStack(spacing: 10) {
                    AsyncImage(url: user.avatarURL.flatMap(URL.init(string:))) { $0.resizable() } placeholder: {
                        Circle().fill(Color.secondary.opacity(0.2))
                    }
                    .frame(width: 26, height: 26).clipShape(Circle())
                    Text("Signed in to \(provider.name) as **\(user.login)**")
                    Spacer()
                    Button("Change") { signedInUser = nil; onSignedOut() }.buttonStyle(.plain).foregroundStyle(Theme.text2)
                }
            } else {
                options
            }
            ErrorText(message: error)
        }
        .task(id: provider) {
            ghLogins = []
            guard provider.kind == .github, !Demo.isOn else { return }
            let host = provider.host
            ghLogins = await Task.detached { ProviderAPI.ghAccounts(host: host) }.value
        }
    }

    @ViewBuilder
    private var options: some View {
        let unusedGh = ghLogins.filter { login in
            !store.accounts.contains { $0.host == provider.host && $0.username.lowercased() == login.lowercased() }
        }
        if !unusedGh.isEmpty {
            HStack(spacing: 8) {
                Menu("Use my GitHub CLI login") {
                    ForEach(unusedGh, id: \.self) { login in
                        Button(login) { Task { await importFromGh(login) } }
                    }
                }
                .fixedSize()
                Text("or paste a token below").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        if provider.kind == .bitbucket {
            TextField("Atlassian account email", text: $atlassianEmail, prompt: Text("you@example.com"))
        }
        HStack {
            SecureField(provider.kind == .bitbucket ? "API token" : "Access token", text: $pasted,
                        prompt: Text("Paste a \(provider.name) token"))
                .onSubmit { Task { await useToken(combinedToken) } }
            if busy { ProgressView().controlSize(.small) }
            Button("Sign in") { Task { await useToken(combinedToken) } }
                .disabled(pasted.isEmpty || busy || (provider.kind == .bitbucket && !atlassianEmail.contains("@")))
        }
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("No token yet?").foregroundStyle(.secondary)
                Link("Create one on \(provider.name)", destination: provider.newTokenURL)
            }
            Text(provider.kind.tokenHelp(provider)).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5))
    }

    private var combinedToken: String {
        let token = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider.kind == .bitbucket else { return token }
        return atlassianEmail.trimmingCharacters(in: .whitespaces) + ":" + token
    }

    private func useToken(_ value: String) async {
        guard !value.isEmpty else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            let user = try await ProviderAPI.user(provider, token: value)
            signedInUser = user
            pasted = ""
            onSignedIn(user, value)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func importFromGh(_ login: String) async {
        busy = true
        let host = provider.host
        let value = await Task.detached { ProviderAPI.ghToken(host: host, login: login) }.value
        busy = false
        guard let value else { error = "The GitHub CLI didn't return a token for \(login)."; return }
        await useToken(value)
    }
}

extension ProviderKind {
    /// One line under the token link: what to pick and why a token is needed.
    func tokenHelp(_ p: Provider) -> String {
        p.tokenHint + " The token stays in your Keychain and is only used to list repos and add SSH keys."
    }
}

/// Sign in for an account that already exists.
struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountStore.self) private var store
    let account: Account
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in to \(account.service) as \(account.username)").font(.system(size: 18, weight: .bold))
            SignInPanel(provider: account.provider) { user, token in
                if user.login.lowercased() == account.username.lowercased() {
                    Keychain.setToken(token, for: account.keychainKey, label: "Git Manager – \(account.service) (\(account.username))")
                    if let avatar = user.avatarURL, account.kind != .github {
                        var updated = account
                        updated.avatar = avatar
                        store.updateQuietly(updated)
                    }
                    dismiss()
                } else {
                    error = "That token belongs to \(user.login), not \(account.username)."
                }
            }
            ErrorText(message: error)
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.pill) }
        }
        .padding(24)
        .frame(width: 500)
        .background(Theme.bg)
    }
}
