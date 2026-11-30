import Foundation

/// One Git hosting identity on this Mac: who you commit as, which SSH key you push with, and which folders use it.
struct Account: Codable, Identifiable, Hashable {
    var id = UUID()
    var label: String            // "Personal", "Work"…
    var username: String         // login on the service
    var name: String             // commit author name
    var email: String            // commit author email
    var keyPath: String?         // private SSH key
    var configFile: String?      // per-account git config that folder and host rules include
    var colorIndex: Int = 0
    var imported = false
    var kind: ProviderKind = .github
    var host: String = "github.com"
    var avatar: String?          // avatar URL from the service, when it isn't predictable

    init(label: String, username: String, name: String, email: String, keyPath: String? = nil,
         configFile: String? = nil, colorIndex: Int = 0, imported: Bool = false,
         provider: Provider = Provider(.github), avatar: String? = nil) {
        self.label = label; self.username = username; self.name = name; self.email = email
        self.keyPath = keyPath; self.configFile = configFile; self.colorIndex = colorIndex; self.imported = imported
        self.kind = provider.kind; self.host = provider.host; self.avatar = avatar
    }

    // Accounts saved by 1.0 have no provider fields: they're all github.com.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        label = try c.decode(String.self, forKey: .label)
        username = try c.decode(String.self, forKey: .username)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        keyPath = try c.decodeIfPresent(String.self, forKey: .keyPath)
        configFile = try c.decodeIfPresent(String.self, forKey: .configFile)
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        imported = try c.decodeIfPresent(Bool.self, forKey: .imported) ?? false
        kind = try c.decodeIfPresent(ProviderKind.self, forKey: .kind) ?? .github
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? kind.defaultHost
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar)
    }

    var provider: Provider {
        get { Provider(kind, host: host) }
        set { kind = newValue.kind; host = newValue.host }
    }

    /// "GitHub", "GitLab", "Bitbucket", "Codeberg"…
    var service: String { provider.name }

    /// "on GitHub", or "on git.acme.com" for self-hosted servers.
    var whereText: String { provider.isPublicDefault ? service : "\(service) · \(host)" }

    var initials: String {
        let source = label.isEmpty ? username : label
        let words = source.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
        let letters = words.count >= 2 ? [words[0].first, words[1].first] : [source.first]
        return String(letters.compactMap { $0 }).uppercased()
    }

    var avatarURL: URL? {
        if Demo.isOn || username.isEmpty { return nil }
        if let avatar, let url = URL(string: avatar) { return url }
        switch kind {
        case .github: return URL(string: "https://\(host)/\(username).png?size=128")
        case .gitea: return URL(string: "https://\(host)/\(username).png")
        default: return nil
        }
    }

    var sshCommand: String? { keyPath.map(GitConfig.sshCommand(forKey:)) }

    /// A short, filesystem-safe name used for generated files.
    var slug: String {
        let base = (label.isEmpty ? username : label).lowercased()
        let cleaned = base.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let slug = String(cleaned).split(separator: "-").joined(separator: "-")
        return slug.isEmpty ? "account" : slug
    }

    func isSame(as other: Account) -> Bool {
        host == other.host && username.lowercased() == other.username.lowercased()
    }

    /// Keychain item name. github.com keeps the 1.0 format (just the username).
    var keychainKey: String {
        kind == .github && host == "github.com" ? username.lowercased() : "\(host)/\(username.lowercased())"
    }

    var hasToken: Bool { token != nil }
    var token: String? { Demo.isOn ? "demo" : Keychain.token(for: keychainKey) }

    /// Whether an SSH check result means this key signs in as this account.
    func keyMatches(_ result: SSHTestResult?) -> Bool {
        guard case .authenticated(let user)? = result else { return false }
        guard let user else { return true }   // Bitbucket doesn't say who you are
        return user.lowercased() == username.lowercased()
    }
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
