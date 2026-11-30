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

    // MARK: Nested folders

    private func folderConfig(_ name: String, email: String, key: String) throws -> String {
        let path = GitConfig.appConfigDir + "/\(name).gitconfig"
        try? FileManager.default.createDirectory(atPath: GitConfig.appConfigDir, withIntermediateDirectories: true)
        try GitConfig.setFile(path, "user.email", email)
        try GitConfig.setFile(path, "core.sshCommand", GitConfig.sshCommand(forKey: key))
        return path
    }

    private func identity(_ repo: String) -> (email: String?, key: String?) {
        (GitConfig.repo(repo, "user.email"), GitConfig.keyPath(fromSSHCommand: GitConfig.repo(repo, "core.sshCommand")))
    }

    /// Subfolder added before its parent: after sorting, the subfolder still wins, for the email and the SSH key.
    func testSubfolderWinsWhateverOrderFoldersAreAdded() throws {
        try GitConfig.setGlobal("user.email", "default@test.dev")
        let workCfg = try folderConfig("work", email: work.email, key: "~/.ssh/id_rsa")
        let personalCfg = try folderConfig("personal", email: personal.email, key: "~/.ssh/id_rsa_personal")
        let inSub = makeRepo("~/code/personal/site", localEmail: nil, commits: [])
        let inParent = makeRepo("~/code/api", localEmail: nil, commits: [])
        let outside = makeRepo("~/elsewhere/x", localEmail: nil, commits: [])

        // Wrong order without sorting: the parent wins (this is the bug being fixed).
        try GitConfig.addFolderRule(folder: "~/code/personal", configPath: personalCfg)
        try GitConfig.addFolderRule(folder: "~/code", configPath: workCfg)
        XCTAssertEqual(identity(inSub).email, work.email, "precondition: unsorted, the parent overrides")

        try GitConfig.sortFolderRules()
        XCTAssertEqual(GitConfig.folderRules().map(\.folder), ["~/code", "~/code/personal"])
        XCTAssertEqual(identity(inSub).email, personal.email)
        XCTAssertEqual(identity(inSub).key, Shell.expand("~/.ssh/id_rsa_personal"))
        XCTAssertEqual(identity(inParent).email, work.email)
        XCTAssertEqual(identity(inParent).key, Shell.expand("~/.ssh/id_rsa"))
        XCTAssertEqual(identity(outside).email, "default@test.dev")
        XCTAssertNil(identity(outside).key)

        // A repo cloned into the subfolder after the rules exist gets the subfolder's account too.
        let cloned = Shell.expand("~/code/personal/cloned")
        XCTAssertTrue(Shell.git(["clone", "-q", inParent, cloned]).ok)
        XCTAssertEqual(identity(cloned).email, personal.email)
        XCTAssertEqual(identity(cloned).key, Shell.expand("~/.ssh/id_rsa_personal"))
    }

    func testRightOrderIsLeftUntouched() throws {
        try GitConfig.addFolderRule(folder: "~/code", configPath: "~/.config/git-manager/work.gitconfig")
        try GitConfig.addFolderRule(folder: "~/code/personal", configPath: "~/.config/git-manager/personal.gitconfig")
        try GitConfig.addFolderRule(folder: "~/oss", configPath: "~/.config/git-manager/oss.gitconfig")
        let before = try String(contentsOfFile: GitConfig.globalFile, encoding: .utf8)
        try GitConfig.sortFolderRules()
        XCTAssertEqual(try String(contentsOfFile: GitConfig.globalFile, encoding: .utf8), before, "no rewrite when already in order")
    }

    func testDeepChainsAndSiblings() throws {
        for (folder, name) in [("~/a/b/c", "c"), ("~/z", "z"), ("~/a", "a"), ("~/a/b", "b"), ("~/a/b2", "b2")] {
            try GitConfig.addFolderRule(folder: folder, configPath: "~/.config/git-manager/\(name).gitconfig")
        }
        try GitConfig.sortFolderRules()
        let order = GitConfig.folderRules().map(\.folder)
        func pos(_ f: String) -> Int { order.firstIndex(of: f)! }
        XCTAssertLessThan(pos("~/a"), pos("~/a/b"))
        XCTAssertLessThan(pos("~/a/b"), pos("~/a/b/c"))
        XCTAssertLessThan(pos("~/a"), pos("~/a/b2"))
        XCTAssertEqual(Set(order), ["~/a/b/c", "~/z", "~/a", "~/a/b", "~/a/b2"], "no rule lost or duplicated")
        // Sorting again changes nothing.
        let once = try String(contentsOfFile: GitConfig.globalFile, encoding: .utf8)
        try GitConfig.sortFolderRules()
        XCTAssertEqual(try String(contentsOfFile: GitConfig.globalFile, encoding: .utf8), once)
    }

    /// A similar name is not a subfolder: ~/code-old is not inside ~/code.
    func testSimilarNamesAreNotNested() throws {
        try GitConfig.addFolderRule(folder: "~/code-old", configPath: "~/.config/git-manager/old.gitconfig")
        try GitConfig.addFolderRule(folder: "~/code", configPath: "~/.config/git-manager/work.gitconfig")
        try GitConfig.sortFolderRules()
        XCTAssertEqual(GitConfig.folderRules().map(\.folder), ["~/code-old", "~/code"])
    }

    /// Everything that isn't a folder rule keeps its place, and server rules stay ahead of folder rules.
    func testSortKeepsTheRestOfTheFile() throws {
        try GitConfig.setGlobal("user.email", "default@test.dev")
        let gitlabCfg = try folderConfig("gitlab", email: "me@gitlab.dev", key: "~/.ssh/id_gitlab")
        let personalCfg = try folderConfig("personal", email: personal.email, key: "~/.ssh/id_rsa_personal")
        let workCfg = try folderConfig("work", email: work.email, key: "~/.ssh/id_rsa")
        let text = """
        # My settings
        [user]
        \tname = Me
        \temail = default@test.dev

        [alias]
        \tst = status
        [includeIf "gitdir:~/code/personal/"]
        \tpath = \(personalCfg)

        # keep this comment
        [core]
        \teditor = vim
        [includeIf "gitdir:~/code/"]
        \tpath = \(workCfg)
        [includeIf "onbranch:main"]
        \tpath = ~/main.gitconfig

        """
        try text.write(toFile: GitConfig.globalFile, atomically: true, encoding: .utf8)
        try GitConfig.addHostRule(host: "gitlab.com", configPath: gitlabCfg)
        let before = try String(contentsOfFile: GitConfig.globalFile, encoding: .utf8)
        try GitConfig.sortFolderRules()

        let out = try String(contentsOfFile: GitConfig.globalFile, encoding: .utf8)
        XCTAssertTrue(Shell.git(["config", "--global", "--list"]).ok)
        XCTAssertEqual(GitConfig.folderRules().filter(\.isGitDirRule).map(\.folder), ["~/code", "~/code/personal"])
        let nonFolder = { (s: String) in s.components(separatedBy: "\n").filter { !$0.contains("gitdir:") && !$0.contains(".gitconfig") && !$0.isEmpty } }
        XCTAssertNotEqual(out, before, "the rules were reordered")
        XCTAssertEqual(nonFolder(out), nonFolder(before), "every other line kept, in the same order")
        XCTAssertEqual(out.components(separatedBy: "\n").sorted(), before.components(separatedBy: "\n").sorted(), "no line added or lost")
        for kept in ["# My settings", "st = status", "# keep this comment", "editor = vim", "onbranch:main", "hasconfig:remote.*.url:git@gitlab.com"] {
            XCTAssertTrue(out.contains(kept), kept)
        }
        XCTAssertTrue(out.hasSuffix("\n"))
        XCTAssertLessThan(out.range(of: "hasconfig")!.lowerBound, out.range(of: "gitdir:")!.lowerBound, "server rules before folder rules")
        XCTAssertLessThan(out.range(of: "# My settings")!.lowerBound, out.range(of: "[alias]")!.lowerBound)
        XCTAssertLessThan(out.range(of: "[alias]")!.lowerBound, out.range(of: "[core]")!.lowerBound)

        // Folders still beat servers, and the subfolder still beats its parent.
        let repo = makeRepo("~/code/personal/gl", localEmail: nil, commits: [])
        Shell.git(["remote", "add", "origin", "git@gitlab.com:me/gl.git"], cwd: repo)
        XCTAssertEqual(identity(repo).email, personal.email)
        let glRepo = makeRepo("~/elsewhere/gl", localEmail: nil, commits: [])
        Shell.git(["remote", "add", "origin", "git@gitlab.com:me/gl.git"], cwd: glRepo)
        XCTAssertEqual(identity(glRepo).email, "me@gitlab.dev")
    }

    /// Removing a folder re-sorts too, which also repairs a ~/.gitconfig put in the wrong order by hand.
    func testRemovingAFolderRepairsHandEditedOrder() throws {
        let personalCfg = try folderConfig("personal", email: personal.email, key: "~/.ssh/id_rsa_personal")
        let workCfg = try folderConfig("work", email: work.email, key: "~/.ssh/id_rsa")
        let hand = """
        [includeIf "gitdir:~/code/personal/"]
        \tpath = \(personalCfg)
        [includeIf "gitdir:~/code/"]
        \tpath = \(workCfg)
        [includeIf "gitdir:~/tmp/"]
        \tpath = ~/.config/git-manager/tmp.gitconfig
        """
        try hand.write(toFile: GitConfig.globalFile, atomically: true, encoding: .utf8)
        let repo = makeRepo("~/code/personal/r", localEmail: nil, commits: [])
        XCTAssertEqual(identity(repo).email, work.email, "precondition: hand-edited wrong order")

        let tmp = try XCTUnwrap(GitConfig.folderRules().first { $0.folder == "~/tmp" })
        try GitConfig.removeFolderRule(tmp)
        try GitConfig.sortFolderRules()
        XCTAssertEqual(identity(repo).email, personal.email)
        XCTAssertEqual(identity(repo).key, Shell.expand("~/.ssh/id_rsa_personal"))
        XCTAssertFalse(GitConfig.folderRules().contains { $0.folder == "~/tmp" })
    }

    /// Removing a rule leaves an empty section behind; adding that folder again reuses it in its old place.
    func testReAddedFolderInOldEmptySectionStillSorts() throws {
        let personalCfg = try folderConfig("personal", email: personal.email, key: "~/.ssh/id_rsa_personal")
        let workCfg = try folderConfig("work", email: work.email, key: "~/.ssh/id_rsa")
        try GitConfig.addFolderRule(folder: "~/code/personal", configPath: personalCfg)
        let rule = try XCTUnwrap(GitConfig.folderRules().first)
        try GitConfig.removeFolderRule(rule)
        try GitConfig.addFolderRule(folder: "~/code", configPath: workCfg)
        try GitConfig.addFolderRule(folder: "~/code/personal", configPath: personalCfg)   // lands in the old, earlier section
        try GitConfig.sortFolderRules()
        let repo = makeRepo("~/code/personal/r", localEmail: nil, commits: [])
        XCTAssertEqual(identity(repo).email, personal.email)
        XCTAssertTrue(Shell.git(["config", "--global", "--list"]).ok)
    }

    func testSortFollowsSymlinkedGitconfig() throws {
        let real = Shell.expand("~/dotfiles/gitconfig")
        try FileManager.default.createDirectory(atPath: Shell.expand("~/dotfiles"), withIntermediateDirectories: true)
        try "[includeIf \"gitdir:~/code/personal/\"]\n\tpath = ~/p\n[includeIf \"gitdir:~/code/\"]\n\tpath = ~/w\n"
            .write(toFile: real, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: GitConfig.globalFile, withDestinationPath: real)
        try GitConfig.sortFolderRules()
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: GitConfig.globalFile), "still a link")
        XCTAssertEqual(GitConfig.folderRules().map(\.folder), ["~/code", "~/code/personal"])
    }

    func testCaseAndIgnoreCaseRules() throws {
        let text = "[includeIf \"gitdir/i:~/Code/Personal/\"]\n\tpath = ~/p\n[includeIf \"gitdir:~/code/\"]\n\tpath = ~/w\n"
        let sorted = GitConfig.sortedFolderRules(in: text)
        XCTAssertLessThan(sorted.range(of: "gitdir:~/code/")!.lowerBound, sorted.range(of: "gitdir/i:~/Code/Personal/")!.lowerBound)
    }

    /// The app decides who owns a repo the same way Git does: the deepest folder wins.
    func testDeepestFolderOwnsTheRepo() {
        let work = UUID(), personal = UUID()
        let folders = [(Shell.expand("~/code"), work), (Shell.expand("~/code/personal"), personal)]
        XCTAssertEqual(AccountStore.deepestOwner(of: "~/code/personal/site", in: folders), personal)
        XCTAssertEqual(AccountStore.deepestOwner(of: "~/code/personal", in: folders), personal)
        XCTAssertEqual(AccountStore.deepestOwner(of: "~/code/api", in: folders), work)
        XCTAssertEqual(AccountStore.deepestOwner(of: "~/code/personalities/x", in: folders), work, "similar name isn't the subfolder")
        XCTAssertNil(AccountStore.deepestOwner(of: "~/elsewhere", in: folders))
        // Same answer whichever order the folders are listed in.
        XCTAssertEqual(AccountStore.deepestOwner(of: "~/code/personal/site", in: folders.reversed()), personal)
    }

    func testCommentsTravelWithTheirSection() {
        let text = "# top of file\n[includeIf \"gitdir:~/code/personal/\"]\n\tpath = ~/p\n\n# work rules\n[includeIf \"gitdir:~/code/\"]\n\tpath = ~/w\n"
        let sorted = GitConfig.sortedFolderRules(in: text)
        XCTAssertTrue(sorted.hasPrefix("# top of file\n"), sorted)
        XCTAssertTrue(sorted.contains("# work rules\n[includeIf \"gitdir:~/code/\"]"), sorted)
        XCTAssertLessThan(sorted.range(of: "gitdir:~/code/\"")!.lowerBound, sorted.range(of: "gitdir:~/code/personal/")!.lowerBound)
        XCTAssertEqual(sorted.components(separatedBy: "\n").sorted(), text.components(separatedBy: "\n").sorted())
    }

    /// Any order of nested and unrelated folders comes out with every parent before its subfolders,
    /// nothing lost, and a second pass changing nothing.
    func testRandomOrdersAlwaysSortCorrectly() {
        let folders = ["~/a", "~/a/b", "~/a/b/c", "~/a/b/c/d", "~/a/x", "~/ab", "~/z", "~/z/y", "~/A2"]
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let shuffled = folders.shuffled(using: &rng)
            let text = shuffled.map { "[includeIf \"gitdir:\($0)/\"]\n\tpath = ~/\($0.count).gitconfig\n" }.joined() + "[user]\n\temail = a@b.c\n"
            let sorted = GitConfig.sortedFolderRules(in: text)
            XCTAssertEqual(GitConfig.sortedFolderRules(in: sorted), sorted)
            XCTAssertEqual(sorted.components(separatedBy: "\n").sorted(), text.components(separatedBy: "\n").sorted())
            XCTAssertTrue(sorted.hasSuffix("[user]\n\temail = a@b.c\n"))
            let order = sorted.components(separatedBy: "\n").compactMap { line -> String? in
                guard let r = line.range(of: "gitdir:") else { return nil }
                return String(line[r.upperBound...].dropLast(3))   // drop `/"]`
            }
            for (i, f) in order.enumerated() {
                for g in order[(i + 1)...] {
                    XCTAssertFalse(f.lowercased().hasPrefix(g.lowercased() + "/"), "\(g) must come before \(f) in \(shuffled)")
                }
            }
        }
    }
}
