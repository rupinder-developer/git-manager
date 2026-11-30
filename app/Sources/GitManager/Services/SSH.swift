import Foundation

struct SSHKey: Hashable, Identifiable {
    var path: String          // private key path
    var type: String          // ed25519, rsa…
    var comment: String
    var modified: Date?

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var publicPath: String { path + ".pub" }
}

/// A `Host` block from ~/.ssh/config.
struct SSHHost: Hashable {
    var aliases: [String]
    var hostName: String?
    var identityFiles: [String]

    var isGitHub: Bool {
        (hostName ?? aliases.first ?? "").lowercased() == "github.com"
            || aliases.contains { $0.lowercased() == "github.com" }
    }
}

enum SSHTestResult: Equatable {
    case authenticated(username: String)
    case denied
    case failed(String)
}

enum SSH {
    static var dir: String { Shell.home + "/.ssh" }
    static var configFile: String { dir + "/config" }

    // GitHub's published SSH host keys (https://api.github.com/meta), so testing a key
    // never has to touch the user's known_hosts file.
    static let githubHostKeys = """
    github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
    github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
    github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
    """

    static var knownHostsFile: String {
        let path = GitConfig.appConfigDir + "/github_known_hosts"
        if (try? String(contentsOfFile: path, encoding: .utf8)) != githubHostKeys {
            try? FileManager.default.createDirectory(atPath: GitConfig.appConfigDir, withIntermediateDirectories: true)
            try? githubHostKeys.write(toFile: path, atomically: true, encoding: .utf8)
        }
        return path
    }

    // MARK: Keys

    /// Private keys in ~/.ssh that have a matching .pub file.
    static func keys() -> [SSHKey] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        return names.filter { $0.hasSuffix(".pub") }.compactMap { pub in
            let priv = dir + "/" + String(pub.dropLast(4))
            guard fm.fileExists(atPath: priv),
                  let contents = try? String(contentsOfFile: dir + "/" + pub, encoding: .utf8) else { return nil }
            let parts = contents.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 2)
            guard parts.count >= 2, parts[0].hasPrefix("ssh-") || parts[0].hasPrefix("ecdsa") || parts[0].hasPrefix("sk-") else { return nil }
            let type = parts[0].replacingOccurrences(of: "ssh-", with: "")
            let modified = (try? fm.attributesOfItem(atPath: priv))?[.modificationDate] as? Date
            return SSHKey(path: priv, type: type, comment: parts.count > 2 ? String(parts[2]) : "", modified: modified)
        }
        .sorted { $0.name < $1.name }
    }

    static func publicKey(for keyPath: String) -> String? {
        (try? String(contentsOfFile: Shell.expand(keyPath) + ".pub", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Creates a new ed25519 key without a passphrase at ~/.ssh/id_ed25519_<slug>.
    static func generateKey(slug: String, email: String) throws -> String {
        var path = dir + "/id_ed25519_" + slug
        var n = 2
        while FileManager.default.fileExists(atPath: path) { path = dir + "/id_ed25519_\(slug)_\(n)"; n += 1 }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let r = Shell.run("/usr/bin/ssh-keygen", ["-t", "ed25519", "-C", email, "-f", path, "-N", "", "-q"])
        guard r.ok else { throw AppError.command("ssh-keygen", r.err) }
        return path
    }

    // MARK: Testing

    /// Asks GitHub which account a key belongs to (`ssh -T git@github.com`).
    static func test(key: String) -> SSHTestResult {
        let r = Shell.run("/usr/bin/ssh", [
            "-T", "-F", "/dev/null",
            "-i", Shell.expand(key),
            "-o", "IdentitiesOnly=yes",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=10",
            "-o", "StrictHostKeyChecking=yes",
            "-o", "UserKnownHostsFile=\(knownHostsFile)",
            "-o", "UseKeychain=yes",
            "-o", "AddKeysToAgent=no",
            "git@github.com",
        ], timeout: 20)
        return parseTest(r.stdout + "\n" + r.stderr)
    }

    static func parseTest(_ output: String) -> SSHTestResult {
        if let range = output.range(of: #"Hi ([A-Za-z0-9-]+)!"#, options: .regularExpression) {
            let name = output[range].dropFirst(3).dropLast()
            return .authenticated(username: String(name))
        }
        if output.contains("Permission denied") { return .denied }
        let line = output.split(separator: "\n").map(String.init).first { !$0.isEmpty } ?? "No response from GitHub"
        return .failed(line)
    }

    // MARK: Config

    static func hosts() -> [SSHHost] {
        guard let text = try? String(contentsOfFile: configFile, encoding: .utf8) else { return [] }
        return parseConfig(text)
    }

    static func parseConfig(_ text: String) -> [SSHHost] {
        var hosts: [SSHHost] = []
        var current: SSHHost?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \t=\""))
            switch key {
            case "host":
                if let c = current { hosts.append(c) }
                current = SSHHost(aliases: value.split(separator: " ").map(String.init), hostName: nil, identityFiles: [])
            case "match":
                if let c = current { hosts.append(c) }
                current = nil
            case "hostname":
                current?.hostName = value
            case "identityfile":
                current?.identityFiles.append(Shell.expand(value))
            default:
                break
            }
        }
        if let c = current { hosts.append(c) }
        return hosts
    }
}
