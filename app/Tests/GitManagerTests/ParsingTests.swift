import XCTest
@testable import GitManager

final class ParsingTests: XCTestCase {
    func testSSHTestParsing() {
        XCTAssertEqual(SSH.parseTest("Hi octo-cat! You've successfully authenticated, but GitHub does not provide shell access."),
                       .authenticated(username: "octo-cat"))
        XCTAssertEqual(SSH.parseTest("git@github.com: Permission denied (publickey)."), .denied)
        if case .failed = SSH.parseTest("ssh: connect to host github.com port 22: Operation timed out") {} else { XCTFail() }
    }

    func testSSHConfigParsing() {
        let hosts = SSH.parseConfig("""
        # personal
        Host github.com
          HostName github.com
          IdentityFile ~/.ssh/id_ed25519

        Host github-work
          HostName github.com
          IdentityFile "~/.ssh/id_work"
          IdentitiesOnly yes
        """)
        XCTAssertEqual(hosts.count, 2)
        XCTAssertEqual(hosts[1].aliases, ["github-work"])
        XCTAssertTrue(hosts[1].isGitHub)
        XCTAssertTrue(hosts[1].identityFiles[0].hasSuffix("/.ssh/id_work"))
    }

    func testSSHCommandKeyExtraction() {
        XCTAssertEqual(GitConfig.keyPath(fromSSHCommand: "ssh -i \"/Users/a/.ssh/my key\" -o IdentitiesOnly=yes"), "/Users/a/.ssh/my key")
        XCTAssertNil(GitConfig.keyPath(fromSSHCommand: "ssh -o IdentitiesOnly=yes"))
    }

    func testFolderRuleFolder() {
        XCTAssertEqual(FolderRule(condition: "gitdir:~/work/", path: "x").folder, "~/work")
        XCTAssertEqual(FolderRule(condition: "gitdir/i:~/Code/**", path: "x").folder, "~/Code")
    }

    func testAccountSlugAndInitials() {
        let a = Account(label: "Open Source", username: "octo", name: "", email: "")
        XCTAssertEqual(a.slug, "open-source")
        XCTAssertEqual(a.initials, "OS")
        XCTAssertEqual(Account(label: "Work", username: "w", name: "", email: "").initials, "W")
    }

    func testShellQuote() {
        XCTAssertEqual(RepoScanner.shellQuote("it's"), "'it'\\''s'")
    }
}
