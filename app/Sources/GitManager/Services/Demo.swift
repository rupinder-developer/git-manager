import Foundation

/// `GitManager --demo [--demo-screen menu|confirm|clone|fix|welcome|settings]`
/// Fills the app with sample accounts in memory only (no Git, Keychain or file changes).
/// Used for screenshots and for trying the app without touching a real setup.
enum Demo {
    static let isOn = CommandLine.arguments.contains("--demo")

    static var screen: String? {
        guard let i = CommandLine.arguments.firstIndex(of: "--demo-screen"), i + 1 < CommandLine.arguments.count else { return nil }
        return CommandLine.arguments[i + 1]
    }

    /// `--demo-appearance light|dark` pins the look for screenshots.
    static var appearance: String? {
        guard let i = CommandLine.arguments.firstIndex(of: "--demo-appearance"), i + 1 < CommandLine.arguments.count else { return nil }
        return CommandLine.arguments[i + 1]
    }

    static let personal = Account(label: "Personal", username: "jane-codes", name: "Jane Appleseed",
                                  email: "jane@hey.dev", keyPath: "~/.ssh/id_ed25519", colorIndex: 0)
    static let work = Account(label: "Work", username: "jane-acme", name: "Jane Appleseed",
                              email: "jane@acme.com", keyPath: "~/.ssh/id_ed25519_work",
                              configFile: "~/.config/git-manager/work.gitconfig", colorIndex: 1)
    static let oss = Account(label: "Open source", username: "jane-oss", name: "Jane Appleseed",
                             email: "jane@oss.dev", keyPath: "~/.ssh/id_ed25519_oss",
                             configFile: "~/.config/git-manager/open-source.gitconfig", colorIndex: 2)
    static let gitlab = Account(label: "Client", username: "jane.appleseed", name: "Jane Appleseed",
                                email: "jane@northwind.io", keyPath: "~/.ssh/id_ed25519_gitlab",
                                configFile: "~/.config/git-manager/client.gitconfig", colorIndex: 3,
                                provider: Provider(.gitlab))

    static var accounts: [Account] { [personal, work, oss, gitlab] }

    static var hostRules: [HostRule] {
        HostRule.patterns(for: "gitlab.com").map { HostRule(pattern: $0, path: "~/.config/git-manager/client.gitconfig") }
    }

    static var rules: [FolderRule] {
        [FolderRule(condition: "gitdir:~/work/", path: "~/.config/git-manager/work.gitconfig"),
         FolderRule(condition: "gitdir:~/oss/", path: "~/.config/git-manager/open-source.gitconfig")]
    }

    static var issue: EmailIssue {
        EmailIssue(
            repo: Shell.expand("~/work/billing"), accountID: work.id, expected: work.email,
            effective: personal.email, localOverride: personal.email,
            commits: [
                .init(hash: "a3f9c21aa", subject: "Add invoice retry", email: personal.email, when: "2 hours ago", pushed: false),
                .init(hash: "7be0d44bb", subject: "Fix rounding in totals", email: personal.email, when: "5 hours ago", pushed: false),
                .init(hash: "19ce8a0cc", subject: "Bump dependencies", email: personal.email, when: "yesterday", pushed: true),
            ],
            canRewrite: true, rewriteBlocker: nil)
    }

    static var repos: [RemoteRepo] {
        let names = [("acme-inc", "payments-api", "Go"), ("acme-inc", "payments-dashboard", "TypeScript"),
                     ("jane-acme", "payout-scripts", "Python"), ("acme-inc", "design-system", "Swift")]
        return names.enumerated().map { i, n in
            RemoteRepo(id: "\(i)", name: n.1, fullName: "\(n.0)/\(n.1)", isPrivate: true, language: n.2,
                       sshURL: "git@github.com:\(n.0)/\(n.1).git")
        }
    }

    static var scan: ScanResult {
        var r = ScanResult()
        r.found = [
            .init(account: personal, notes: ["SSH key works", "Currently your default"], isDefault: true, folders: []),
            .init(account: work, notes: ["SSH key works", "Used in the ~/work folder"], isDefault: false, folders: ["~/work"]),
            .init(account: gitlab, notes: ["SSH key works on GitLab", "Used for all gitlab.com repos"], isDefault: false, folders: []),
        ]
        r.skipped = [.init(key: SSHKey(path: "~/.ssh/id_rsa", type: "rsa", comment: ""), reason: "Not linked to an account on GitHub, GitLab, Bitbucket or Codeberg")]
        return r
    }
}
