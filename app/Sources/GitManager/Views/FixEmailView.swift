import SwiftUI

/// "Some commits in billing used the wrong email": fixes the repo's setting, optionally corrects local commits.
struct FixEmailView: View {
    @Environment(AccountStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let issue: EmailIssue

    @State private var rewrite = true
    @State private var typed = ""
    @State private var working = false
    @State private var error: String?

    private var account: Account? { store.account(issue.accountID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(issue.commits.isEmpty ? "\(issue.name) is set to the wrong email" : "Some commits in \(issue.name) used the wrong email")
                .font(.system(size: 17, weight: .bold))
            lead.padding(.top, 8)

            if !issue.commits.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(issue.commits.prefix(8).enumerated()), id: \.element.id) { index, commit in
                        if index > 0 { Divider() }
                        HStack(spacing: 12) {
                            Text(commit.subject).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Text(commit.when).font(.system(size: 11.5)).foregroundStyle(.tertiary)
                            Tag(text: commit.pushed ? "Already pushed" : "Only on this Mac", style: commit.pushed ? .warning : .neutral)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.1)))
                .padding(.top, 16)
            }

            if !issue.localCommits.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: $rewrite) {
                        Text("Also correct the \(issue.localCommits.count) commit\(issue.localCommits.count == 1 ? "" : "s") that \(issue.localCommits.count == 1 ? "is" : "are") only on this Mac")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .disabled(!issue.canRewrite)
                    Text(issue.canRewrite
                         ? "Only the author email changes. Commits you already pushed stay as they are."
                         : "Not available: \(issue.rewriteBlocker ?? "this repo is busy").")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .padding(.leading, 20)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
                .padding(.top, 14)
            }

            TypeToConfirm(text: $typed) { Task { await apply() } }.padding(.top, 18)

            ChangeList(changes: changes).padding(.top, 14)
            ErrorText(message: error).padding(.top, 10)

            HStack {
                Button("Don't warn me for this repo") { store.ignore(issue); dismiss() }
                    .buttonStyle(.plain).foregroundStyle(Theme.text2)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.pill)
                Button("Fix email") { Task { await apply() } }
                    .buttonStyle(.pillPrimary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!TypeToConfirm.matches(typed) || working)
            }
            .padding(.top, 20)
        }
        .padding(24)
        .frame(width: 540)
        .background(Theme.bg)
    }

    private var lead: some View {
        let folder = account.flatMap { a in
            store.folders(for: a)
                .filter { issue.repo == Shell.expand($0) || issue.repo.hasPrefix(Shell.expand($0) + "/") }
                .max { Shell.expand($0).count < Shell.expand($1).count }
        }
        let where_ = folder.map { "in your \(account?.label ?? "") folder (\($0))" } ?? "set up for \(account?.label ?? "this account")"
        let wrong = issue.commits.first?.email ?? issue.effective ?? "another email"
        return (Text("This repo is \(where_), so commits should use ")
            + Text(issue.expected).bold().foregroundColor(.primary)
            + Text(issue.commits.isEmpty ? ". Right now new commits would use " : ". These recent ones used ")
            + Text(wrong).bold().foregroundColor(.primary)
            + Text(" instead."))
            .font(.system(size: 13.5)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var changes: [ConfigChange] {
        let file = Shell.abbreviate(issue.repo) + "/.git/config"
        var list: [ConfigChange] = []
        if let local = issue.localOverride, local.lowercased() != issue.expected.lowercased() {
            list.append(.init(file: file, key: "user.email", old: local, new: "(removed: the folder rule applies)"))
        } else if issue.configIsWrong {
            list.append(.init(file: file, key: "user.email", old: issue.effective, new: issue.expected))
        }
        if rewrite && issue.canRewrite {
            for commit in issue.localCommits {
                list.append(.init(file: "commit \(commit.hash.prefix(7))", key: "author", old: commit.email, new: issue.expected))
            }
        }
        return list
    }

    private func apply() async {
        guard TypeToConfirm.matches(typed), !working else { return }
        working = true; error = nil
        defer { working = false }
        do {
            try await store.fix(issue, rewriteLocalCommits: rewrite && issue.canRewrite)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
