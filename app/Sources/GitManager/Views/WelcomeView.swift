import SwiftUI

/// First launch (and "Scan for accounts"): finds the Git accounts already set up on this Mac.
struct WelcomeView: View {
    @Environment(AccountStore.self) private var store
    var isRescan = false
    var onFinish: () -> Void = {}
    var onStartFresh: () -> Void = {}

    @State private var result: ScanResult?
    @State private var selected: Set<UUID> = []

    private var newFound: [ScanResult.Found] {
        (result?.found ?? []).filter { item in
            !store.accounts.contains { $0.isSame(as: item.account) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    if let result {
                        found(result)
                    } else {
                        scanning
                    }
                }
                .padding(.horizontal, 36).padding(.top, 40).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            footer
        }
        .background(Theme.bg)
        .task { await scan() }
    }

    private var scanning: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Looking at your Git setup…").font(.system(size: 17, weight: .semibold))
            Text("Checking your SSH keys with GitHub, GitLab, Bitbucket and Codeberg. Nothing is changed.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .padding(.top, 80)
    }

    @ViewBuilder
    private func found(_ result: ScanResult) -> some View {
        let items = newFound
        badge(ok: !items.isEmpty)
        Text(title(items.count))
            .font(.system(size: 22, weight: .bold))
            .multilineTextAlignment(.center)
            .padding(.top, 16)
        Text(items.isEmpty ? subtitleEmpty : "Choose which ones Git Manager should look after.")
            .font(.system(size: 13.5)).foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.top, 6)

        if !items.isEmpty {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: min(items.count, 2)), spacing: 14) {
                ForEach(items) { item in card(item) }
            }
            .frame(maxWidth: items.count == 1 ? 320 : 600)
            .padding(.top, 26)
        }

        if !result.skipped.isEmpty {
            Text(skippedText(result.skipped))
                .font(.system(size: 12)).foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
        }
    }

    private func badge(ok: Bool) -> some View {
        Circle()
            .fill(Theme.raised)
            .frame(width: 56, height: 56)
            .overlay(Circle().strokeBorder(Theme.line2))
            .overlay(Image(systemName: ok ? "checkmark" : "person.crop.circle.badge.plus")
                .font(.system(size: 22, weight: .semibold)).foregroundStyle(ok ? Theme.good : Theme.text))
    }

    private func card(_ item: ScanResult.Found) -> some View {
        let isOn = selected.contains(item.id)
        return Button {
            if isOn { selected.remove(item.id) } else { selected.insert(item.id) }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Avatar(account: item.account, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.account.username).font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(1).minimumScaleFactor(0.8)
                            ServiceBadge(account: item.account)
                        }
                        Text(item.account.email.isEmpty ? "email filled in for you" : item.account.email)
                            .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(isOn ? Theme.text : Color.secondary.opacity(0.5))
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(item.notes, id: \.self) { note in
                        Label(note, systemImage: "checkmark")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                            .labelStyle(NoteLabelStyle())
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isOn ? Theme.raised : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isOn ? Palette.dot(item.account.colorIndex) : Theme.line, lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack {
            if isRescan {
                Button("Close") { onFinish() }.keyboardShortcut(.cancelAction).buttonStyle(.pill)
            } else {
                Button(newFound.isEmpty ? "Add an account" : "Start fresh") {
                    store.hasOnboarded = true
                    store.save()
                    onStartFresh()
                }
                .buttonStyle(.pill)
            }
            Spacer()
            if result != nil {
                Button("Scan again") { Task { await scan() } }.buttonStyle(.pill)
                if !newFound.isEmpty {
                    Button(selected.count == 1 ? "Use this account" : "Use these accounts") {
                        store.importAccounts(newFound.filter { selected.contains($0.id) })
                        onFinish()
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.pillPrimary)
                    .disabled(selected.isEmpty)
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 24).padding(.vertical, 14)
        .background(Theme.bg)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    private func scan() async {
        result = nil
        if Demo.isOn { result = Demo.scan; selected = Set(newFound.map(\.id)); return }
        let scanned = await Task.detached(priority: .userInitiated) { SetupScanner.scan() }.value
        var filled = scanned
        filled.found = await SetupScanner.fillMissingEmails(scanned.found, globalEmail: scanned.globalEmail)
        result = filled
        selected = Set(newFound.map(\.id))
    }

    private func title(_ count: Int) -> String {
        switch count {
        case 0: return isRescan ? "No new accounts found" : "Let's add your first account"
        case 1: return "We found 1 Git account on this Mac"
        default: return "We found \(count) Git accounts on this Mac"
        }
    }

    private var subtitleEmpty: String {
        isRescan ? "Everything on this Mac is already in Git Manager."
                 : "No SSH keys linked to GitHub, GitLab, Bitbucket or Codeberg were found. Add an account and Git Manager will set one up for you."
    }

    private func skippedText(_ skipped: [ScanResult.SkippedKey]) -> String {
        if skipped.count == 1 {
            return "1 key (\(skipped[0].key.name)) was left alone. \(skipped[0].reason)."
        }
        return "\(skipped.count) other keys were left alone: " + skipped.map { "\($0.key.name)" }.joined(separator: ", ") + "."
    }
}

private struct NoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.font(.system(size: 10, weight: .bold)).foregroundStyle(.green)
            configuration.title
        }
    }
}

/// Shown when Apple's command line tools (which include Git) are missing.
struct ToolsMissingView: View {
    @Environment(AccountStore.self) private var store

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "hammer.circle.fill")
                .font(.system(size: 54)).foregroundStyle(Theme.text)
            Text("Git isn't installed yet").font(.system(size: 22, weight: .bold))
            Text("Git Manager needs Apple's free Command Line Tools, which include Git and SSH.\nmacOS will download them for you. It takes a few minutes.")
                .multilineTextAlignment(.center)
                .font(.system(size: 13.5)).foregroundStyle(.secondary)
            HStack {
                Button("Install Command Line Tools") {
                    Shell.run("/usr/bin/xcode-select", ["--install"])
                }
                .keyboardShortcut(.defaultAction)
                Button("Check again") { store.refresh() }
            }
            .controlSize(.large)
            .padding(.top, 6)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
