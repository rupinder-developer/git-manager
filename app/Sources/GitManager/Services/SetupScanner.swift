import Foundation

/// What the scanner found on this Mac. Nothing is changed while scanning.
struct ScanResult {
    struct Found: Identifiable, Hashable {
        var account: Account
        var notes: [String]           // plain-language facts shown on the card
        var isDefault: Bool
        var folders: [String]
        var id: UUID { account.id }
    }

    struct SkippedKey: Hashable {
        let key: SSHKey
        let reason: String
    }

    var found: [Found] = []
    var skipped: [SkippedKey] = []
    var globalName: String?
    var globalEmail: String?
    var duration: TimeInterval = 0
}

enum SetupScanner {
    struct Server: Hashable {
        let host: String
        let kind: ProviderKind?   // nil: decided from the server's greeting
    }

    /// Public services, plus self-hosted Git servers named in ~/.ssh/config.
    static func servers(from hosts: [SSHHost]) -> [Server] {
        var out = ProviderKind.allCases.map { Server(host: $0.defaultHost, kind: $0) }
        for h in hosts {
            let s = h.server
            guard !s.isEmpty, !s.contains("*"), !s.contains("%"), !out.contains(where: { $0.host == s }) else { continue }
            let guess = ProviderKind.guess(host: s)
            if guess != nil || s.hasPrefix("git.") || s.hasPrefix("code.") || s.hasPrefix("scm.") {
                out.append(Server(host: s, kind: guess == .bitbucket ? nil : guess))
            }
        }
        return out
    }

    static func scan() -> ScanResult {
        let start = Date()
        var result = ScanResult()

        let globalName = GitConfig.global("user.name")
        let globalEmail = GitConfig.global("user.email")
        let globalKey = GitConfig.keyPath(fromSSHCommand: GitConfig.global("core.sshCommand"))
        result.globalName = globalName
        result.globalEmail = globalEmail

        let rules = GitConfig.folderRules().filter(\.isGitDirRule)
        let hostRules = GitConfig.hostRules()
        let hosts = SSH.hosts()
        let keys = SSH.keys()
        let servers = servers(from: hosts)

        // Ask every server which account each key belongs to, all in parallel.
        let pairs = keys.flatMap { key in servers.map { (key, $0) } }
        var outputs = [Int: String]()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: pairs.count) { i in
            let out = SSH.probe(key: pairs[i].0.path, host: pairs[i].1.host)
            lock.lock(); outputs[i] = out; lock.unlock()
        }

        struct Entry { let user: String; let key: SSHKey; let provider: Provider }
        var entries: [Entry] = []
        var bitbucketOnly: [SSHKey] = []
        for key in keys {
            var matched = false
            var githubResult: SSHTestResult?
            for (i, pair) in pairs.enumerated() where pair.0 == key {
                let output = outputs[i] ?? ""
                let test = SSH.parseTest(output)
                if pair.1.host == "github.com" { githubResult = test }
                guard case .authenticated(let user) = test,
                      let kind = pair.1.kind ?? SSH.detectKind(output) else { continue }
                matched = true
                guard let user else {
                    if !bitbucketOnly.contains(key) { bitbucketOnly.append(key) }
                    continue
                }
                let provider = Provider(kind, host: pair.1.host)
                if entries.contains(where: { $0.provider.host == provider.host && $0.user.lowercased() == user.lowercased() }) {
                    result.skipped.append(.init(key: key, reason: "Another key for \(user) is already used"))
                } else {
                    entries.append(Entry(user: user, key: key, provider: provider))
                }
            }
            if matched { bitbucketOnly.removeAll { $0 == key && entries.contains { $0.key == key } }; continue }
            switch githubResult {
            case .failed(let message)?:
                let reason = message.contains("passphrase") || message.contains("Permission")
                    ? "Couldn't be checked (it has a passphrase)" : "Couldn't reach the servers to check it"
                result.skipped.append(.init(key: key, reason: reason))
            default:
                result.skipped.append(.init(key: key, reason: "Not linked to an account on GitHub, GitLab, Bitbucket or Codeberg"))
            }
        }
        for key in bitbucketOnly {
            result.skipped.append(.init(key: key, reason: "Works with Bitbucket. Use “Add account” and pick this key"))
        }

        // GitHub first, so it wins ties for the default.
        entries.sort { ($0.provider.kind == .github ? 0 : 1) < ($1.provider.kind == .github ? 0 : 1) }

        // The key plain `git@github.com` uses: Host github.com in ~/.ssh/config, or a default key name.
        let githubHostKeys = hosts.filter { $0.aliases.contains { $0.lowercased() == "github.com" } }.flatMap(\.identityFiles)
        let defaultNames = ["id_ed25519", "id_ecdsa", "id_rsa"]

        var usedRules = Set<FolderRule>()
        var defaultAssigned = false
        let multipleServices = Set(entries.map(\.provider.host)).count > 1

        for (index, entry) in entries.enumerated() {
            let keyPath = entry.key.path
            let host = entry.provider.host
            let aliases = hosts.filter { $0.identityFiles.contains(keyPath) && ($0.hostName == nil || $0.server == host) }.flatMap(\.aliases)

            // Folder rules whose config file points at this key, or whose name matches the key's host alias.
            var matchedRules = rules.filter { rule in
                GitConfig.keyPath(fromSSHCommand: GitConfig.file(rule.path, "core.sshCommand")) == keyPath
            }
            if matchedRules.isEmpty {
                matchedRules = rules.filter { rule in
                    let folderName = (rule.folder as NSString).lastPathComponent.lowercased()
                    return aliases.contains { alias in
                        let a = alias.lowercased()
                        return a != host && (a.hasSuffix("-" + folderName) || a.hasSuffix("." + folderName) || a.hasSuffix("_" + folderName))
                    }
                }
            }
            matchedRules.removeAll { usedRules.contains($0) }
            usedRules.formUnion(matchedRules)

            let hostRule = hostRules.first { rule in
                rule.host == host && GitConfig.keyPath(fromSSHCommand: GitConfig.file(rule.path, "core.sshCommand")) == keyPath
            }

            let isDefault = !defaultAssigned && (
                globalKey == keyPath
                || (globalKey == nil && matchedRules.isEmpty && host == "github.com" &&
                    (githubHostKeys.contains(keyPath) || (githubHostKeys.isEmpty && defaultNames.contains(entry.key.name))))
            )
            if isDefault { defaultAssigned = true }

            let ruleFile = matchedRules.first?.path ?? hostRule?.path
            let email = ruleFile.flatMap { GitConfig.file($0, "user.email") } ?? (isDefault ? globalEmail : nil) ?? ""
            let name = ruleFile.flatMap { GitConfig.file($0, "user.name") } ?? globalName ?? entry.user
            let folders = matchedRules.map(\.folder)

            var label = entry.provider.kind == .github ? entry.user : entry.provider.name
            if isDefault { label = "Personal" }
            if let folder = folders.first { label = ((folder as NSString).lastPathComponent).capitalized }

            var notes = [multipleServices || entry.provider.kind != .github ? "SSH key works on \(entry.provider.name)" : "SSH key works"]
            if isDefault { notes.append("Currently your default") }
            for folder in folders { notes.append("Used in the \(folder) folder") }
            if hostRule != nil { notes.append("Used for all \(host) repos") }
            if email.isEmpty { notes.append("Email will be filled in for you") }

            let account = Account(
                label: label, username: entry.user, name: name, email: email,
                keyPath: keyPath, configFile: ruleFile.map(Shell.expand),
                colorIndex: index, imported: true, provider: entry.provider)
            result.found.append(.init(account: account, notes: notes, isDefault: isDefault, folders: folders))
        }

        // Avoid two cards with the same label.
        var seen = [String: Int]()
        for i in result.found.indices {
            let label = result.found[i].account.label
            seen[label, default: 0] += 1
            if seen[label]! > 1 { result.found[i].account.label = result.found[i].account.username }
        }

        result.duration = Date().timeIntervalSince(start)
        return result
    }

    /// Fills missing emails from the public profile, then the service's noreply address, then your global email.
    static func fillMissingEmails(_ found: [ScanResult.Found], globalEmail: String?) async -> [ScanResult.Found] {
        var out = found
        for i in out.indices {
            let a = out[i].account
            let needsEmail = a.email.isEmpty
            guard let user = await ProviderAPI.publicUser(a.provider, login: a.username) else {
                if needsEmail { out[i].account.email = globalEmail ?? "" }
                continue
            }
            if needsEmail { out[i].account.email = user.emails.first ?? globalEmail ?? "" }
            if let name = user.name, !name.isEmpty, a.name == a.username { out[i].account.name = name }
            if a.kind == .gitlab || a.kind == .gitea { out[i].account.avatar = user.avatarURL }
        }
        return out
    }
}
