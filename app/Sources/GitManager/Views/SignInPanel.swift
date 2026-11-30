import SwiftUI

/// GitHub sign-in: browser code (when an OAuth App is configured), the GitHub CLI's login, or a token.
struct SignInPanel: View {
    @Binding var username: String
    @Binding var token: String?
    var onSignedIn: (GitHubUser, [String], String) -> Void

    @Environment(AccountStore.self) private var store
    @State private var signedInUser: GitHubUser?
    @State private var pasted = ""
    @State private var showTokenField = false
    @State private var ghLogins: [String] = []
    @State private var device: DeviceCode?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let user = signedInUser {
                HStack(spacing: 10) {
                    AsyncImage(url: URL(string: "https://github.com/\(user.login).png?size=64")) { $0.resizable() } placeholder: { Color.secondary.opacity(0.2) }
                        .frame(width: 26, height: 26).clipShape(Circle())
                    Text("Signed in as **\(user.login)**")
                    Spacer()
                    Button("Change") { signedInUser = nil; token = nil }.buttonStyle(.link)
                }
            } else if let device {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Enter this code on GitHub:").foregroundStyle(.secondary)
                    Text(device.userCode).font(.system(size: 24, weight: .bold, design: .monospaced)).textSelection(.enabled)
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Waiting for you to approve…").font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { self.device = nil }
                    }
                }
            } else {
                options
            }
            ErrorText(message: error)
        }
        .onAppear {
            Task.detached {
                let logins = GitHubAPI.ghAccounts()
                await MainActor.run { ghLogins = logins }
            }
        }
    }

    @ViewBuilder
    private var options: some View {
        let unusedGh = ghLogins.filter { login in !store.accounts.contains { $0.username.lowercased() == login.lowercased() } }
        HStack(spacing: 8) {
            if let clientID = GitHubAPI.clientID {
                Button("Sign in with browser") { Task { await browserSignIn(clientID) } }
                    .buttonStyle(.borderedProminent)
            }
            if !unusedGh.isEmpty {
                Menu("Import from GitHub CLI") {
                    ForEach(unusedGh, id: \.self) { login in
                        Button(login) { Task { await importFromGh(login) } }
                    }
                }
                .fixedSize()
            }
            Button(showTokenField ? "Hide token" : "Use a token") { showTokenField.toggle() }
            if busy { ProgressView().controlSize(.small) }
        }
        if showTokenField || (GitHubAPI.clientID == nil && unusedGh.isEmpty) {
            HStack {
                SecureField("Paste a GitHub token", text: $pasted)
                    .onSubmit { Task { await useToken(pasted) } }
                Button("Sign in") { Task { await useToken(pasted) } }.disabled(pasted.isEmpty || busy)
            }
            HStack(spacing: 4) {
                Text("No token yet?").foregroundStyle(.secondary)
                Link("Create one on GitHub", destination: GitHubAPI.newTokenURL)
                Text("(the right permissions are pre-selected)").foregroundStyle(.tertiary)
            }
            .font(.system(size: 11.5))
        }
        Text("Optional: signing in lets Git Manager list your repos and upload SSH keys for you.")
            .font(.system(size: 11.5)).foregroundStyle(.tertiary)
    }

    private func useToken(_ value: String) async {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            let user = try await GitHubAPI.user(token: value)
            let emails = await GitHubAPI.emails(token: value)
                .filter(\.verified)
                .sorted { $0.primary && !$1.primary }
                .map(\.email)
            token = value
            signedInUser = user
            pasted = ""
            onSignedIn(user, emails.isEmpty ? [user.noreplyEmail] : emails + [user.noreplyEmail], value)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func importFromGh(_ login: String) async {
        busy = true
        let value = await Task.detached { GitHubAPI.ghToken(for: login) }.value
        busy = false
        guard let value else { error = "The GitHub CLI didn't return a token for \(login)."; return }
        await useToken(value)
    }

    private func browserSignIn(_ clientID: String) async {
        error = nil
        do {
            let code = try await GitHubAPI.startDeviceFlow(clientID: clientID)
            device = code
            Finder.copy(code.userCode)
            NSWorkspace.shared.open(URL(string: code.verificationUri)!)
            let value = try await GitHubAPI.pollDeviceFlow(clientID: clientID, code: code)
            device = nil
            await useToken(value)
        } catch {
            device = nil
            self.error = error.localizedDescription
        }
    }
}

/// Sign in for an account that already exists.
struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    let account: Account
    @State private var username = ""
    @State private var token: String?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sign in to GitHub as \(account.username)").font(.system(size: 18, weight: .bold))
            SignInPanel(username: $username, token: $token) { user, _, token in
                if user.login.lowercased() == account.username.lowercased() {
                    Keychain.setToken(token, for: account.username)
                    dismiss()
                } else {
                    error = "That token belongs to \(user.login), not \(account.username)."
                    self.token = nil
                }
            }
            ErrorText(message: error)
            HStack { Spacer(); Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(24)
        .frame(width: 480)
    }
}
