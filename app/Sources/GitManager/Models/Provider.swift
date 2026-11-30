import Foundation

/// The kind of Git hosting service an account lives on.
enum ProviderKind: String, Codable, CaseIterable, Identifiable {
    case github, gitlab, bitbucket, gitea

    var id: String { rawValue }

    var name: String {
        switch self {
        case .github: return "GitHub"
        case .gitlab: return "GitLab"
        case .bitbucket: return "Bitbucket"
        case .gitea: return "Gitea"
        }
    }

    /// Shorter name for pickers.
    var pickerName: String { self == .gitea ? "Gitea / Forgejo" : name }

    var defaultHost: String {
        switch self {
        case .github: return "github.com"
        case .gitlab: return "gitlab.com"
        case .bitbucket: return "bitbucket.org"
        case .gitea: return "codeberg.org"
        }
    }

    /// Bitbucket Cloud only lives on bitbucket.org; the others can be self-hosted.
    var allowsCustomHost: Bool { self != .bitbucket }

    var serverHint: String {
        switch self {
        case .github: return "github.com, or your GitHub Enterprise server"
        case .gitlab: return "gitlab.com, or your company's GitLab"
        case .bitbucket: return "bitbucket.org"
        case .gitea: return "codeberg.org, or your Gitea / Forgejo server"
        }
    }

    /// Best guess from a host name, for servers found in ~/.ssh/config.
    static func guess(host: String) -> ProviderKind? {
        let h = host.lowercased()
        if h.contains("github") { return .github }
        if h.contains("gitlab") { return .gitlab }
        if h.contains("bitbucket") { return .bitbucket }
        if h.contains("gitea") || h.contains("forgejo") || h.contains("codeberg") { return .gitea }
        return nil
    }
}

/// A specific server: a kind plus a host, e.g. GitLab on gitlab.example.com.
struct Provider: Hashable {
    var kind: ProviderKind
    var host: String

    init(_ kind: ProviderKind, host: String? = nil) {
        self.kind = kind
        let h = (host ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        self.host = h.isEmpty || !kind.allowsCustomHost ? kind.defaultHost : Provider.cleanHost(h)
    }

    /// "https://gitlab.example.com/" → "gitlab.example.com"
    static func cleanHost(_ text: String) -> String {
        var h = text.lowercased()
        for p in ["https://", "http://", "ssh://", "git@"] where h.hasPrefix(p) { h = String(h.dropFirst(p.count)) }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        if let colon = h.firstIndex(of: ":") { h = String(h[..<colon]) }
        return h
    }

    var isPublicDefault: Bool { host == kind.defaultHost }

    /// "GitHub", "GitHub Enterprise", "GitLab", "Codeberg", "Gitea"…
    var name: String {
        switch kind {
        case .github: return isPublicDefault ? "GitHub" : "GitHub Enterprise"
        case .gitea: return host == "codeberg.org" ? "Codeberg" : (host.contains("forgejo") ? "Forgejo" : "Gitea")
        default: return kind.name
        }
    }

    var webBase: String { "https://\(host)" }

    var apiBase: String {
        switch kind {
        case .github: return isPublicDefault ? "https://api.github.com" : "https://\(host)/api/v3"
        case .gitlab: return "https://\(host)/api/v4"
        case .bitbucket: return "https://api.bitbucket.org/2.0"
        case .gitea: return "https://\(host)/api/v1"
        }
    }

    /// Where you paste a public key by hand.
    var sshKeySettingsURL: URL {
        switch kind {
        case .github: return URL(string: "\(webBase)/settings/ssh/new")!
        case .gitlab: return URL(string: "\(webBase)/-/user_settings/ssh_keys")!
        case .bitbucket: return URL(string: "https://bitbucket.org/account/settings/ssh-keys/")!
        case .gitea: return URL(string: "\(webBase)/user/settings/keys")!
        }
    }

    /// Where you create a token, with the right permissions pre-selected when the service supports it.
    var newTokenURL: URL {
        let device = Host.current().localizedName ?? "Mac"
        switch kind {
        case .github:
            var c = URLComponents(string: "\(webBase)/settings/tokens/new")!
            c.queryItems = [URLQueryItem(name: "scopes", value: "repo,read:org,admin:public_key,user:email"),
                            URLQueryItem(name: "description", value: "Git Manager (\(device))")]
            return c.url!
        case .gitlab:
            var c = URLComponents(string: "\(webBase)/-/user_settings/personal_access_tokens")!
            c.queryItems = [URLQueryItem(name: "name", value: "Git Manager (\(device))"),
                            URLQueryItem(name: "scopes", value: "api,read_user")]
            return c.url!
        case .bitbucket:
            return URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!
        case .gitea:
            return URL(string: "\(webBase)/user/settings/applications")!
        }
    }

    /// What to tick when creating the token (shown next to the link).
    var tokenHint: String {
        switch kind {
        case .github: return "The right permissions are pre-selected."
        case .gitlab: return "The api and read_user scopes are pre-selected."
        case .bitbucket: return "Choose “Create API token with scopes”, pick Bitbucket, then read:user, read:repository and write:ssh-key."
        case .gitea: return "Give it read access to repositories and write access to user (for SSH keys)."
        }
    }
}

extension Provider {
    /// Turns what someone typed into an SSH clone URL on this server:
    /// "owner/repo", "group/sub/repo", "https://host/owner/repo", "host/owner/repo" or an SSH URL as-is.
    func sshCloneURL(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("git@") || text.hasPrefix("ssh://") { return text }
        var host = self.host
        for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count))
            if let at = text.firstIndex(of: "@"), text[..<at].contains(":") == false, !text[..<at].contains("/") {
                text = String(text[text.index(after: at)...])     // https://user@bitbucket.org/…
            }
            guard let slash = text.firstIndex(of: "/") else { return nil }
            host = String(text[..<slash]).lowercased()
            text = String(text[text.index(after: slash)...])
        }
        if text.lowercased().hasPrefix(host + "/") { text = String(text.dropFirst(host.count + 1)) }
        // Drop web-only suffixes: /-/tree/main (GitLab), /tree/main, /src/main (Bitbucket, Gitea).
        for marker in ["/-/", "/tree/", "/blob/", "/src/", "/browse"] {
            if let r = text.range(of: marker) { text = String(text[..<r.lowerBound]) }
        }
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix(".git") { text = String(text.dropLast(4)) }
        let parts = text.split(separator: "/")
        guard parts.count >= 2, !parts.contains(where: { $0.contains(" ") }) else { return nil }
        // Only GitLab has nested groups; elsewhere it's owner/repo.
        let path = kind == .gitlab ? parts.joined(separator: "/") : "\(parts[0])/\(parts[1])"
        return "git@\(host):\(path).git"
    }
}
