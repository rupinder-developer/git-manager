import XCTest
@testable import GitManager

final class ProviderTests: XCTestCase {
    func testSSHGreetingsFromEveryService() {
        XCTAssertEqual(SSH.parseTest("Welcome to GitLab, @jane.doe!"), .authenticated(username: "jane.doe"))
        XCTAssertEqual(SSH.parseTest("Hi there, jane! You've successfully authenticated with the key named mac, but Forgejo does not provide shell access."),
                       .authenticated(username: "jane"))
        XCTAssertEqual(SSH.parseTest("authenticated via ssh key.\n\nYou can use git to connect to Bitbucket. Shell access is disabled."),
                       .authenticated(username: nil))
        XCTAssertEqual(SSH.detectKind("Welcome to GitLab, @x!"), .gitlab)
        XCTAssertEqual(SSH.detectKind("Hi there, x! … but Gitea does not provide shell access."), .gitea)
        XCTAssertEqual(SSH.detectKind("Hi x! You've successfully authenticated, but GitHub does not provide shell access."), .github)
    }

    func testKeyMatchesAccount() {
        let a = Account(label: "W", username: "Jane", name: "", email: "j@x.dev", provider: Provider(.bitbucket))
        XCTAssertTrue(a.keyMatches(.authenticated(username: nil)))
        XCTAssertTrue(a.keyMatches(.authenticated(username: "jane")))
        XCTAssertFalse(a.keyMatches(.authenticated(username: "bob")))
        XCTAssertFalse(a.keyMatches(.denied))
    }

    func testProviderHosts() {
        XCTAssertEqual(Provider(.gitlab, host: "https://git.acme.com/").host, "git.acme.com")
        XCTAssertEqual(Provider(.bitbucket, host: "example.com").host, "bitbucket.org", "Bitbucket Cloud only")
        XCTAssertEqual(Provider(.github, host: "ghe.acme.com").apiBase, "https://ghe.acme.com/api/v3")
        XCTAssertEqual(Provider(.github).apiBase, "https://api.github.com")
        XCTAssertEqual(Provider(.gitea).name, "Codeberg")
    }

    func testCloneURLParsing() {
        let gh = Provider(.github), gl = Provider(.gitlab), bb = Provider(.bitbucket)
        XCTAssertEqual(gh.sshCloneURL(from: "octo/hello"), "git@github.com:octo/hello.git")
        XCTAssertEqual(gh.sshCloneURL(from: "https://github.com/octo/hello/tree/main/src"), "git@github.com:octo/hello.git")
        XCTAssertEqual(gl.sshCloneURL(from: "https://gitlab.com/group/sub/proj/-/tree/main"), "git@gitlab.com:group/sub/proj.git")
        XCTAssertEqual(gl.sshCloneURL(from: "gitlab.com/group/proj.git"), "git@gitlab.com:group/proj.git")
        XCTAssertEqual(bb.sshCloneURL(from: "https://jane@bitbucket.org/team/app.git"), "git@bitbucket.org:team/app.git")
        XCTAssertEqual(gh.sshCloneURL(from: "git@github.com:a/b.git"), "git@github.com:a/b.git")
        XCTAssertNil(gh.sshCloneURL(from: "just-a-name"))
    }

    func testHostRuleHost() {
        for pattern in HostRule.patterns(for: "gitlab.com") {
            XCTAssertEqual(HostRule(pattern: pattern, path: "x").host, "gitlab.com", pattern)
        }
    }

    func testAccountsSavedBy1_0StillLoad() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","label":"Work","username":"jane","name":"Jane","email":"j@w.dev","colorIndex":1,"imported":true}"#
        let a = try JSONDecoder().decode(Account.self, from: Data(json.utf8))
        XCTAssertEqual(a.kind, .github)
        XCTAssertEqual(a.host, "github.com")
        XCTAssertEqual(a.keychainKey, "jane", "1.0 tokens are still found")
        var gl = a
        gl.provider = Provider(.gitlab)
        XCTAssertEqual(gl.keychainKey, "gitlab.com/jane")
        let round = try JSONDecoder().decode(Account.self, from: JSONEncoder().encode(gl))
        XCTAssertEqual(round.kind, .gitlab)
    }
}
