import SwiftUI

struct CloneView: View {
    @Environment(AccountStore.self) private var store
    @Environment(\.dismissWindow) private var dismissWindow

    @State private var accountID: UUID?
    @State private var repos: [GitHubRepo] = []
    @State private var loading = false
    @State private var search = ""
    @State private var selected: GitHubRepo?
    @State private var manual = ""
    @State private var parent = ""
    @State private var cloning = false
    @State private var error: String?
    @State private var cloned: String?

    private var account: Account? { store.account(accountID) }

    private var filtered: [GitHubRepo] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? repos : repos.filter { $0.fullName.lowercased().contains(q) }
    }

    /// The SSH URL to clone: a picked repo, or "owner/repo" / any GitHub URL typed by hand.
    private var cloneURL: String? {
        if let selected { return selected.sshUrl }
        var text = manual.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("git@") { return text }
        for prefix in ["https://github.com/", "http://github.com/", "github.com/"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if text.hasSuffix(".git") { text = String(text.dropLast(4)) }
        let parts = text.split(separator: "/")
        guard parts.count >= 2 else { return nil }
        return "git@github.com:\(parts[0])/\(parts[1]).git"
    }

    private var repoName: String? {
        cloneURL.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let cloned {
                done(cloned)
            } else {
                form
            }
        }
        .padding(24)
        .frame(width: 560)
        .activatesApp()
        .onChange(of: store.cloneAccountID, initial: true) { _, id in
            if let id { accountID = id }
            if accountID == nil { accountID = store.defaultAccount?.id ?? store.accounts.first?.id }
            cloned = nil
        }
        .task(id: accountID) { await loadRepos() }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel("Clone as").padding(.bottom, 8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.accounts) { a in chip(a) }
                }
            }

            if account?.token != nil {
                TextField("Search your repos", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .padding(.top, 18)
                List(selection: $selected) {
                    if loading { HStack { ProgressView().controlSize(.small); Text("Loading repos…").foregroundStyle(.secondary) } }
                    ForEach(filtered.prefix(200)) { repo in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.07)).frame(width: 30, height: 30)
                                .overlay(Image(systemName: repo.isPrivate ? "lock.fill" : "book.closed.fill").font(.system(size: 12)).foregroundStyle(.secondary))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(repo.name).font(.system(size: 13, weight: .semibold))
                                Text([repo.owner.login, repo.isPrivate ? "Private" : "Public", repo.language].compactMap { $0 }.joined(separator: " · "))
                                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(repo)
                    }
                }
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.top, 10)
                .onChange(of: selected) { _, new in if new != nil { manual = "" } }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("owner/repo or a GitHub link", text: $manual)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                    Text("Sign in to GitHub on the account's page to pick from a list instead.")
                        .font(.system(size: 11.5)).foregroundStyle(.tertiary)
                }
                .padding(.top, 18)
            }

            if let account, let name = repoName {
                summary(account, name: name).padding(.top, 16)
            }

            ErrorText(message: error).padding(.top, 10)

            HStack {
                if cloning { ProgressView().controlSize(.small); Text("Cloning…").foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Clone") { Task { await clone() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(cloneURL == nil || account == nil || cloning)
            }
            .controlSize(.large)
            .padding(.top, 18)
        }
    }

    private func chip(_ a: Account) -> some View {
        let on = a.id == accountID
        return Button {
            accountID = a.id
            selected = nil
        } label: {
            HStack(spacing: 7) {
                Avatar(account: a, size: 22)
                Text(a.label).font(.system(size: 12.5, weight: on ? .semibold : .regular))
            }
            .padding(.leading, 4).padding(.trailing, 12).padding(.vertical, 4)
            .background(Capsule().fill(on ? Color.accentColor.opacity(0.1) : .clear))
            .overlay(Capsule().strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: on ? 1.5 : 1))
        }
        .buttonStyle(.plain)
    }

    private func summary(_ account: Account, name: String) -> some View {
        let destination = (Shell.expand(parentFolder(for: account)) as NSString).appendingPathComponent(name)
        return HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Will be saved to")
                Text(Shell.abbreviate(destination)).font(.system(size: 12.5, design: .monospaced)).lineLimit(1).truncationMode(.head)
                Button("Change…") {
                    if let p = Finder.chooseFolder(prompt: "Clone here", startingAt: parentFolder(for: account)) { parent = p }
                }
                .buttonStyle(.link).font(.system(size: 12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Commits will use")
                Text(account.email).font(.system(size: 12.5)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(0.04)))
    }

    private func done(_ path: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 46)).foregroundStyle(.green)
            Text("Cloned \((path as NSString).lastPathComponent)").font(.system(size: 18, weight: .bold))
            Text(Shell.abbreviate(path)).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(.secondary)
            HStack {
                Button("Show in Finder") { Finder.reveal(path) }
                Button("Open in Terminal") { Finder.openInTerminal(path) }
                Button("Done") { close() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private func parentFolder(for account: Account) -> String {
        if !parent.isEmpty { return parent }
        if let folder = store.folders(for: account).first { return folder }
        return "~/Developer"
    }

    private func loadRepos() async {
        repos = []; selected = nil; error = nil; parent = ""
        if Demo.isOn { repos = Demo.repos; selected = repos.first; return }
        guard let token = account?.token else { return }
        loading = true
        defer { loading = false }
        do { repos = try await GitHubAPI.repos(token: token) } catch { self.error = error.localizedDescription }
    }

    private func clone() async {
        guard let account, let url = cloneURL else { return }
        cloning = true; error = nil
        defer { cloning = false }
        do {
            cloned = try await store.clone(url, as: account, into: parentFolder(for: account))
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func close() {
        cloned = nil; manual = ""; selected = nil; search = ""; error = nil
        dismissWindow(id: WindowID.clone)
    }
}
