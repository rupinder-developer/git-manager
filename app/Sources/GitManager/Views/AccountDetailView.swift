import SwiftUI

struct AccountDetailView: View {
    @Environment(AccountStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    let account: Account

    @State private var keyStatus: SSHTestResult?
    @State private var checkingKey = false
    @State private var showEdit = false
    @State private var showSignIn = false
    @State private var fixing: EmailIssue?
    @State private var folderToRemove: String?
    @State private var confirmRemove = false
    @State private var error: String?
    @State private var signedIn = false

    var body: some View {
        let folders = store.folders(for: account)
        let issues = store.issues(for: account)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                actions.padding(.top, 20)

                if !issues.isEmpty { notice(issues).padding(.top, 22) }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    commitsAs
                    foldersCard(folders)
                    githubCard
                    keyCard
                }
                .padding(.top, 16)

                ErrorText(message: error).padding(.top, 12)
            }
            .padding(.horizontal, 28).padding(.vertical, 24)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .navigationTitle(account.label)
        .task(id: account.keyPath) { await testKey() }
        .onAppear { signedIn = account.hasToken }
        .sheet(isPresented: $showEdit) { AccountEditor(mode: .edit(account)).environment(store) }
        .sheet(isPresented: $showSignIn, onDismiss: { signedIn = account.hasToken }) {
            SignInSheet(account: account).environment(store)
        }
        .sheet(item: $fixing) { issue in FixEmailView(issue: issue).environment(store) }
        .confirmationDialog("Stop using \(folderToRemove ?? "") for \(account.label)?",
                            isPresented: Binding(get: { folderToRemove != nil }, set: { if !$0 { folderToRemove = nil } })) {
            Button("Remove folder", role: .destructive) {
                if let folder = folderToRemove { run { try store.removeFolder(folder, from: account) } }
            }
        } message: {
            Text("Repos in this folder will go back to using your default account.")
        }
        .confirmationDialog("Remove \(account.label) from Git Manager?", isPresented: $confirmRemove) {
            Button("Remove account", role: .destructive) {
                run { try store.remove(account, removeFolderRules: true) }
            }
        } message: {
            Text("Its folder rules are removed from your Git settings. Your SSH key and repos stay on this Mac.")
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 16) {
            Avatar(account: account, size: 60)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(account.label).font(.system(size: 22, weight: .bold))
                    if store.isDefault(account) { Tag(text: "★ Default", style: .accent) }
                }
                Text("\(account.username) on GitHub").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer()
            statusTag
        }
    }

    @ViewBuilder
    private var statusTag: some View {
        switch keyStatus {
        case .authenticated(let user)? where user.lowercased() == account.username.lowercased():
            Tag(text: "Connected", style: .good, dot: true)
        case .authenticated?:
            Tag(text: "Key belongs to someone else", style: .warning, dot: true)
        case .denied?:
            Tag(text: "Key not on GitHub", style: .warning, dot: true)
        case .failed?:
            Tag(text: "Offline", style: .neutral, dot: true)
        case nil:
            if account.keyPath == nil { Tag(text: "No SSH key", style: .warning, dot: true) }
            else { ProgressView().controlSize(.small) }
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                store.cloneAccountID = account.id
                openWindow(id: WindowID.clone)
            } label: { Label("Clone a repo", systemImage: "arrow.down.circle") }
            .buttonStyle(.borderedProminent)

            if !store.isDefault(account) {
                Button("Make default") {
                    store.confirmDefaultID = account.id
                    openWindow(id: WindowID.confirmDefault)
                }
            }
            Button("Edit") { showEdit = true }
            Menu {
                Button("Remove account…", role: .destructive) { confirmRemove = true }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .controlSize(.large)
    }

    private func notice(_ issues: [EmailIssue]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(issues) { issue in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 8).fill(.orange)
                        .frame(width: 30, height: 30)
                        .overlay(Image(systemName: "exclamationmark").font(.system(size: 14, weight: .heavy)).foregroundStyle(.black))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(issue.name) is using the wrong email").font(.system(size: 13, weight: .semibold))
                        Text(issue.commits.isEmpty
                             ? "New commits would be made with \(issue.effective ?? "no email") instead of \(issue.expected)."
                             : "Recent commits were made with \(issue.wrongEmail).")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Fix…") { fixing = issue }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.3)))
    }

    private var commitsAs: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel("Commits as").padding(.bottom, 6)
                Text(account.name.isEmpty ? account.username : account.name).font(.system(size: 14, weight: .semibold))
                Text(account.email).font(.system(size: 12.5)).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private func foldersCard(_ folders: [String]) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(store.isDefault(account) ? "Used everywhere else, plus" : "Used in these folders")
                if folders.isEmpty {
                    Text(store.isDefault(account) ? "No specific folders" : "No folders yet")
                        .font(.system(size: 12.5)).foregroundStyle(.tertiary)
                }
                ForEach(folders, id: \.self) { folder in
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill").foregroundStyle(.blue.opacity(0.8))
                        Text(folder).font(.system(size: 12.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { folderToRemove = folder } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.tertiary).help("Stop using this folder")
                    }
                }
                Button("+ Add folder") {
                    if let folder = Finder.chooseFolder(prompt: "Use for \(account.label)", startingAt: "~") {
                        run { try store.addFolder(folder, to: account) }
                    }
                }
                .buttonStyle(.plain).foregroundStyle(Color.accentColor).font(.system(size: 12.5, weight: .medium))
            }
        }
    }

    private var githubCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("GitHub sign-in")
                if signedIn {
                    Label("Signed in. Repos can be listed and keys uploaded.", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 12.5)).foregroundStyle(.green)
                    Button("Sign out") {
                        Keychain.deleteToken(for: account.username)
                        signedIn = false
                    }
                    .buttonStyle(.link).font(.system(size: 12))
                } else {
                    Text("Sign in to list your repos when cloning.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    Button("Sign in to GitHub…") { showSignIn = true }
                }
            }
        }
    }

    private var keyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("SSH key")
                if let key = account.keyPath {
                    Text(Shell.abbreviate(key)).font(.system(size: 12.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 10) {
                        switch keyStatus {
                        case .authenticated(let user)? where user.lowercased() == account.username.lowercased():
                            Label("Working", systemImage: "checkmark").foregroundStyle(.green)
                        case .authenticated(let user)?:
                            Label("Signs in as \(user)", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        case .denied?:
                            Label("Not added to GitHub yet", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        case .failed(let msg)?:
                            Label("Couldn't check", systemImage: "wifi.exclamationmark").foregroundStyle(.secondary).help(msg)
                        case nil:
                            Text("Checking…").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Copy public key") { if let pub = SSH.publicKey(for: key) { Finder.copy(pub) } }
                            .buttonStyle(.link)
                    }
                    .font(.system(size: 12))
                } else {
                    Text("No key yet. Use Edit to create one.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Helpers

    private func testKey() async {
        if Demo.isOn {
            keyStatus = .authenticated(username: account.username)
            if Demo.screen == "fix", let issue = store.issues(for: account).first { fixing = issue }
            return
        }
        guard let key = account.keyPath else { keyStatus = nil; return }
        keyStatus = nil
        keyStatus = await Task.detached { SSH.test(key: key) }.value
    }

    private func run(_ action: () throws -> Void) {
        do { try action(); error = nil } catch { self.error = error.localizedDescription }
    }
}
