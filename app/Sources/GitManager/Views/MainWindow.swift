import SwiftUI

struct MainWindow: View {
    @Environment(AccountStore.self) private var store
    @State private var showAdd = false
    @State private var showRescan = false

    var body: some View {
        Group {
            if !store.toolsInstalled {
                ToolsMissingView()
            } else if !store.hasOnboarded && store.accounts.isEmpty {
                WelcomeView(onFinish: {}, onStartFresh: { showAdd = true })
            } else {
                split
            }
        }
        .sheet(isPresented: $showAdd) {
            AccountEditor(mode: .add).environment(store)
        }
        .sheet(isPresented: $showRescan) {
            WelcomeView(isRescan: true, onFinish: { showRescan = false })
                .environment(store)
                .frame(width: 640, height: 560)
        }
        .onReceive(NotificationCenter.default.publisher(for: .rescanSetup)) { _ in showRescan = true }
        .onAppear(perform: openDemoScreen)
    }

    @Environment(\.openWindow) private var openWindow

    private func openDemoScreen() {
        guard Demo.isOn else { return }
        switch Demo.screen {
        case "confirm": store.confirmDefaultID = Demo.work.id; openWindow(id: WindowID.confirmDefault)
        case "clone": store.cloneAccountID = Demo.work.id; openWindow(id: WindowID.clone)
        case "menu": openWindow(id: "demo-menu")
        case "add": showAdd = true
        default: break
        }
    }

    private var split: some View {
        @Bindable var store = store
        return NavigationSplitView {
            Sidebar(showAdd: $showAdd)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            if let account = store.account(store.selectedID) {
                AccountDetailView(account: account)
                    .id(account.id)
            } else {
                ContentUnavailableView {
                    Label("No account selected", systemImage: "person.crop.circle")
                } actions: {
                    Button("Add account") { showAdd = true }
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Scan for accounts…") { showRescan = true }
                    Button("Check emails again") { Task { await store.checkEmails() } }
                    Divider()
                    Button("Show backups in Finder") {
                        try? FileManager.default.createDirectory(atPath: GitConfig.backupDir, withIntermediateDirectories: true)
                        Finder.reveal(GitConfig.backupDir)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }
}

extension Notification.Name {
    static let rescanSetup = Notification.Name("GitManager.rescanSetup")
}

private struct Sidebar: View {
    @Environment(AccountStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Binding var showAdd: Bool

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            List(selection: $store.selectedID) {
                Section("Accounts") {
                    ForEach(store.accounts) { account in
                        HStack(spacing: 10) {
                            Avatar(account: account, size: 28)
                            Text(account.label).lineLimit(1)
                            Spacer()
                            if !store.issues(for: account).isEmpty {
                                Circle().fill(.orange).frame(width: 8, height: 8).help("Wrong email found")
                            } else if store.isDefault(account) {
                                Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Color.accentColor)
                                    .help("Default account")
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(account.id)
                    }
                }
            }
            .listStyle(.sidebar)

            VStack(alignment: .leading, spacing: 2) {
                sideButton("Add account", icon: "plus.circle") { showAdd = true }
                sideButton("Clone a repo", icon: "arrow.down.circle") {
                    store.cloneAccountID = store.selectedID ?? store.defaultAccount?.id
                    openWindow(id: WindowID.clone)
                }
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .font(.system(size: 12.5))
            .padding(10)
        }
    }

    private func sideButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}
