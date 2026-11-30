import Foundation

/// One GitHub identity on this Mac: who you commit as, which SSH key you push with, and which folders use it.
struct Account: Codable, Identifiable, Hashable {
    var id = UUID()
    var label: String            // "Personal", "Work"…
    var username: String         // GitHub login
    var name: String             // commit author name
    var email: String            // commit author email
    var keyPath: String?         // private SSH key
    var configFile: String?      // per-account git config that folder rules include
    var colorIndex: Int = 0
    var imported = false

    var initials: String {
        let source = label.isEmpty ? username : label
        let words = source.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
        let letters = words.count >= 2 ? [words[0].first, words[1].first] : [source.first]
        return String(letters.compactMap { $0 }).uppercased()
    }

    var avatarURL: URL? { username.isEmpty || Demo.isOn ? nil : URL(string: "https://github.com/\(username).png?size=128") }

    var sshCommand: String? { keyPath.map(GitConfig.sshCommand(forKey:)) }

    /// A short, filesystem-safe name used for generated files.
    var slug: String {
        let base = (label.isEmpty ? username : label).lowercased()
        let cleaned = base.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let slug = String(cleaned).split(separator: "-").joined(separator: "-")
        return slug.isEmpty ? "account" : slug
    }

    var hasToken: Bool { token != nil }
    var token: String? { Demo.isOn ? "demo" : Keychain.token(for: username) }
}

/// A repo whose commits use another one of your emails.
struct EmailIssue: Identifiable, Hashable {
    struct Commit: Hashable, Identifiable {
        let hash: String
        let subject: String
        let email: String
        let when: String
        let pushed: Bool
        var id: String { hash }
    }

    let repo: String             // absolute path
    let accountID: UUID
    let expected: String
    let effective: String?       // email Git will use for the next commit
    let localOverride: String?   // user.email set in the repo's own .git/config
    let commits: [Commit]        // recent commits made with one of your other emails
    let canRewrite: Bool         // local-only commits can be corrected safely
    let rewriteBlocker: String?

    var id: String { repo }
    var name: String { (repo as NSString).lastPathComponent }
    var wrongEmail: String { commits.first?.email ?? effective ?? localOverride ?? "" }
    var localCommits: [Commit] { commits.filter { !$0.pushed } }
    var configIsWrong: Bool { (effective ?? "").lowercased() != expected.lowercased() }
}
