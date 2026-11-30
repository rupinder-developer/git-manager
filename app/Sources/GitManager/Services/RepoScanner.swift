import Foundation

/// Finds repositories inside an account's folders and checks which email their commits use.
enum RepoScanner {
    private static let skipped: Set<String> = ["node_modules", "Library", "Pods", "DerivedData", "build", "dist", ".build", "vendor", "target"]

    static func repositories(in folder: String, maxDepth: Int = 4) -> [String] {
        var repos: [String] = []
        func walk(_ dir: String, depth: Int) {
            let fm = FileManager.default
            if fm.fileExists(atPath: dir + "/.git") { repos.append(dir); return }
            guard depth < maxDepth, let children = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for child in children where !child.hasPrefix(".") && !skipped.contains(child) {
                let path = dir + "/" + child
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
                   (try? fm.destinationOfSymbolicLink(atPath: path)) == nil {
                    walk(path, depth: depth + 1)
                }
            }
        }
        walk(folder, depth: 0)
        return repos
    }

    static func check(repo: String, account: Account, otherEmails: Set<String>) -> EmailIssue? {
        let expected = account.email
        let effective = GitConfig.repo(repo, "user.email")
        let local = GitConfig.repo(repo, "user.email", local: true)

        let log = Shell.git(["log", "-n", "30", "--format=%H%x1f%ae%x1f%s%x1f%cr"], cwd: repo)
        let localOnly = Set(Shell.git(["rev-list", "HEAD", "--not", "--remotes"], cwd: repo).out.split(separator: "\n").map(String.init))

        var commits: [EmailIssue.Commit] = []
        if log.ok {
            for line in log.out.split(separator: "\n") {
                let f = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
                guard f.count == 4, otherEmails.contains(f[1].lowercased()) else { continue }
                commits.append(.init(hash: f[0], subject: f[2], email: f[1], when: f[3], pushed: !localOnly.contains(f[0])))
            }
        }

        let configWrong = (effective ?? "").lowercased() != expected.lowercased()
        let hasLocalWrong = commits.contains { !$0.pushed }
        guard configWrong || hasLocalWrong else { return nil }

        // Correcting commits is only offered when it's safe and simple.
        var blocker: String?
        if !hasLocalWrong {
            blocker = nil
        } else if !Shell.git(["status", "--porcelain"], cwd: repo).out.isEmpty {
            blocker = "You have uncommitted changes in this repo."
        } else if Shell.exists(repo + "/.git/rebase-merge") || Shell.exists(repo + "/.git/rebase-apply") {
            blocker = "A rebase is already in progress."
        } else if !Shell.git(["rev-list", "--merges", "HEAD", "--not", "--remotes"], cwd: repo).out.isEmpty {
            blocker = "The local commits include a merge."
        } else if !Shell.git(["symbolic-ref", "-q", "HEAD"], cwd: repo).ok {
            blocker = "The repo isn't on a branch."
        }

        return EmailIssue(
            repo: repo, accountID: account.id, expected: expected, effective: effective, localOverride: local,
            commits: commits, canRewrite: hasLocalWrong && blocker == nil, rewriteBlocker: blocker)
    }

    static func fix(_ issue: EmailIssue, account: Account, rewrite: Bool) throws {
        let repo = issue.repo
        GitConfig.backup([repo + "/.git/config"])

        // 1. Remove the repo's own override so the folder rule applies, or set the right email directly.
        if let local = issue.localOverride, local.lowercased() != account.email.lowercased() {
            Shell.git(["config", "--local", "--unset-all", "user.email"], cwd: repo)
            if let localName = GitConfig.repo(repo, "user.name", local: true), localName != account.name {
                Shell.git(["config", "--local", "--unset-all", "user.name"], cwd: repo)
            }
        }
        if (GitConfig.repo(repo, "user.email") ?? "").lowercased() != account.email.lowercased() {
            let r = Shell.git(["config", "--local", "user.email", account.email], cwd: repo)
            guard r.ok else { throw AppError.command("git config", r.err) }
            if !account.name.isEmpty { Shell.git(["config", "--local", "user.name", account.name], cwd: repo) }
        }

        // 2. Optionally correct commits that exist only on this Mac.
        guard rewrite, issue.canRewrite else { return }
        let local = Shell.git(["rev-list", "HEAD", "--not", "--remotes"], cwd: repo).out
            .split(separator: "\n").map(String.init)
        guard let oldest = local.last else { return }
        let parent = Shell.git(["rev-parse", "--verify", "-q", oldest + "^"], cwd: repo)

        let wrong = Set(issue.localCommits.map { $0.email.lowercased() })
        let patterns = wrong.map(shellQuote).joined(separator: "|")
        let author = shellQuote("\(account.name.isEmpty ? account.username : account.name) <\(account.email)>")
        let script = "case \"$(git log -1 --format=%ae | tr '[:upper:]' '[:lower:]')\" in \(patterns)) " +
            "git commit --amend --no-edit --no-verify --allow-empty --author=\(author) >/dev/null ;; esac"

        var args = ["rebase", "-q"]
        args += parent.ok ? [parent.out] : ["--root"]
        args += ["--exec", script]
        let r = Shell.git(args, cwd: repo, env: ["GIT_EDITOR": "true", "GIT_SEQUENCE_EDITOR": "true"], timeout: 300)
        if !r.ok {
            Shell.git(["rebase", "--abort"], cwd: repo)
            throw AppError.command("Correcting commits", r.err)
        }
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
