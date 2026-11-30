import XCTest
@testable import GitManager

final class UpdaterTests: XCTestCase {
    func testVersionOrdering() {
        XCTAssertTrue(AppVersion.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(AppVersion.isNewer("v1.10.0", than: "1.9.9"))
        XCTAssertTrue(AppVersion.isNewer("2", than: "1.99"))
        XCTAssertFalse(AppVersion.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(AppVersion.isNewer("1.0.0", than: "1.0.1"))
    }

    func testParsesGitHubRelease() throws {
        let json = """
        {"tag_name": "v1.2.0", "body": "Fixes", "html_url": "https://github.com/rupinder-developer/git-manager/releases/tag/v1.2.0",
         "assets": [
           {"name": "GitManager.dmg", "browser_download_url": "https://example.com/GitManager.dmg"},
           {"name": "GitManager-1.2.0.zip", "browser_download_url": "https://example.com/GitManager-1.2.0.zip"}
         ]}
        """
        let release = try Updater.parseRelease(Data(json.utf8))
        XCTAssertEqual(release.version, "1.2.0")
        XCTAssertEqual(release.zipURL.lastPathComponent, "GitManager-1.2.0.zip")
        XCTAssertEqual(release.notes, "Fixes")
    }

    func testReleaseWithoutZipIsRejected() {
        let json = #"{"tag_name": "v1.2.0", "html_url": "https://x.y", "assets": []}"#
        XCTAssertThrowsError(try Updater.parseRelease(Data(json.utf8)))
    }

    func testUnsignedAppIsRejected() throws {
        // An ad-hoc signed bundle must never pass, whatever team we claim.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = dir.appendingPathComponent("Fake.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent("Fake").path)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertThrowsError(try Updater.verify(dir.appendingPathComponent("Fake.app"), teamID: "5945K5HJH8", expectedVersion: "1.0.0"))
    }
}
