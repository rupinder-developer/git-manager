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
    }

    // MARK: Queries

    var defaultAccount: Account? {
        guard let email = globalEmail?.lowercased() else { return nil }
        return accounts.first { $0.email.lowercased() == email }
    }

    func isDefault(_ account: Account) -> Bool { defaultAccount?.id == account.id }

    func account(_ id: UUID?) -> Account? { accounts.first { $0.id == id } }

    func folders(for account: Account) -> [String] {
        guard let file = account.configFile else { return [] }
        return folderRules.filter { Shell.expand($0.path) == Shell.expand(file) }.map(\.folder)
    }

    func issues(for account: Account) -> [EmailIssue] { issues.filter { $0.accountID == account.id } }

    /// The account whose folder rule covers `path`, falling back to the default account.
    func account(forPath path: String) -> Account? {
        let full = Shell.expand(path)
        var best: (Account, Int)?
        for account in accounts {
            for folder in folders(for: account) {
                let f = Shell.expand(folder)
                if full == f || full.hasPrefix(f + "/"), f.count > (best?.1 ?? -1) { best = (account, f.count) }
            }
        }
        return best?.0 ?? defaultAccount
    }

    func covers(_ account: Account, path: String) -> Bool {
        let full = Shell.expand(path)
        return folders(for: account).contains { full.hasPrefix(Shell.expand($0) + "/") || full == Shell.expand($0) }
    }

    // MARK: Accounts

    func importAccounts(_ found: [ScanResult.Found]) {
        for item in found where !accounts.contains(where: { $0.username.lowercased() == item.account.username.lowercased() }) {
            var account = item.account
            account.colorIndex = accounts.count
            accounts.append(account)
        }
        hasOnboarded = true
        selectedID = selectedID ?? accounts.first?.id
        save()
        refresh()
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

    func remove(_ account: Account, removeFolderRules: Bool) throws {
        if removeFolderRules {
            GitConfig.backup()
            for rule in folderRules where account.configFile.map({ Shell.expand(rule.path) == Shell.expand($0) }) == true {
                try GitConfig.removeFolderRule(rule)
            }
        }
        Keychain.deleteToken(for: account.username)
        accounts.removeAll { $0.id == account.id }
        issues.removeAll { $0.accountID == account.id }
        if selectedID == account.id { selectedID = accounts.first?.id }
        save()
        refresh()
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
        return changes
    }

    func makeDefault(_ account: Account) throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        let files = [GitConfig.globalFile] + accounts.compactMap(\.configFile)
        GitConfig.backup(files)
        try applyDefault(account)
        refresh()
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
        if account.configFile == nil {
            try? FileManager.default.createDirectory(atPath: GitConfig.appConfigDir, withIntermediateDirectories: true)
            var path = GitConfig.appConfigDir + "/\(account.slug).gitconfig"
            var n = 2
            while FileManager.default.fileExists(atPath: path) { path = GitConfig.appConfigDir + "/\(account.slug)-\(n).gitconfig"; n += 1 }
            account.configFile = path
            if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i] = account }
            save()
        }
        try writeAccountConfig(account, to: account.configFile!)
        // Replace any existing rule for the same folder (one folder, one account).
        let target = Shell.expand(folder)
        for rule in folderRules where Shell.expand(rule.folder) == target { try GitConfig.removeFolderRule(rule) }
        try GitConfig.addFolderRule(folder: folder, configPath: account.configFile!)
        refresh()
        Task { await checkEmails() }
    }

    func removeFolder(_ folder: String, from account: Account) throws {
        if Demo.isOn { throw AppError.message("Demo mode: nothing on this Mac is changed.") }
        GitConfig.backup()
        for rule in folderRules where rule.folder == folder && account.configFile.map({ Shell.expand(rule.path) == Shell.expand($0) }) == true {
            try GitConfig.removeFolderRule(rule)
        }
        refresh()
        issues.removeAll { $0.accountID == account.id && $0.repo.hasPrefix(Shell.expand(folder)) }
    }

    // MARK: Wrong email check

    func checkEmails() async {
        if Demo.isOn { issues = [Demo.issue]; return }
        guard toolsInstalled, !isCheckingEmails else { return }
        isCheckingEmails = true
        let jobs: [(Account, [String])] = accounts.map { ($0, folders(for: $0).map(Shell.expand)) }
        let allEmails = Set(accounts.map { $0.email.lowercased() } + [globalEmail?.lowercased()].compactMap { $0 })
        let ignored = ignoredRepos
        let found = await Task.detached(priority: .utility) {
            var out: [EmailIssue] = []
            for (account, folders) in jobs {
                let others = allEmails.subtracting([account.email.lowercased()])
                for folder in folders {
                    for repo in RepoScanner.repositories(in: folder) where !ignored.contains(repo) {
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
                    ? "GitHub says \(account.username) can't access this repo." : r.err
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
