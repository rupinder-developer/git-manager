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

    /// The real server this block connects to.
    var server: String { (hostName ?? aliases.first ?? "").lowercased() }

    var isGitHub: Bool {
        server == "github.com" || aliases.contains { $0.lowercased() == "github.com" }
    }
}

enum SSHTestResult: Equatable {
    case authenticated(username: String?)   // nil: the service (Bitbucket) doesn't say who you are
    case denied
    case failed(String)
}

enum SSH {
    static var dir: String { Shell.home + "/.ssh" }
    static var configFile: String { dir + "/config" }

    // Published SSH host keys of the big public services (GitHub: api.github.com/meta; GitLab, Bitbucket
    // and Codeberg: their docs, fingerprints checked), so testing a key never touches ~/.ssh/known_hosts.
    static let knownHostKeys = """
    github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
    github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
    github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
    gitlab.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf
    gitlab.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCsj2bNKTBSpIYDEGk9KxsGh3mySTRgMtXL583qmBpzeQ+jqCMRgBqB98u3z++J1sKlXHWfM9dyhSevkMwSbhoR8XIq/U0tCNyokEi/ueaBMCvbcTHhO7FcwzY92WK4Yt0aGROY5qX2UKSeOvuP4D6TPqKF1onrSzH9bx9XUf2lEdWT/ia1NEKjunUqu1xOB/StKDHMoX4/OKyIzuS0q/T1zOATthvasJFoPrAjkohTyaDUz2LN5JoH839hViyEG82yB+MjcFV5MU3N1l1QL3cVUCh93xSaua1N85qivl+siMkPGbO5xR/En4iEY6K2XPASUEMaieWVNTRCtJ4S8H+9
    gitlab.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBFSMqzJeV9rUzU4kWitGjeR4PWSa29SPqJ1fVkhtj3Hw9xjLVXVYrU9QlYWrOLXBpQ6KWjbjTDTdDkoohFzgbEY=
    bitbucket.org ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBPIQmuzMBuKdWeF4+a2sjSSpBK0iqitSQ+5BM9KhpexuGt20JpTVM7u5BDZngncgrqDMbWdxMWWOGtZ9UgbqgZE=
    bitbucket.org ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDQeJzhupRu0u0cdegZIa8e86EG2qOCsIsD1Xw0xSeiPDlCr7kq97NLmMbpKTX6Esc30NuoqEEHCuc7yWtwp8dI76EEEB1VqY9QJq6vk+aySyboD5QF61I/1WeTwu+deCbgKMGbUijeXhtfbxSxm6JwGrXrhBdofTsbKRUsrN1WoNgUa8uqN1Vx6WAJw1JHPhglEGGHea6QICwJOAr/6mrui/oB7pkaWKHj3z7d1IC4KWLtY47elvjbaTlkN04Kc/5LFEirorGYVbt15kAUlqGM65pk6ZBxtaO3+30LVlORZkxOh+LKL/BvbZ/iRNhItLqNyieoQj/uh/7Iv4uyH/cV/0b4WDSd3DptigWq84lJubb9t/DnZlrJazxyDCulTmKdOR7vs9gMTo+uoIrPSb8ScTtvw65+odKAlBj59dhnVp9zd7QUojOpXlL62Aw56U4oO+FALuevvMjiWeavKhJqlR7i5n9srYcrNV7ttmDw7kf/97P5zauIhxcjX+xHv4M=
    bitbucket.org ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIazEu89wgQZ4bqs3d63QSMzYVa0MuJ2e2gKTKqu+UUO
    codeberg.org ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBL2pDxWr18SoiDJCGZ5LmxPygTlPu+cCKSkpqkvCyQzl5xmIMeKNdfdBpfbCGDPoZQghePzFZkKJNR/v9Win3Sc=
    codeberg.org ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQC8hZi7K1/2E2uBX8gwPRJAHvRAob+3Sn+y2hxiEhN0buv1igjYFTgFO2qQD8vLfU/HT/P/rqvEeTvaDfY1y/vcvQ8+YuUYyTwE2UaVU5aJv89y6PEZBYycaJCPdGIfZlLMmjilh/Sk8IWSEK6dQr+g686lu5cSWrFW60ixWpHpEVB26eRWin3lKYWSQGMwwKv4LwmW3ouqqs4Z4vsqRFqXJ/eCi3yhpT+nOjljXvZKiYTpYajqUC48IHAxTWugrKe1vXWOPxVXXMQEPsaIRc2hpK+v1LmfB7GnEGvF1UAKnEZbUuiD9PBEeD5a1MZQIzcoPWCrTxipEpuXQ5Tni4mN
    codeberg.org ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIVIC02vnjFyL+I4RHfvIGNtOgJMe769VTF1VR4EB3ZB
    """

    static let knownHostNames: Set<String> = ["github.com", "gitlab.com", "bitbucket.org", "codeberg.org"]

    static var knownHostsFile: String {
        let path = GitConfig.appConfigDir + "/known_hosts"
        if (try? String(contentsOfFile: path, encoding: .utf8)) != knownHostKeys {
            try? FileManager.default.createDirectory(atPath: GitConfig.appConfigDir, withIntermediateDirectories: true)
            try? knownHostKeys.write(toFile: path, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(atPath: GitConfig.appConfigDir + "/github_known_hosts") // 1.0 name
        }
        return path
    }

    /// Self-hosted servers: remembered on first contact, in the app's own file.
    static var customKnownHostsFile: String {
        try? FileManager.default.createDirectory(atPath: GitConfig.appConfigDir, withIntermediateDirectories: true)
        return GitConfig.appConfigDir + "/known_hosts_servers"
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

    /// Asks the server which account a key belongs to (`ssh -T git@<host>`).
    static func test(key: String, host: String = "github.com") -> SSHTestResult {
        parseTest(probe(key: key, host: host))
    }

    /// Raw output of `ssh -T git@<host>` with only this key.
    static func probe(key: String, host: String) -> String {
        let known = knownHostNames.contains(host.lowercased())
        let r = Shell.run("/usr/bin/ssh", [
            "-T", "-F", "/dev/null",
            "-i", Shell.expand(key),
            "-o", "IdentitiesOnly=yes",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=10",
            "-o", known ? "StrictHostKeyChecking=yes" : "StrictHostKeyChecking=accept-new",
            "-o", "UserKnownHostsFile=\(known ? knownHostsFile : customKnownHostsFile)",
            "-o", "UseKeychain=yes",
            "-o", "AddKeysToAgent=no",
            "git@\(host)",
        ], timeout: 20)
        return r.stdout + "\n" + r.stderr
    }

    static func parseTest(_ output: String) -> SSHTestResult {
        func capture(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
                  let r = Range(m.range(at: 1), in: output) else { return nil }
            return String(output[r])
        }
        if let user = capture(#"Hi there,\s*([^!\s]+)!"#) { return .authenticated(username: user) }       // Gitea / Forgejo
        if let user = capture(#"Welcome to GitLab, @([^!\s]+)!"#) { return .authenticated(username: user) } // GitLab
        if let user = capture(#"Hi ([A-Za-z0-9_.-]+)!"#) { return .authenticated(username: user) }         // GitHub
        if let user = capture(#"logged in as ([^\s.]+)"#) { return .authenticated(username: user) }        // old Bitbucket
        if output.contains("authenticated via ssh key") || output.contains("successfully authenticated") {
            return .authenticated(username: nil)                                                     // Bitbucket
        }
        if output.contains("Permission denied") { return .denied }
        let line = output.split(separator: "\n").map(String.init).first { !$0.isEmpty } ?? "No response from the server"
        return .failed(line)
    }

    /// Which service answered, from its greeting.
    static func detectKind(_ output: String) -> ProviderKind? {
        let o = output.lowercased()
        if o.contains("welcome to gitlab") { return .gitlab }
        if o.contains("bitbucket") || o.contains("authenticated via ssh key") { return .bitbucket }
        if o.contains("gitea") || o.contains("forgejo") || o.contains("hi there,") { return .gitea }
        if o.contains("github") { return .github }
        return nil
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
