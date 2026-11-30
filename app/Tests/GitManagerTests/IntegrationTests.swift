import XCTest
@testable import GitManager

/// Runs real git commands against a throwaway HOME, never the user's own config.
final class IntegrationTests: XCTestCase {
    private var originalHome: String?
    private var home: String!

    override func setUp() {
        originalHome = ProcessInfo.processInfo.environment["HOME"]
        home = (NSTemporaryDirectory() as NSString).appendingPathComponent("gm-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        setenv("HOME", home, 1)
        setenv("GIT_CONFIG_NOSYSTEM", "1", 1)
    }

    override func tearDown() {
        if let originalHome { setenv("HOME", originalHome, 1) }
        try? FileManager.default.removeItem(atPath: home)
    }

    private let personal = Account(label: "Personal", username: "me", name: "Me", email: "me@personal.dev")
    private let work = Account(label: "Work", username: "me-work", name: "Me", email: "me@work.dev")

    private func makeRepo(_ path: String, localEmail: String?, commits: [String]) -> String {
        let dir = Shell.expand(path)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        Shell.git(["init", "-q", "-b", "main"], cwd: dir)
        if let localEmail { Shell.git(["config", "user.email", localEmail], cwd: dir) }
        for (i, message) in commits.enumerated() {
            try? "\(i)".write(toFile: dir + "/f\(i).txt", atomically: true, encoding: .utf8)
            Shell.git(["add", "."], cwd: dir)
            Shell.git(["commit", "-q", "-m", message], cwd: dir)
        }
        return dir
    }

    func testFolderRuleAndWrongEmailFix() throws {
        try GitConfig.setGlobal("user.name", "Me")
        try GitConfig.setGlobal("user.email", personal.email)

        // The work folder gets its own identity through an includeIf rule.
        let workConfig = GitConfig.appConfigDir + "/work.gitconfig"
        try? FileManager.default.createDirectory(atPath: GitConfig.appConfigDir, withIntermediateDirectories: true)
        try GitConfig.setFile(workConfig, "user.email", work.email)
        try GitConfig.addFolderRule(folder: "~/work", configPath: workConfig)
        XCTAssertEqual(GitConfig.folderRules().map(\.folder), ["~/work"])

        let good = makeRepo("~/work/good", localEmail: nil, commits: ["a"])
        XCTAssertEqual(GitConfig.repo(good, "user.email"), work.email)

        // A repo that overrides the email locally: commits go out with the personal email.
        let bad = makeRepo("~/work/acme/billing", localEmail: personal.email, commits: ["one", "two"])
        XCTAssertEqual(Set(RepoScanner.repositories(in: Shell.expand("~/work"))), [good, bad])

        var account = work
        account.configFile = workConfig
        XCTAssertNil(RepoScanner.check(repo: good, account: account, otherEmails: [personal.email]))
        let issue = try XCTUnwrap(RepoScanner.check(repo: bad, account: account, otherEmails: [personal.email]))
        XCTAssertEqual(issue.localOverride, personal.email)
        XCTAssertEqual(issue.commits.count, 2)
        XCTAssertTrue(issue.canRewrite)

        try RepoScanner.fix(issue, account: account, rewrite: true)
        XCTAssertNil(GitConfig.repo(bad, "user.email", local: true), "local override removed")
        XCTAssertEqual(GitConfig.repo(bad, "user.email"), work.email, "folder rule applies again")
        let authors = Shell.git(["log", "--format=%ae"], cwd: bad).out.split(separator: "\n").map(String.init)
        XCTAssertEqual(authors, [work.email, work.email], "local commits corrected")
        XCTAssertNil(RepoScanner.check(repo: bad, account: account, otherEmails: [personal.email]))
    }

    func testPushedCommitsAreNeverRewritten() throws {
        try GitConfig.setGlobal("user.email", personal.email)
        let repo = makeRepo("~/work/app", localEmail: personal.email, commits: ["pushed"])
        // Simulate a remote that already has the first commit.
        let remote = Shell.expand("~/remote.git")
        Shell.git(["init", "-q", "--bare", remote])
        Shell.git(["remote", "add", "origin", remote], cwd: repo)
        XCTAssertTrue(Shell.git(["push", "-q", "origin", "main"], cwd: repo).ok)
        try? "x".write(toFile: repo + "/new.txt", atomically: true, encoding: .utf8)
        Shell.git(["add", "."], cwd: repo)
        Shell.git(["commit", "-q", "-m", "local"], cwd: repo)

        let issue = try XCTUnwrap(RepoScanner.check(repo: repo, account: work, otherEmails: [personal.email]))
        XCTAssertEqual(issue.commits.filter(\.pushed).count, 1)
        XCTAssertEqual(issue.localCommits.count, 1)

        try RepoScanner.fix(issue, account: work, rewrite: true)
        let authors = Shell.git(["log", "--format=%ae"], cwd: repo).out.split(separator: "\n").map(String.init)
        XCTAssertEqual(authors, [work.email, personal.email], "only the local commit changed")
        XCTAssertEqual(GitConfig.repo(repo, "user.email"), work.email)
    }

    func testRewriteBlockedWithUncommittedChanges() throws {
        try GitConfig.setGlobal("user.email", personal.email)
        let repo = makeRepo("~/work/dirty", localEmail: personal.email, commits: ["a"])
        try? "dirty".write(toFile: repo + "/f0.txt", atomically: true, encoding: .utf8)
        let issue = try XCTUnwrap(RepoScanner.check(repo: repo, account: work, otherEmails: [personal.email]))
        XCTAssertFalse(issue.canRewrite)
        XCTAssertNotNil(issue.rewriteBlocker)
    }

    func testRemoveFolderRule() throws {
        try GitConfig.addFolderRule(folder: "~/oss", configPath: "~/.config/git-manager/oss.gitconfig")
        let rule = try XCTUnwrap(GitConfig.folderRules().first)
        try GitConfig.removeFolderRule(rule)
        XCTAssertTrue(GitConfig.folderRules().isEmpty)
    }

    func testBackupCopiesGitconfig() throws {
        try GitConfig.setGlobal("user.email", "a@b.c")
        let dir = try XCTUnwrap(GitConfig.backup())
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir + "/.gitconfig"))
    }

    func testHostRulesPickTheRightIdentity() throws {
        try GitConfig.setGlobal("user.email", personal.email)
        let workConfig = GitConfig.appConfigDir + "/work.gitconfig"
        let gitlabConfig = GitConfig.appConfigDir + "/gitlab.gitconfig"
        try? FileManager.default.createDirectory(atPath: GitConfig.appConfigDir, withIntermediateDirectories: true)
        try GitConfig.setFile(workConfig, "user.email", work.email)
        try GitConfig.setFile(gitlabConfig, "user.email", "me@gitlab.dev")
        try GitConfig.setFile(gitlabConfig, "core.sshCommand", GitConfig.sshCommand(forKey: "~/.ssh/id_gitlab"))

        // Folder rule first, host rule added later: the host rule must still go *before* it.
        try GitConfig.addFolderRule(folder: "~/work", configPath: workConfig)
        try GitConfig.addHostRule(host: "gitlab.com", configPath: gitlabConfig)
        XCTAssertEqual(Set(GitConfig.hostRules().compactMap(\.host)), ["gitlab.com"])
        XCTAssertEqual(GitConfig.hostRules().count, 4)
        XCTAssertEqual(GitConfig.folderRules().filter(\.isGitDirRule).count, 1, "host rules aren't folder rules")

        func repo(_ path: String, _ remote: String) -> String {
            let dir = makeRepo(path, localEmail: nil, commits: [])
            Shell.git(["remote", "add", "origin", remote], cwd: dir)
            return dir
        }
        XCTAssertEqual(GitConfig.repo(repo("~/code/a", "git@gitlab.com:grp/sub/a.git"), "user.email"), "me@gitlab.dev")
        XCTAssertEqual(GitConfig.repo(repo("~/code/b", "https://gitlab.com/grp/b"), "user.email"), "me@gitlab.dev")
        XCTAssertEqual(GitConfig.repo(repo("~/code/c", "ssh://git@gitlab.com/grp/c.git"), "user.email"), "me@gitlab.dev")
        XCTAssertEqual(GitConfig.repo(repo("~/code/d", "git@github.com:me/d.git"), "user.email"), personal.email)
        XCTAssertEqual(GitConfig.repo(repo("~/work/e", "git@gitlab.com:acme/e.git"), "user.email"), work.email, "folders beat servers")
        let gl = GitConfig.repo(Shell.expand("~/code/a"), "core.sshCommand") ?? ""
        XCTAssertTrue(gl.contains("id_gitlab"))

        for rule in GitConfig.hostRules() { GitConfig.removeHostRule(rule) }
        XCTAssertTrue(GitConfig.hostRules().isEmpty)
        XCTAssertEqual(GitConfig.repo(Shell.expand("~/code/a"), "user.email"), personal.email)
        XCTAssertFalse((try String(contentsOfFile: GitConfig.globalFile, encoding: .utf8)).contains("hasconfig"))
    }

    func testHostRuleKeepsSymlinkedGitconfig() throws {
        let real = Shell.expand("~/dotfiles/gitconfig")
        try FileManager.default.createDirectory(atPath: Shell.expand("~/dotfiles"), withIntermediateDirectories: true)
        try "[user]\n\temail = a@b.c\n".write(toFile: real, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: GitConfig.globalFile, withDestinationPath: real)
        try GitConfig.addHostRule(host: "codeberg.org", configPath: "~/.config/git-manager/cb.gitconfig")
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: GitConfig.globalFile))
        XCTAssertTrue(try String(contentsOfFile: real, encoding: .utf8).contains("codeberg.org"))
    }
}
