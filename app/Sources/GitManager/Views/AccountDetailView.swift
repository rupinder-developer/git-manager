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
                actions.padding(.top, 26)

                if !issues.isEmpty { notice(issues).padding(.top, 28) }

                VStack(spacing: 0) {
                    commitsRow
                    keyRow
                    usedForRow(folders)
                    signInRow
                }
                .padding(.top, issues.isEmpty ? 30 : 6)

                ErrorText(message: error).padding(.top, 12)
            }
            .padding(.horizontal, 56).padding(.top, 64).padding(.bottom, 32)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .scrollIndicators(.never)
        .background(Theme.bg)
        .scrollContentBackground(.hidden)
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                AccountDot(account: account)
                Text(account.service)
                Text("·")
                statusText
            }
            .font(.system(size: 12.5))
            .foregroundStyle(Theme.text2)

            Text(account.label)
                .font(.system(size: 52, weight: .bold))
                .tracking(-1.8)
                .foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.top, 6)

            HStack(spacing: 6) {
                Text(account.username)
                if !account.provider.isPublicDefault { Text("· \(account.host)").foregroundStyle(Theme.text3) }
                if store.isDefault(account) { Text("· your default").foregroundStyle(Theme.text3) }
            }
            .font(.system(size: 15))
            .foregroundStyle(Theme.text2)
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private var statusText: some View {
        switch keyStatus {
        case .authenticated? where account.keyMatches(keyStatus):
            Text("Connected")
        case .authenticated?:
            Text("Key belongs to someone else").foregroundStyle(Theme.warn)
        case .denied?:
            Text("Key not on \(account.service)").foregroundStyle(Theme.warn)
        case .failed?:
            Text("Offline")
        case nil:
            Text(account.keyPath == nil ? "No SSH key" : "Checking…")
                .foregroundStyle(account.keyPath == nil ? Theme.warn : Theme.text3)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                store.cloneAccountID = account.id
                openWindow(id: WindowID.clone)
            } label: { Text("Clone a repo") }
            .buttonStyle(.pillPrimary)

            if !store.isDefault(account) {
                Button("Make default") {
                    store.confirmDefaultID = account.id
                    openWindow(id: WindowID.confirmDefault)
                }
                .buttonStyle(.pill)
            }
            Button("Edit") { showEdit = true }.buttonStyle(.pill)
            Menu {
                if store.canServeHost(account) {
                    Button("Use for all \(account.host) repos") { run { try store.serveHost(with: account) } }
                    Divider()
                }
                Button("Scan this Mac for accounts…") { NotificationCenter.default.post(name: .rescanSetup, object: nil) }
                Button("Check for wrong emails again") { Task { await store.checkEmails() } }
                Divider()
                Button("Remove account…", role: .destructive) { confirmRemove = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(Theme.line2))
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
        }
    }

    private func notice(_ issues: [EmailIssue]) -> some View {
        VStack(spacing: 0) {
            ForEach(issues) { issue in
                HStack(spacing: 10) {
                    Circle().fill(Theme.warn).frame(width: 7, height: 7)
                    Text(issue.commits.isEmpty
                         ? "\(issue.name) would commit as \(issue.effective ?? "no email")"
                         : "\(issue.name) has \(issue.commits.count) commit\(issue.commits.count == 1 ? "" : "s") with \(issue.wrongEmail)")
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                    Spacer()
                    Button { fixing = issue } label: { Text("Fix →").fontWeight(.semibold) }
                        .buttonStyle(.plain).foregroundStyle(Theme.text)
                }
                .font(.system(size: 13.5))
                .padding(.vertical, 13)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private var commitsRow: some View {
        InfoRow(key: "Commits as") {
            Text("\(account.name.isEmpty ? account.username : account.name) · \(account.email)")
                .foregroundStyle(Theme.text).textSelection(.enabled).lineLimit(1)
        }
    }

    private var keyRow: some View {
        InfoRow(key: "SSH key") {
            if let key = account.keyPath {
                Text((key as NSString).lastPathComponent)
                    .font(.system(size: 13.5, design: .monospaced)).foregroundStyle(Theme.text)
                    .help(Shell.abbreviate(key))
            } else {
                Text("None yet. Use Edit to create one.").foregroundStyle(Theme.text3)
            }
        } trailing: {
            HStack(spacing: 14) {
                if let key = account.keyPath {
                    Button("Copy") { if let pub = SSH.publicKey(for: key) { Finder.copy(pub) } }
                        .buttonStyle(.plain).foregroundStyle(Theme.text3).help("Copy the public key")
                }
                keyState.font(.system(size: 12.5))
            }
            .font(.system(size: 12.5))
        }
    }

    @ViewBuilder
    private var keyState: some View {
        switch keyStatus {
        case .authenticated? where account.keyMatches(keyStatus): Text("Working").foregroundStyle(Theme.good)
        case .authenticated(let user)?: Text("Signs in as \(user ?? "someone else")").foregroundStyle(Theme.warn)
        case .denied?: Text("Not added yet").foregroundStyle(Theme.warn)
        case .failed(let msg)?: Text("Couldn't check").foregroundStyle(Theme.text3).help(msg)
        case nil: if account.keyPath != nil { Text("Checking…").foregroundStyle(Theme.text3) }
        }
    }

    private func usedForRow(_ folders: [String]) -> some View {
        let served = store.servedHost(for: account)
        return InfoRow(key: "Used in") {
            VStack(alignment: .leading, spacing: 9) {
                if store.isDefault(account) {
                    Text("Everywhere else").foregroundStyle(Theme.text)
                }
                if let served {
                    Text("All \(served) repos").foregroundStyle(Theme.text)
                }
                ForEach(folders, id: \.self) { folder in
                    HStack(spacing: 8) {
                        Text(folder).font(.system(size: 13.5, design: .monospaced)).foregroundStyle(Theme.text)
                            .lineLimit(1).truncationMode(.middle)
                        Button { folderToRemove = folder } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(Theme.text3).help("Stop using this folder")
                    }
                }
                if folders.isEmpty && served == nil && !store.isDefault(account) {
                    Text("No folders yet").foregroundStyle(Theme.text3)
                }
                Button("+ Add folder") {
                    if let folder = Finder.chooseFolder(prompt: "Use for \(account.label)", startingAt: "~") {
                        run { try store.addFolder(folder, to: account) }
                    }
                }
                .buttonStyle(.plain).foregroundStyle(Theme.text2)
            }
        }
    }

    private var signInRow: some View {
        InfoRow(key: "Sign-in") {
            Text(signedIn ? "Signed in to \(account.service)" : "Not signed in")
                .foregroundStyle(signedIn ? Theme.text : Theme.text3)
        } trailing: {
            Group {
                if signedIn {
                    Button("Sign out") {
                        Keychain.deleteToken(for: account.keychainKey)
                        signedIn = false
                    }
                } else {
                    Button("Sign in…") { showSignIn = true }
                }
            }
            .buttonStyle(.plain).foregroundStyle(Theme.text2).font(.system(size: 12.5))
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
        let host = account.host
        keyStatus = await Task.detached { SSH.test(key: key, host: host) }.value
    }

    private func run(_ action: () throws -> Void) {
        do { try action(); error = nil } catch { self.error = error.localizedDescription }
    }
}
