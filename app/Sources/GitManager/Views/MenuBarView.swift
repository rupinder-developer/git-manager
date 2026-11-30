import SwiftUI

/// The menu bar shows only the app's logo: the "quiet branch" from the app icon, as a template
/// image so macOS tints it for light, dark and highlighted menu bars.
struct MenuBarLabel: View {
    var body: some View {
        Image(nsImage: MenuBarIcon.image)
            .accessibilityLabel("Git Manager")
    }
}

enum MenuBarIcon {
    /// Drawn in code on a 16×18 grid (bottom-up coordinates), then scaled down to `scale`.
    /// Same shape as scripts/make-icon.swift.
    static let scale: CGFloat = 0.8
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 16 * scale, height: 18 * scale), flipped: false) { _ in
            let transform = NSAffineTransform()
            transform.scale(by: scale)
            transform.concat()
            NSColor.black.set()
            let trunkX: CGFloat = 4.5, ringR: CGFloat = 2.3
            let top = NSPoint(x: trunkX, y: 14.6), bottom = NSPoint(x: trunkX, y: 3.4)
            let active = NSPoint(x: 11.8, y: 12.6), dotR: CGFloat = 2.4

            let lines = NSBezierPath()
            lines.lineWidth = 1.5
            lines.lineCapStyle = .round
            // Trunk, stopping at the rings so they read as hollow.
            lines.move(to: NSPoint(x: trunkX, y: bottom.y + ringR))
            lines.line(to: NSPoint(x: trunkX, y: top.y - ringR))
            // Branch curving up to the active account, with a small gap under the dot.
            lines.move(to: NSPoint(x: trunkX, y: bottom.y + ringR))
            lines.curve(to: NSPoint(x: active.x, y: active.y - dotR - 1.1),
                        controlPoint1: NSPoint(x: trunkX, y: 9.0),
                        controlPoint2: NSPoint(x: active.x, y: 6.6))
            lines.stroke()

            for p in [top, bottom] {
                let ring = NSBezierPath(ovalIn: NSRect(x: p.x - ringR, y: p.y - ringR, width: ringR * 2, height: ringR * 2))
                ring.lineWidth = 1.4
                ring.stroke()
            }
            NSBezierPath(ovalIn: NSRect(x: active.x - dotR, y: active.y - dotR, width: dotR * 2, height: dotR * 2)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Git Manager"
        return image
    }()
}

/// The menu bar dropdown: your accounts and which one is the default. Nothing else.
struct MenuBarView: View {
    @Environment(AccountStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var hovered: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Default account")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)

            if store.accounts.isEmpty {
                Text("No accounts yet. Open Git Manager to add one.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.text2)
                    .padding(10)
            }

            ForEach(store.accounts) { account in
                row(account)
            }

            Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 6).padding(.horizontal, 8)

            menuButton("Clone a repo…", shortcut: "C") {
                store.cloneAccountID = store.defaultAccount?.id
                open(WindowID.clone)
            }
            menuButton("Open Git Manager", shortcut: "O") { open(WindowID.main) }
            if let release = Updater.shared.pendingRelease {
                updateRow(release)
            }
            Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 6).padding(.horizontal, 8)
            menuButton("Quit", shortcut: "Q", secondary: true) { AppDelegate.quitForReal() }
        }
        .padding(6)
        .frame(width: 300)
        .background(Theme.bg)
        .onAppear { store.refresh() }
    }

    private func row(_ account: Account) -> some View {
        let isDefault = store.isDefault(account)
        let isHovered = hovered == account.id
        return HStack(spacing: 10) {
            AccountDot(account: account)
            Text(account.label)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(isDefault || isHovered ? Theme.text : Theme.text2)
                .lineLimit(1)
            Text(account.service).font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(1)
            Spacer(minLength: 6)
            if isDefault {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.text)
                    .help("Default account")
            } else if isHovered {
                Button("Make default") {
                    store.confirmDefaultID = account.id
                    open(WindowID.confirmDefault)
                }
                .buttonStyle(PillButtonStyle(compact: true))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8).fill(isDefault ? Theme.raised : (isHovered ? Theme.surface : .clear)))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? account.id : (hovered == account.id ? nil : hovered) }
    }

    private func updateRow(_ release: AppRelease) -> some View {
        Button {
            Task { await Updater.shared.installNow() }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(Theme.good).frame(width: 6, height: 6)
                Text("Update to \(release.version) and restart")
                Spacer()
                if case .downloading = Updater.shared.state { ProgressView().controlSize(.mini) }
                if case .installing = Updater.shared.state { ProgressView().controlSize(.mini) }
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }

    private func menuButton(_ title: String, shortcut: Character, secondary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text("⌘\(String(shortcut))").font(.system(size: 11)).foregroundStyle(Theme.text3)
            }
            .font(.system(size: 13))
            .foregroundStyle(secondary ? Theme.text2 : Theme.text)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
        .keyboardShortcut(KeyEquivalent(shortcut), modifiers: .command)
    }

    private func open(_ id: String) {
        openWindow(id: id)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct MenuRowStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 7).fill(hovering || configuration.isPressed ? Theme.surface : .clear))
            .onHover { hovering = $0 }
    }
}

/// "Make Work your default account?" with a typed confirmation.
struct ConfirmDefaultView: View {
    @Environment(AccountStore.self) private var store
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var typed = ""
    @State private var error: String?
    @State private var changes: [ConfigChange] = []

    var body: some View {
        Group {
            if let account = store.account(store.confirmDefaultID) {
                content(account)
            } else {
                Text("Choose an account in the menu bar first.").padding(40)
            }
        }
        .frame(width: 440)
        .activatesApp()
        .onChange(of: store.confirmDefaultID, initial: true) { _, _ in
            typed = ""
            error = nil
            if let account = store.account(store.confirmDefaultID) { changes = store.defaultChanges(for: account) }
        }
    }

    private func content(_ account: Account) -> some View {
        let current = store.defaultAccount
        let valid = TypeToConfirm.matches(typed)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Make \(account.label) your default account?")
                .font(.system(size: 17, weight: .bold))
            (Text("New commits will use ") + Text(account.email).bold().foregroundColor(.white)
                + Text(", except in folders and on servers that belong to another account."))
                .font(.system(size: 13.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            HStack(spacing: 22) {
                if let current {
                    person(current, caption: "now").opacity(0.55)
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary).padding(.bottom, 26)
                }
                person(account, caption: "new default")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)

            TypeToConfirm(text: $typed) { if valid { apply(account) } }
            ChangeList(changes: changes).padding(.top, 14)
            ErrorText(message: error).padding(.top, 10)

            HStack {
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction).buttonStyle(.pill)
                Button("Make default") { apply(account) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.pillPrimary)
                    .disabled(!valid)
            }
            .padding(.top, 20)
        }
        .padding(24)
    }

    private func person(_ account: Account, caption: String) -> some View {
        VStack(spacing: 6) {
            Avatar(account: account, size: 56)
            Text(account.label).font(.system(size: 12.5, weight: .semibold))
            Text(caption).font(.system(size: 11.5)).foregroundStyle(.tertiary)
        }
    }

    private func apply(_ account: Account) {
        guard TypeToConfirm.matches(typed) else { return }
        do {
            try store.makeDefault(account)
            close()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func close() {
        typed = ""
        store.confirmDefaultID = nil
        dismissWindow(id: WindowID.confirmDefault)
    }
}
