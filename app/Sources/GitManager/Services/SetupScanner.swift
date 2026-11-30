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
    static func scan() -> ScanResult {
        let start = Date()
        var result = ScanResult()

        let globalName = GitConfig.global("user.name")
        let globalEmail = GitConfig.global("user.email")
        let globalKey = GitConfig.keyPath(fromSSHCommand: GitConfig.global("core.sshCommand"))
        result.globalName = globalName
        result.globalEmail = globalEmail

        let rules = GitConfig.folderRules().filter(\.isGitDirRule)
        let hosts = SSH.hosts()
        let keys = SSH.keys()

        // Ask GitHub which account each key belongs to, in parallel.
        var tests = [String: SSHTestResult]()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: keys.count) { i in
            let r = SSH.test(key: keys[i].path)
            lock.lock(); tests[keys[i].path] = r; lock.unlock()
        }

        // The key plain `git@github.com` uses: Host github.com in ~/.ssh/config, or a default key name.
        let githubHostKeys = hosts.filter { $0.aliases.contains { $0.lowercased() == "github.com" } }.flatMap(\.identityFiles)
        let defaultNames = ["id_ed25519", "id_ecdsa", "id_rsa"]

        // Group verified keys by GitHub username (first key wins).
        var byUser: [(user: String, key: SSHKey)] = []
        for key in keys {
            switch tests[key.path] {
            case let .authenticated(user)?:
                if !byUser.contains(where: { $0.user.lowercased() == user.lowercased() }) {
                    byUser.append((user, key))
                } else {
                    result.skipped.append(.init(key: key, reason: "Another key for \(user) is already used"))
                }
            case .denied?:
                result.skipped.append(.init(key: key, reason: "Not linked to any GitHub account"))
            case let .failed(message)?:
                let reason = message.contains("passphrase") || message.contains("Permission")
                    ? "Couldn't be checked (it has a passphrase)" : "Couldn't reach GitHub to check it"
                result.skipped.append(.init(key: key, reason: reason))
            case nil:
                break
            }
        }

        var usedRules = Set<FolderRule>()
        var defaultAssigned = false

        for (index, entry) in byUser.enumerated() {
            let keyPath = entry.key.path
            let aliases = hosts.filter { $0.identityFiles.contains(keyPath) }.flatMap(\.aliases)

            // Folder rules whose config file points at this key, or whose name matches the key's host alias.
            var matchedRules = rules.filter { rule in
                GitConfig.keyPath(fromSSHCommand: GitConfig.file(rule.path, "core.sshCommand")) == keyPath
            }
            if matchedRules.isEmpty {
                matchedRules = rules.filter { rule in
                    let folderName = (rule.folder as NSString).lastPathComponent.lowercased()
                    return aliases.contains { alias in
                        let a = alias.lowercased()
                        return a != "github.com" && (a.hasSuffix("-" + folderName) || a.hasSuffix("." + folderName) || a.hasSuffix("_" + folderName))
                    }
                }
            }
            matchedRules.removeAll { usedRules.contains($0) }
            usedRules.formUnion(matchedRules)

            let isDefault = !defaultAssigned && (
                globalKey == keyPath
                || (globalKey == nil && matchedRules.isEmpty &&
                    (githubHostKeys.contains(keyPath) || (githubHostKeys.isEmpty && defaultNames.contains(entry.key.name))))
            )
            if isDefault { defaultAssigned = true }

            let ruleFile = matchedRules.first?.path
            let email = ruleFile.flatMap { GitConfig.file($0, "user.email") } ?? (isDefault ? globalEmail : nil) ?? ""
            let name = ruleFile.flatMap { GitConfig.file($0, "user.name") } ?? globalName ?? entry.user
            let folders = matchedRules.map(\.folder)

            var label = entry.user
            if isDefault { label = "Personal" }
            if let folder = folders.first { label = ((folder as NSString).lastPathComponent).capitalized }

            var notes = ["SSH key works"]
            if isDefault { notes.append("Currently your default") }
            for folder in folders { notes.append("Used in the \(folder) folder") }
            if email.isEmpty { notes.append("Email will be filled in from GitHub") }

            let account = Account(
                label: label, username: entry.user, name: name, email: email,
                keyPath: keyPath, configFile: ruleFile.map(Shell.expand),
                colorIndex: index, imported: true)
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

    /// Fills missing emails with the GitHub noreply address (which always works).
    static func fillMissingEmails(_ found: [ScanResult.Found]) async -> [ScanResult.Found] {
        var out = found
        for i in out.indices where out[i].account.email.isEmpty {
            if let user = try? await GitHubAPI.publicUser(out[i].account.username) {
                out[i].account.email = user.email ?? user.noreplyEmail
                if let name = user.name, !name.isEmpty, out[i].account.name == out[i].account.username {
                    out[i].account.name = name
                }
            }
        }
        return out
    }
}
