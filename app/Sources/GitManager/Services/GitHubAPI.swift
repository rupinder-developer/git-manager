import Foundation

struct GitHubUser: Decodable {
    let id: Int
    let login: String
    let name: String?
    let email: String?

    var noreplyEmail: String { "\(id)+\(login)@users.noreply.github.com" }
}

struct GitHubEmail: Decodable, Hashable {
    let email: String
    let primary: Bool
    let verified: Bool
}

struct GitHubRepo: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let fullName: String
    let isPrivate: Bool
    let language: String?
    let updatedAt: Date?
    let sshUrl: String
    let owner: Owner

    struct Owner: Decodable, Hashable { let login: String }

    enum CodingKeys: String, CodingKey {
        case id, name, language, owner
        case fullName = "full_name"
        case isPrivate = "private"
        case updatedAt = "pushed_at"
        case sshUrl = "ssh_url"
    }
}

struct DeviceCode: Decodable {
    let deviceCode: String
    let userCode: String
    let verificationUri: String
    let interval: Int
    let expiresIn: Int

    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code", userCode = "user_code", verificationUri = "verification_uri"
        case interval, expiresIn = "expires_in"
    }
}

/// Talks to the GitHub REST API directly with URLSession: no `gh` required.
enum GitHubAPI {
    static let scopes = ["repo", "read:org", "admin:public_key", "user:email"]

    /// The OAuth App client ID for browser sign-in (device flow). Set `GitHubClientID` in Info.plist to enable it.
    static var clientID: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "GitHubClientID") as? String
        return value?.isEmpty == false ? value : nil
    }

    /// A github.com page that creates a classic token with exactly the scopes the app needs.
    static var newTokenURL: URL {
        var c = URLComponents(string: "https://github.com/settings/tokens/new")!
        c.queryItems = [
            URLQueryItem(name: "scopes", value: scopes.joined(separator: ",")),
            URLQueryItem(name: "description", value: "Git Manager (\(Host.current().localizedName ?? "Mac"))"),
        ]
        return c.url!
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private static func request(_ path: String, token: String?, method: String = "GET", body: [String: Any]? = nil) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: URL(string: path.hasPrefix("http") ? path : "https://api.github.com" + path)!)
        req.httpMethod = method
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("GitManager-macOS", forHTTPHeaderField: "User-Agent")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        req.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw AppError.message("No response from GitHub.") }
        return (data, http)
    }

    private static func check(_ data: Data, _ http: HTTPURLResponse) throws {
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            if http.statusCode == 401 { throw AppError.message("GitHub didn't accept this token. It may be expired or revoked.") }
            throw AppError.message("GitHub returned \(http.statusCode)\(message.map { ": \($0)" } ?? "").")
        }
    }

    static func user(token: String) async throws -> GitHubUser {
        let (data, http) = try await request("/user", token: token)
        try check(data, http)
        return try decoder.decode(GitHubUser.self, from: data)
    }

    /// Public profile, no token needed.
    static func publicUser(_ login: String) async throws -> GitHubUser {
        let (data, http) = try await request("/users/\(login)", token: nil)
        try check(data, http)
        return try decoder.decode(GitHubUser.self, from: data)
    }

    static func emails(token: String) async -> [GitHubEmail] {
        guard let (data, http) = try? await request("/user/emails", token: token),
              (200..<300).contains(http.statusCode) else { return [] }
        return (try? decoder.decode([GitHubEmail].self, from: data)) ?? []
    }

    static func scopes(token: String) async -> [String] {
        guard let (_, http) = try? await request("/user", token: token) else { return [] }
        let header = http.value(forHTTPHeaderField: "X-OAuth-Scopes") ?? ""
        return header.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func repos(token: String) async throws -> [GitHubRepo] {
        var all: [GitHubRepo] = []
        for page in 1...5 {
            let (data, http) = try await request(
                "/user/repos?per_page=100&sort=pushed&affiliation=owner,collaborator,organization_member&page=\(page)",
                token: token)
            try check(data, http)
            let batch = try decoder.decode([GitHubRepo].self, from: data)
            all += batch
            if batch.count < 100 { break }
        }
        return all
    }

    static func uploadKey(token: String, title: String, publicKey: String) async throws {
        let (data, http) = try await request("/user/keys", token: token, method: "POST",
                                             body: ["title": title, "key": publicKey])
        if http.statusCode == 422,
           String(decoding: data, as: UTF8.self).contains("already in use") {
            return // already uploaded
        }
        if http.statusCode == 404 || http.statusCode == 403 {
            throw AppError.message("This token can't add SSH keys. It needs the admin:public_key permission.")
        }
        try check(data, http)
    }

    // MARK: Device flow (browser sign-in)

    static func startDeviceFlow(clientID: String) async throws -> DeviceCode {
        let (data, http) = try await form("https://github.com/login/device/code",
                                          ["client_id": clientID, "scope": scopes.joined(separator: " ")])
        try check(data, http)
        return try decoder.decode(DeviceCode.self, from: data)
    }

    /// Polls until the user approves the code in the browser; returns the access token.
    static func pollDeviceFlow(clientID: String, code: DeviceCode) async throws -> String {
        var interval = max(code.interval, 5)
        let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
            let (data, _) = try await form("https://github.com/login/oauth/access_token", [
                "client_id": clientID,
                "device_code": code.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ])
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if let token = json["access_token"] as? String { return token }
            switch json["error"] as? String {
            case "authorization_pending": continue
            case "slow_down": interval += 5
            case "access_denied": throw AppError.message("Sign-in was cancelled on GitHub.")
            case "expired_token": throw AppError.message("The code expired. Please try again.")
            case let other?: throw AppError.message("GitHub sign-in failed (\(other)).")
            case nil: continue
            }
        }
        throw AppError.message("The code expired. Please try again.")
    }

    private static func form(_ url: String, _ fields: [String: String]) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = c.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        return (data, response as! HTTPURLResponse)
    }

    // MARK: GitHub CLI import (optional; only if the user already has `gh`)

    static var ghPath: String? { Shell.which("gh") }

    /// Logins the GitHub CLI is signed in to on github.com.
    static func ghAccounts() -> [String] {
        guard let gh = ghPath else { return [] }
        let r = Shell.run(gh, ["auth", "status", "--hostname", "github.com"], timeout: 15)
        let text = r.stdout + r.stderr
        var logins: [String] = []
        for line in text.split(separator: "\n") {
            guard let range = line.range(of: #"account ([A-Za-z0-9-]+)"#, options: .regularExpression) else { continue }
            let login = String(line[range].dropFirst("account ".count))
            if !logins.contains(login) { logins.append(login) }
        }
        return logins
    }

    static func ghToken(for login: String) -> String? {
        guard let gh = ghPath else { return nil }
        let r = Shell.run(gh, ["auth", "token", "--hostname", "github.com", "--user", login], timeout: 15)
        return r.ok && !r.out.isEmpty ? r.out : nil
    }
}
