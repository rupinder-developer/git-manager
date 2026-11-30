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
        .background(CleanTitleBar())
        .onAppear(perform: openDemoScreen)
    }

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private func openDemoScreen() {
        guard Demo.isOn else { return }
        switch Demo.screen {
        case "confirm": store.confirmDefaultID = Demo.work.id; openWindow(id: WindowID.confirmDefault)
        case "clone": store.cloneAccountID = Demo.work.id; openWindow(id: WindowID.clone)
        case "menu": openWindow(id: "demo-menu")
        case "settings": openSettings()
        case "add": showAdd = true
        case "gitlab": store.selectedID = Demo.gitlab.id
        default: break
        }
    }

    private var split: some View {
        HStack(spacing: 0) {
            Sidebar(showAdd: $showAdd)
                .frame(width: 220)
            Rectangle().fill(Theme.line).frame(width: 1)
            Group {
                if let account = store.account(store.selectedID) {
                    AccountDetailView(account: account)
                        .id(account.id)
                } else {
                    VStack(spacing: 14) {
                        Text("No account selected").font(.system(size: 15, weight: .semibold))
                        Button("Add account") { showAdd = true }.buttonStyle(.pillPrimary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bg)
        .ignoresSafeArea()
    }
}

/// Black title bar that blends into the window: transparent, no title, no separator line.
struct CleanTitleBar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { configure(view.window) }
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
    }
}

/// Keeps a small window exactly as tall as its content, growing or shrinking from the bottom so the
/// title bar stays put (SwiftUI otherwise leaves the old height and the content slides under the title bar).
private struct WindowHeightFitter: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let height = height
        DispatchQueue.main.async { fit(view.window, to: height) }
    }

    private func fit(_ window: NSWindow?, to height: CGFloat) {
        guard let window, height > 0 else { return }
        let current = window.contentRect(forFrameRect: window.frame)
        // With a full-size content view the title bar sits inside the content area; leave room for it.
        let titleBar = window.styleMask.contains(.fullSizeContentView)
            ? max(0, current.height - window.contentLayoutRect.height) : 0
        let height = height + titleBar
        guard abs(current.height - height) > 0.5 else { return }
        let size = NSSize(width: current.width, height: height)
        window.contentMinSize = size
        window.contentMaxSize = size
        var frame = window.frameRect(forContentRect: NSRect(origin: current.origin, size: size))
        frame.origin.y = window.frame.maxY - frame.height
        window.setFrame(frame, display: true, animate: window.isVisible)
    }
}

extension View {
    /// Resizes the hosting window to this view's height whenever it changes (e.g. a section expands).
    func fitsWindowHeight() -> some View {
        modifier(FitsWindowHeight())
    }
}

private struct FitsWindowHeight: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { height = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, new in height = new }
            })
            .background(WindowHeightFitter(height: height))
    }
}

extension Notification.Name {
    static let rescanSetup = Notification.Name("GitManager.rescanSetup")
}

private struct Sidebar: View {
    @Environment(AccountStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Binding var showAdd: Bool
    @State private var hovered: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.accounts) { account in row(account) }
                }
            }
            .scrollIndicators(.never)

            Spacer(minLength: 0)
            HStack(spacing: 4) {
                footerButton("plus", "Add account") { showAdd = true }
                Spacer()
                iconButton("arrow.down.circle", help: "Clone a repo") {
                    store.cloneAccountID = store.selectedID ?? store.defaultAccount?.id
                    openWindow(id: WindowID.clone)
                }
                SettingsLink {
                    Image(systemName: "gearshape").frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.text2).help("Settings")
            }
            .font(.system(size: 13))
        }
        .padding(.horizontal, 12)
        .padding(.top, 52)
        .padding(.bottom, 12)
        .background(Theme.bg)
    }

    private func row(_ account: Account) -> some View {
        let selected = store.selectedID == account.id
        let hasIssue = !store.issues(for: account).isEmpty
        return Button { store.selectedID = account.id } label: {
            HStack(spacing: 10) {
                AccountDot(account: account)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.label).lineLimit(1)
                    if store.usesSeveralServices {
                        Text(account.service).font(.system(size: 11)).foregroundStyle(Theme.text3)
                    }
                }
                Spacer(minLength: 4)
                if hasIssue {
                    Circle().fill(Theme.warn).frame(width: 6, height: 6).help("Wrong email found")
                } else if store.isDefault(account) {
                    Text("default").font(.system(size: 11)).foregroundStyle(Theme.text3)
                }
            }
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(selected ? Theme.text : Theme.text2)
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Theme.raised : (hovered == account.id ? Theme.surface : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? account.id : (hovered == account.id ? nil : hovered) }
    }

    private func footerButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.text2)
    }

    private func iconButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(Theme.text2).help(help)
    }
}
