import SwiftUI

struct MenuBarLabel: View {
    let store: AccountStore

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.triangle.branch")
            if let account = store.defaultAccount { Text(account.label) }
        }
    }
}

/// The menu bar dropdown: your accounts and which one is the default. Nothing else.
struct MenuBarView: View {
    @Environment(AccountStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var hovered: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Your GitHub accounts")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)

            if store.accounts.isEmpty {
                Text("No accounts yet. Open Git Manager to add one.")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .padding(10)
            }

            ForEach(store.accounts) { account in
                row(account)
            }

            Divider().padding(.vertical, 6).padding(.horizontal, 8)

            menuButton("Clone a repo…", shortcut: "C") {
                store.cloneAccountID = store.defaultAccount?.id
                open(WindowID.clone)
            }
            menuButton("Open Git Manager…", shortcut: "O") { open(WindowID.main) }
            Divider().padding(.vertical, 6).padding(.horizontal, 8)
            menuButton("Quit", shortcut: "Q", secondary: true) { NSApp.terminate(nil) }
        }
        .padding(6)
        .frame(width: 320)
        .onAppear { store.refresh() }
    }

    private func row(_ account: Account) -> some View {
        let isDefault = store.isDefault(account)
        return HStack(spacing: 12) {
            Avatar(account: account, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(account.label).font(.system(size: 13, weight: .semibold))
                Text(account.username).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            if isDefault {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.accentColor)
                    .help("Default account")
            } else if hovered == account.id {
                Button("Make default") {
                    store.confirmDefaultID = account.id
                    open(WindowID.confirmDefault)
                }
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isDefault ? Color.accentColor.opacity(0.12) : (hovered == account.id ? Color.primary.opacity(0.07) : .clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isDefault ? Color.accentColor.opacity(0.28) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? account.id : (hovered == account.id ? nil : hovered) }
    }

    private func menuButton(_ title: String, shortcut: Character, secondary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text("⌘\(String(shortcut))").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .font(.system(size: 13))
            .foregroundStyle(secondary ? .secondary : .primary)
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
            .background(RoundedRectangle(cornerRadius: 7).fill(hovering || configuration.isPressed ? Color.primary.opacity(0.07) : .clear))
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
            (Text("New commits will use ") + Text(account.email).bold().foregroundColor(.primary)
                + Text(", except in folders that already belong to another account."))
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
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Make default") { apply(account) }
                    .keyboardShortcut(.defaultAction)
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
