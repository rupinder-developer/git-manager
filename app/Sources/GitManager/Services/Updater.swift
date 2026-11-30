import AppKit
import Foundation
import Security

/// A published version of Git Manager on GitHub Releases.
struct AppRelease: Equatable {
    let version: String
    let notes: String
    let zipURL: URL
    let pageURL: URL
}

enum AppVersion {
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// "1.10.0" > "1.9.2"; missing parts count as 0, a leading "v" is ignored.
    static func isNewer(_ candidate: String, than installed: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                .split(separator: ".")
                .map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(candidate), b = parts(installed)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

/// Git Manager's own updater. No third-party code: it asks GitHub for the latest release, downloads the
/// signed zip that `scripts/release.sh --publish` uploads, checks the new app is signed by the same
/// developer (Developer ID team) as the running one, swaps it in place and relaunches.
@MainActor @Observable
final class Updater {
    static let shared = Updater()

    nonisolated static let repo = "rupinder-developer/git-manager"
    nonisolated static let bundleID = "app.gitmanager.mac"
    private static let checkInterval: TimeInterval = 24 * 60 * 60

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(AppRelease)
        case downloading(AppRelease)
        /// Downloaded and verified; waiting for a quiet moment (no open windows) or a click.
        case ready(AppRelease)
        case installing(AppRelease)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date? = {
        let t = UserDefaults.standard.double(forKey: Prefs.lastUpdateCheck)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }()

    /// Team ID of the running app's Developer ID signature; nil for local (ad-hoc) builds.
    let teamID: String? = Updater.ownTeamID()
    var isSupported: Bool { teamID != nil }

    var pendingRelease: AppRelease? {
        switch state {
        case .available(let r), .downloading(let r), .ready(let r), .installing(let r): r
        default: nil
        }
    }

    private var downloadedApp: URL?
    private var timer: Timer?

    private init() {}

    // MARK: Schedule

    /// Starts the background routine: checks once a day, and (if allowed) downloads and installs quietly.
    func start() {
        guard isSupported else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { _ in
            Task { @MainActor in Updater.shared.tick() }
        }
    }

    private func tick() {
        switch state {
        case .ready:
            installIfQuiet()
        case .checking, .downloading, .installing:
            break
        default:
            guard Prefs.bool(Prefs.autoCheckUpdates) else { return }
            if let last = lastChecked, Date().timeIntervalSince(last) < Self.checkInterval { return }
            Task { await check(automatic: true) }
        }
    }

    // MARK: Check

    func check(automatic: Bool = false) async {
        guard isSupported else {
            state = .failed("Updates work only in the released app, not in a local build.")
            return
        }
        if case .checking = state { return }
        state = .checking
        do {
            let release = try await Self.fetchLatest()
            lastChecked = Date()
            UserDefaults.standard.set(lastChecked!.timeIntervalSince1970, forKey: Prefs.lastUpdateCheck)
            guard AppVersion.isNewer(release.version, than: AppVersion.current) else {
                state = .upToDate
                return
            }
            state = .available(release)
            if automatic && Prefs.bool(Prefs.autoInstallUpdates) {
                await download(release)
                installIfQuiet()
            }
        } catch {
            // A failed background check stays quiet; the next one runs in an hour.
            state = automatic ? .idle : .failed(error.localizedDescription)
            if automatic { lastChecked = nil }
        }
    }

    private static func fetchLatest() async throws -> AppRelease {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("GitManager/\(AppVersion.current)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw UpdateError("GitHub didn't answer. Try again later.")
        }
        return try parseRelease(data)
    }

    /// Reads GitHub's "latest release" JSON. Expects the `GitManager-<version>.zip` asset from release.sh.
    nonisolated static func parseRelease(_ data: Data) throws -> AppRelease {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        struct Payload: Decodable { let tag_name: String; let body: String?; let html_url: URL; let assets: [Asset] }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let version = payload.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard let zip = payload.assets.first(where: { $0.name == "GitManager-\(version).zip" })
                ?? payload.assets.first(where: { $0.name.hasPrefix("GitManager") && $0.name.hasSuffix(".zip") })
        else { throw UpdateError("The latest release has no app to download.") }
        return AppRelease(version: version, notes: payload.body ?? "", zipURL: zip.browser_download_url, pageURL: payload.html_url)
    }

    // MARK: Download

    func download(_ release: AppRelease) async {
        state = .downloading(release)
        do {
            let target = Bundle.main.bundleURL
            // A scratch folder on the same disk as the app, so the final swap is a quick rename.
            let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                   appropriateFor: target, create: true)
            let (tmpZip, response) = try await URLSession.shared.download(from: release.zipURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The download failed.") }
            let zip = work.appendingPathComponent("update.zip")
            try FileManager.default.moveItem(at: tmpZip, to: zip)

            let unzip = Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path], timeout: 120)
            guard unzip.ok else { throw UpdateError("Couldn't unpack the update.") }
            try? FileManager.default.removeItem(at: zip)
            let items = try FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)
            guard let app = items.first(where: { $0.pathExtension == "app" }) else {
                throw UpdateError("The download doesn't contain the app.")
            }
            try Self.verify(app, teamID: teamID ?? "", expectedVersion: release.version)
            downloadedApp = app
            state = .ready(release)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// The new app must carry a valid Apple-issued Developer ID signature from our team, our bundle ID,
    /// and the version the release says it is.
    nonisolated static func verify(_ app: URL, teamID: String, expectedVersion: String) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw UpdateError("The update isn't a valid app.")
        }
        let text = """
        anchor apple generic and identifier "\(bundleID)" \
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
        and certificate leaf[subject.OU] = "\(teamID)"
        """
        var requirement: SecRequirement?
        guard !teamID.isEmpty,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess
        else { throw UpdateError("Couldn't check the update's signature.") }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw UpdateError("The update isn't signed by Git Manager's developer, so it wasn't installed.")
        }
        let version = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard version == expectedVersion else { throw UpdateError("The update's version doesn't match the release.") }
    }

    private nonisolated static func ownTeamID() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: Install

    /// Installs a downloaded update now if nothing is open (so nobody loses a half-typed form).
    private func installIfQuiet() {
        guard case .ready = state, Prefs.bool(Prefs.autoInstallUpdates) else { return }
        let busy = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
        if !busy { installAndRelaunch() }
    }

    /// Downloads (if needed), swaps the app on disk and relaunches. Used by the "Install" buttons.
    func installNow() async {
        if case .available(let release) = state { await download(release) }
        installAndRelaunch()
    }

    private func installAndRelaunch() {
        guard case .ready(let release) = state, let newApp = downloadedApp else { return }
        let target = Bundle.main.bundleURL
        do {
            if target.path.contains("/AppTranslocation/") {
                throw UpdateError("Move Git Manager to your Applications folder first, then try again.")
            }
            guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
                throw UpdateError("Git Manager can't replace itself in \(target.deletingLastPathComponent().path). Download the update from GitHub instead.")
            }
            state = .installing(release)
            _ = try FileManager.default.replaceItemAt(target, withItemAt: newApp)
            downloadedApp = nil
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        // Open the new copy once this process has gone.
        let pid = ProcessInfo.processInfo.processIdentifier
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
                              "sh", String(pid), target.path]
        try? relaunch.run()
        AppDelegate.quitForReal()
    }
}

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
