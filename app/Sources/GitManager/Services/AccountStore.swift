import AppKit
import Foundation
import Observation

/// One line of "technical details": a config value that will change.
struct ConfigChange: Identifiable, Hashable {
    let file: String
    let key: String
    let old: String?
    let new: String?
    var id: String { file + key }
}

@MainActor
@Observable
final class AccountStore {
    static let shared = AccountStore()

    private(set) var accounts: [Account] = []
    private(set) var folderRules: [FolderRule] = []
    private(set) var hostRules: [HostRule] = []
    private(set) var globalKey: String?
    private(set) var globalEmail: String?
    private(set) var globalName: String?
    private(set) var issues: [EmailIssue] = []
    private(set) var isCheckingEmails = false
    private(set) var toolsInstalled = true
    var hasOnboarded = false
    var ignoredRepos: Set<String> = []
    var selectedID: UUID?
    var confirmDefaultID: UUID?
    var cloneAccountID: UUID?

    private struct State: Codable {
        var accounts: [Account]
        var hasOnboarded: Bool
        var ignoredRepos: [String]
    }

    private var stateURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Git Manager", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }

    init() {
        if Demo.isOn {
            accounts = Demo.accounts
            folderRules = Demo.rules
            hostRules = Demo.hostRules
            globalEmail = Demo.personal.email
            globalName = Demo.personal.name
            hasOnboarded = Demo.screen != "welcome"
            if Demo.screen == "welcome" { accounts = [] }
            selectedID = Demo.work.id
            issues = [Demo.issue]
            return
        }
        if let data = try? Data(contentsOf: stateURL),
           let state = try? JSONDecoder().decode(State.self, from: data) {
            accounts = state.accounts
            hasOnboarded = state.hasOnboarded
            ignoredRepos = Set(state.ignoredRepos)
        }
        selectedID = accounts.first?.id
        refresh()
    }

    func save() {
        if Demo.isOn { return }
        let state = State(accounts: accounts, hasOnboarded: hasOnboarded, ignoredRepos: Array(ignoredRepos))
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: stateURL, options: .atomic) }
    }

    /// Re-reads ~/.gitconfig so the UI always reflects what Git will actually do.
    func refresh() {
        if Demo.isOn { return }
        toolsInstalled = Shell.run("/usr/bin/xcode-select", ["-p"]).ok
        guard toolsInstalled else { return }
        globalEmail = GitConfig.global("user.email")
        globalName = GitConfig.global("user.name")
        folderRules = GitConfig.folderRules().filter(\.isGitDirRule)
        hostRules = GitConfig.hostRules()
        globalKey = GitConfig.keyPath(fromSSHCommand: GitConfig.global("core.sshCommand"))
    }

    // MARK: Queries

    var defaultAccount: Account? {
        guard let email = globalEmail?.lowercased() else { return nil }
        let matches = accounts.filter { $0.email.lowercased() == email }
        // The same email is often used on several services: the global SSH key decides.
        if matches.count > 1, let key = globalKey,
           let byKey = matches.first(where: { $0.keyPath.map(Shell.expand) == key }) { return byKey }
        return matches.first
    }

    /// True when accounts live on more than one server, so the UI names the service next to each one.
    var usesSeveralServices: Bool { Set(accounts.map(\.host)).count > 1 }

    /// "jane-codes" or "jane-codes · GitLab"
    func subtitle(_ account: Account) -> String {
        usesSeveralServices || account.kind != .github ? "\(account.username) · \(account.service)" : account.username
    }

    func isDefault(_ account: Account) -> Bool { defaultAccount?.id == account.id }

    func account(_ id: UUID?) -> Account? { accounts.first { $0.id == id } }

    func folders(for account: Account) -> [String] {
        guard let file = account.configFile else { return [] }
        return folderRules.filter { Shell.expand($0.path) == Shell.expand(file) }.map(\.folder)
    }

    /// The server whose repos all use this account (outside its folders), if any.
    func servedHost(for account: Account) -> String? {
        guard let file = account.configFile.map(Shell.expand) else { return nil }
        return hostRules.first { Shell.expand($0.path) == file && $0.host == account.host }?.host
    }

    /// Accounts on the same server as `account` that aren't the default (so they could serve the host).
    func canServeHost(_ account: Account) -> Bool {
        defaultAccount?.host != account.host && servedHost(for: account) == nil
    }

    func issues(for account: Account) -> [EmailIssue] { issues.filter { $0.accountID == account.id } }

    /// The account whose folder rule covers `path`, falling back to the default account.
    func account(forPath path: String) -> Account? {
        folderOwner(of: path) ?? defaultAccount
    }

    /// The account of the deepest folder containing `path`: the one Git uses, since subfolder rules
    /// are always written after their parent's (see `GitConfig.sortFolderRules`).
    func folderOwner(of path: String) -> Account? {
        let pairs = accounts.flatMap { a in folders(for: a).map { (Shell.expand($0), a.id) } }
        return account(AccountStore.deepestOwner(of: path, in: pairs))
    }

    /// The id paired with the deepest folder in `folders` that contains `path`.
    nonisolated static func deepestOwner(of path: String, in folders: [(String, UUID)]) -> UUID? {
        let full = Shell.expand(path).lowercased()
        var best: (UUID, Int)?
        for (folder, id) in folders {
            let f = folder.lowercased()
            if full == f || full.hasPrefix(f + "/"), f.count > (best?.1 ?? -1) { best = (id, f.count) }
        }
        return best?.0
    }

    /// True when one of this account's folders decides the identity of repos at `path`.
    func covers(_ account: Account, path: String) -> Bool {
        folderOwner(of: path)?.id == account.id
    }

    // MARK: Accounts

    func importAccounts(_ found: [ScanResult.Found]) {
        for item in found where !accounts.contains(where: { $0.isSame(as: item.account) }) {
            var account = item.account
            account.colorIndex = accounts.count
            accounts.append(account)
        }
        hasOnboarded = true
        selectedID = selectedID ?? accounts.first?.id
        save()
        refresh()
        if !Demo.isOn {
            GitConfig.backup([GitConfig.globalFile])
            try? syncHostRules()
        }
        Task { await checkEmails() }
    }

    func add(_ account: Account) throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        var account = account
        account.colorIndex = accounts.count
        accounts.append(account)
        hasOnboarded = true
        selectedID = account.id
        save()
        // If nothing is the default yet, the first account becomes it (no existing identity is overwritten).
        if globalEmail == nil { try applyDefault(account) }
        refresh()
        GitConfig.backup([GitConfig.globalFile])
        try syncHostRules()
    }

    func update(_ account: Account) throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        guard let i = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        let wasDefault = isDefault(accounts[i])
        GitConfig.backup([GitConfig.globalFile] + [account.configFile].compactMap { $0 })
        accounts[i] = account
        save()
        if let file = account.configFile, FileManager.default.fileExists(atPath: file) {
            try writeAccountConfig(account, to: file)
        }
        if wasDefault { try applyDefault(account) }
        refresh()
    }

    /// Saves app-only details (like an avatar) without touching Git settings.
    func updateQuietly(_ account: Account) {
        guard let i = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[i] = account
        save()
    }

    func remove(_ account: Account, removeFolderRules: Bool) throws {
        if removeFolderRules {
            GitConfig.backup()
            for rule in folderRules where account.configFile.map({ Shell.expand(rule.path) == Shell.expand($0) }) == true {
                try GitConfig.removeFolderRule(rule)
            }
        }
        Keychain.deleteToken(for: account.keychainKey)
        if let file = account.configFile.map(Shell.expand) {
            for rule in hostRules where Shell.expand(rule.path) == file { GitConfig.removeHostRule(rule) }
        }
        accounts.removeAll { $0.id == account.id }
        issues.removeAll { $0.accountID == account.id }
        if selectedID == account.id { selectedID = accounts.first?.id }
        save()
        refresh()
        try? syncHostRules()
    }

    // MARK: Default account

    /// What changes in ~/.gitconfig if `account` becomes the default.
    func defaultChanges(for account: Account) -> [ConfigChange] {
        if Demo.isOn {
            return [.init(file: "~/.gitconfig", key: "user.email", old: defaultAccount?.email, new: account.email),
                    .init(file: "~/.gitconfig", key: "core.sshCommand", old: defaultAccount?.sshCommand, new: account.sshCommand)]
        }
        let file = "~/.gitconfig"
        var changes: [ConfigChange] = []
        let oldName = GitConfig.global("user.name"), oldEmail = GitConfig.global("user.email")
        let oldSSH = GitConfig.global("core.sshCommand")
        if oldName != account.name { changes.append(.init(file: file, key: "user.name", old: oldName, new: account.name)) }
        if oldEmail != account.email { changes.append(.init(file: file, key: "user.email", old: oldEmail, new: account.email)) }
        if let ssh = account.sshCommand, oldSSH != ssh {
            changes.append(.init(file: file, key: "core.sshCommand", old: oldSSH, new: ssh))
        } else if account.sshCommand == nil, let oldSSH {
            changes.append(.init(file: file, key: "core.sshCommand", old: oldSSH, new: nil))
        }
        // Folder rules must keep their own key once the global key changes.
        for other in accounts where other.id != account.id {
            if let cfg = other.configFile, let ssh = other.sshCommand, !folders(for: other).isEmpty,
               GitConfig.file(cfg, "core.sshCommand") == nil {
                changes.append(.init(file: Shell.abbreviate(cfg), key: "core.sshCommand", old: nil, new: ssh))
            }
        }
        let plan = hostRulePlan(defaultHost: account.host)
        for rule in plan.remove where rule.pattern.hasPrefix("git@") {
            changes.append(.init(file: file, key: "\(rule.host ?? "") repos", old: Shell.abbreviate(rule.path), new: nil))
        }
        for other in plan.add {
            changes.append(.init(file: file, key: "\(other.host) repos", old: nil,
                                 new: "\(other.label) (\(Shell.abbreviate(other.configFile ?? configPath(for: other))))"))
        }
        return changes
    }

    func makeDefault(_ account: Account) throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        let files = [GitConfig.globalFile] + accounts.compactMap(\.configFile)
        GitConfig.backup(files)
        try applyDefault(account)
        refresh()
        try syncHostRules()
        Task { await checkEmails() }
    }

    private func applyDefault(_ account: Account) throws {
        for other in accounts where other.id != account.id {
            if let cfg = other.configFile, let ssh = other.sshCommand, !folders(for: other).isEmpty,
               GitConfig.file(cfg, "core.sshCommand") == nil {
                try GitConfig.setFile(cfg, "core.sshCommand", ssh)
            }
        }
        if !account.name.isEmpty { try GitConfig.setGlobal("user.name", account.name) }
        try GitConfig.setGlobal("user.email", account.email)
        if let ssh = account.sshCommand {
            try GitConfig.setGlobal("core.sshCommand", ssh)
        } else {
            GitConfig.unsetGlobal("core.sshCommand")   // never leave the previous account's key in charge
        }
    }

    // MARK: Folders

    private func writeAccountConfig(_ account: Account, to file: String) throws {
        if !account.name.isEmpty { try GitConfig.setFile(file, "user.name", account.name) }
        try GitConfig.setFile(file, "user.email", account.email)
        if let ssh = account.sshCommand { try GitConfig.setFile(file, "core.sshCommand", ssh) }
    }

    func addFolder(_ folder: String, to account: Account) throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        guard var account = self.account(account.id) else { return }
        GitConfig.backup()
        account = ensureConfigFile(account)
        try writeAccountConfig(account, to: account.configFile!)
        // Replace any existing rule for the same folder (one folder, one account).
        let target = Shell.expand(folder)
        for rule in folderRules where Shell.expand(rule.folder) == target { try GitConfig.removeFolderRule(rule) }
        try GitConfig.addFolderRule(folder: folder, configPath: account.configFile!)
        try GitConfig.sortFolderRules()
        refresh()
        Task { await checkEmails() }
    }

    /// Where an account's own config file goes when it doesn't have one yet.
    private func configPath(for account: Account) -> String {
        var path = GitConfig.appConfigDir + "/\(account.slug).gitconfig"
        var n = 2
        let taken = Set(accounts.filter { $0.id != account.id }.compactMap { $0.configFile.map(Shell.expand) })
        while FileManager.default.fileExists(atPath: path) || taken.contains(path) {
            path = GitConfig.appConfigDir + "/\(account.slug)-\(n).gitconfig"; n += 1
        }
        return path
    }

    private func ensureConfigFile(_ account: Account) -> Account {
        guard account.configFile == nil else { return account }
        var account = account
        try? FileManager.default.createDirectory(atPath: GitConfig.appConfigDir, withIntermediateDirectories: true)
        account.configFile = configPath(for: account)
        if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i] = account }
        save()
        return account
    }

    func removeFolder(_ folder: String, from account: Account) throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        GitConfig.backup()
        for rule in folderRules where rule.folder == folder && account.configFile.map({ Shell.expand(rule.path) == Shell.expand($0) }) == true {
            try GitConfig.removeFolderRule(rule)
        }
        try GitConfig.sortFolderRules()
        refresh()
        issues.removeAll { $0.accountID == account.id && $0.repo.hasPrefix(Shell.expand(folder)) }
    }

    // MARK: Servers (host rules)

    /// Rules Git Manager owns: they point at an account's config file or live in the app's folder.
    private func isOurs(_ rule: HostRule) -> Bool {
        let path = Shell.expand(rule.path)
        return path.hasPrefix(GitConfig.appConfigDir + "/") || accounts.contains { $0.configFile.map(Shell.expand) == path }
    }

    private func owner(of rule: HostRule) -> Account? {
        accounts.first { $0.configFile.map(Shell.expand) == Shell.expand(rule.path) }
    }

    /// Every server other than the default account's gets one account for all of its repos, so a
    /// GitLab repo never tries to push with your GitHub key.
    func hostRulePlan(defaultHost: String?) -> (add: [Account], remove: [HostRule]) {
        let ours = hostRules.filter(isOurs)
        var remove: [HostRule] = []
        var add: [Account] = []
        for rule in ours {
            guard let host = rule.host, host != defaultHost, let owner = owner(of: rule), owner.host == host else {
                remove.append(rule); continue
            }
        }
        var hosts: [String] = []
        for a in accounts where a.host != defaultHost && !hosts.contains(a.host) { hosts.append(a.host) }
        for host in hosts {
            let current = ours.filter { $0.host == host && !remove.contains($0) }
            let owners = Set(current.compactMap { owner(of: $0)?.id })
            if owners.count == 1, Set(current.map(\.pattern)) == Set(HostRule.patterns(for: host)) { continue }
            remove += current
            let candidates = accounts.filter { $0.host == host }
            let pick = current.compactMap(owner(of:)).first ?? candidates.first { $0.keyPath != nil } ?? candidates.first
            if let pick { add.append(pick) }
        }
        return (add, remove)
    }

    func syncHostRules() throws {
        if Demo.isOn { return }
        refresh()
        let plan = hostRulePlan(defaultHost: defaultAccount?.host)
        guard !plan.add.isEmpty || !plan.remove.isEmpty else { return }
        for rule in plan.remove { GitConfig.removeHostRule(rule) }
        for candidate in plan.add {
            let account = ensureConfigFile(candidate)
            try writeAccountConfig(account, to: account.configFile!)
            try GitConfig.addHostRule(host: account.host, configPath: account.configFile!)
        }
        refresh()
    }

    /// "Use for all gitlab.com repos": moves the server's rule to this account.
    func serveHost(with account: Account) throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        GitConfig.backup()
        for rule in hostRules where rule.host == account.host && isOurs(rule) { GitConfig.removeHostRule(rule) }
        let account = ensureConfigFile(account)
        try writeAccountConfig(account, to: account.configFile!)
        try GitConfig.addHostRule(host: account.host, configPath: account.configFile!)
        refresh()
        Task { await checkEmails() }
    }

    // MARK: Wrong email check

    func checkEmails() async {
        if Demo.isOn { issues = [Demo.issue]; return }
        guard toolsInstalled, !isCheckingEmails else { return }
        isCheckingEmails = true
        let jobs: [(Account, [String])] = accounts.map { ($0, folders(for: $0).map(Shell.expand)) }
        let owners = jobs.flatMap { job in job.1.map { ($0, job.0.id) } }
        let allEmails = Set(accounts.map { $0.email.lowercased() } + [globalEmail?.lowercased()].compactMap { $0 })
        let ignored = ignoredRepos
        let found = await Task.detached(priority: .utility) {
            var out: [EmailIssue] = []
            for (account, folders) in jobs {
                let others = allEmails.subtracting([account.email.lowercased()])
                for folder in folders {
                    // Repos in a subfolder that belongs to another account are that account's to check.
                    for repo in RepoScanner.repositories(in: folder)
                    where !ignored.contains(repo) && AccountStore.deepestOwner(of: repo, in: owners) == account.id {
                        if let issue = RepoScanner.check(repo: repo, account: account, otherEmails: others) { out.append(issue) }
                    }
                }
            }
            return out
        }.value
        issues = found
        isCheckingEmails = false
    }

    func ignore(_ issue: EmailIssue) {
        ignoredRepos.insert(issue.repo)
        issues.removeAll { $0.id == issue.id }
        save()
    }

    func fix(_ issue: EmailIssue, rewriteLocalCommits: Bool) async throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        guard let account = account(issue.accountID) else { return }
        try await Task.detached { try RepoScanner.fix(issue, account: account, rewrite: rewriteLocalCommits) }.value
        issues.removeAll { $0.id == issue.id }
        await checkEmails()
    }

    // MARK: Clone

    func clone(_ sshURL: String, as account: Account, into parent: String) async throws -> String {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        let name = ((sshURL as NSString).lastPathComponent as NSString).deletingPathExtension
        let destination = (Shell.expand(parent) as NSString).appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: destination) else {
            throw AppError.message("A folder named “\(name)” already exists there.")
        }
        try? FileManager.default.createDirectory(atPath: Shell.expand(parent), withIntermediateDirectories: true)
        let covered = covers(account, path: destination)
        try await Task.detached {
            var env: [String: String] = [:]
            if let ssh = account.sshCommand { env["GIT_SSH_COMMAND"] = ssh }
            let r = Shell.git(["clone", sshURL, destination], env: env, timeout: 900)
            guard r.ok else {
                let detail = r.err.contains("Repository not found") || r.err.contains("Permission denied")
                    ? "\(account.service) says \(account.username) can't access this repo." : r.err
                throw AppError.command("Clone", detail)
            }
            // Outside the account's folders, pin the identity in the repo itself.
            if !covered {
                if !account.name.isEmpty { Shell.git(["config", "user.name", account.name], cwd: destination) }
                Shell.git(["config", "user.email", account.email], cwd: destination)
                if let ssh = account.sshCommand { Shell.git(["config", "core.sshCommand", ssh], cwd: destination) }
            }
        }.value
        return destination
    }
}
