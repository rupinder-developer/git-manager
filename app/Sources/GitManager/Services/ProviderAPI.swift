import Foundation

/// The signed-in user, normalised across services.
struct RemoteUser: Hashable {
    var login: String
    var name: String?
    var emails: [String]          // best first; may be empty
    var avatarURL: String?
}

/// A repository you can clone, normalised across services.
struct RemoteRepo: Identifiable, Hashable {
    var id: String
    var name: String
    var fullName: String          // owner/repo, or group/subgroup/repo
    var isPrivate: Bool
    var language: String?
    var sshURL: String

    var owner: String {
        let parts = fullName.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : fullName
    }
}

/// Talks to GitHub, GitLab, Bitbucket and Gitea/Forgejo with URLSession. No CLI tools needed.
///
/// Tokens are stored as-is, except Bitbucket's, which are stored as "email:token" (Basic auth).
enum ProviderAPI {
    // MARK: Requests

    private typealias JSON = [String: Any]

    private static func authorization(_ p: Provider, _ token: String) -> String {
        switch p.kind {
        case .github, .gitlab: return "Bearer \(token)"
        case .gitea: return "token \(token)"
        case .bitbucket:
            if token.contains(":") { return "Basic " + Data(token.utf8).base64EncodedString() }
            return "Bearer \(token)"
        }
    }

    private static func request(_ p: Provider, _ path: String, token: String?,
                                method: String = "GET", body: JSON? = nil) async throws -> (Data, HTTPURLResponse) {
        let urlString = path.hasPrefix("http") ? path : p.apiBase + path
        guard let url = URL(string: urlString) else { throw AppError.message("Invalid server address: \(p.host)") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if p.kind == .github {
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        }
        req.setValue("GitManager-macOS", forHTTPHeaderField: "User-Agent")
        if let token { req.setValue(authorization(p, token), forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        req.timeoutInterval = 20
        let response: URLResponse
        let data: Data
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw AppError.message("Couldn't reach \(p.host): \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else { throw AppError.message("No response from \(p.name).") }
        return (data, http)
    }

    private static func check(_ p: Provider, _ data: Data, _ http: HTTPURLResponse) throws {
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 {
                throw AppError.message("\(p.name) didn't accept this token. It may be wrong, expired or revoked.")
            }
            let json = try? JSONSerialization.jsonObject(with: data) as? JSON
            let message = (json?["message"] as? String)
                ?? ((json?["error"] as? JSON)?["message"] as? String)
                ?? (json?["error"] as? String)
            // Bitbucket answers wrong credentials with an empty 503 instead of a 401.
            if p.kind == .bitbucket, http.statusCode == 503, (message ?? "").isEmpty {
                throw AppError.message("Bitbucket didn't accept this email and token (or Bitbucket is down). Check that the token has Bitbucket scopes.")
            }
            let detail = message.flatMap { $0.isEmpty ? nil : ": \($0)" } ?? ""
            throw AppError.message("\(p.name) returned an error (\(http.statusCode))\(detail).")
        }
    }

    private static func get(_ p: Provider, _ path: String, token: String?) async throws -> Any {
        let (data, http) = try await request(p, path, token: token)
        try check(p, data, http)
        return try JSONSerialization.jsonObject(with: data)
    }

    // MARK: User

    static func user(_ p: Provider, token: String) async throws -> RemoteUser {
        guard let u = try await get(p, "/user", token: token) as? JSON else {
            throw AppError.message("Unexpected answer from \(p.name).")
        }
        switch p.kind {
        case .github:
            let id = u["id"] as? Int ?? 0, login = u["login"] as? String ?? ""
            var emails = await list(p, "/user/emails", token: token).compactMap { e -> (String, Bool)? in
                guard let email = e["email"] as? String, e["verified"] as? Bool == true else { return nil }
                return (email, e["primary"] as? Bool == true)
            }.sorted { $0.1 && !$1.1 }.map(\.0)
            if let e = u["email"] as? String, !emails.contains(e) { emails.insert(e, at: 0) }
            if p.isPublicDefault { emails.append("\(id)+\(login)@users.noreply.github.com") }
            return RemoteUser(login: login, name: u["name"] as? String, emails: emails, avatarURL: u["avatar_url"] as? String)

        case .gitlab:
            let id = u["id"] as? Int ?? 0, login = u["username"] as? String ?? ""
            var emails: [String] = []
            for key in ["commit_email", "email", "public_email"] {
                if let e = u[key] as? String, e.contains("@"), !emails.contains(e) { emails.append(e) }
            }
            for e in await list(p, "/user/emails", token: token) {
                if let email = e["email"] as? String, !(e["confirmed_at"] is NSNull), !emails.contains(email) { emails.append(email) }
            }
            if p.isPublicDefault { emails.append("\(id)-\(login)@users.noreply.gitlab.com") }
            return RemoteUser(login: login, name: u["name"] as? String, emails: emails, avatarURL: u["avatar_url"] as? String)

        case .bitbucket:
            let login = (u["username"] as? String) ?? (u["nickname"] as? String) ?? ""
            let values = (try? await get(p, "/user/emails", token: token) as? JSON)?["values"] as? [JSON] ?? []
            let emails = values.compactMap { e -> (String, Bool)? in
                guard let email = e["email"] as? String, e["is_confirmed"] as? Bool != false else { return nil }
                return (email, e["is_primary"] as? Bool == true)
            }.sorted { $0.1 && !$1.1 }.map(\.0)
            let avatar = ((u["links"] as? JSON)?["avatar"] as? JSON)?["href"] as? String
            return RemoteUser(login: login, name: u["display_name"] as? String, emails: emails, avatarURL: avatar)

        case .gitea:
            let login = u["login"] as? String ?? ""
            var emails = await list(p, "/user/emails", token: token).compactMap { e -> (String, Bool)? in
                guard let email = e["email"] as? String, e["verified"] as? Bool != false else { return nil }
                return (email, e["primary"] as? Bool == true)
            }.sorted { $0.1 && !$1.1 }.map(\.0)
            if let e = u["email"] as? String, e.contains("@"), !emails.contains(e) { emails.insert(e, at: 0) }
            let fullName = (u["full_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return RemoteUser(login: login, name: fullName, emails: emails, avatarURL: u["avatar_url"] as? String)
        }
    }

    private static func list(_ p: Provider, _ path: String, token: String) async -> [JSON] {
        (try? await get(p, path, token: token)) as? [JSON] ?? []
    }

    /// Public profile without a token: name, public email and avatar, when the service shares them.
    static func publicUser(_ p: Provider, login: String) async -> RemoteUser? {
        let escaped = login.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? login
        switch p.kind {
        case .github:
            guard let u = try? await get(p, "/users/\(escaped)", token: nil) as? JSON else { return nil }
            let id = u["id"] as? Int ?? 0
            var emails = [u["email"] as? String].compactMap { $0 }
            if p.isPublicDefault { emails.append("\(id)+\(login)@users.noreply.github.com") }
            return RemoteUser(login: login, name: u["name"] as? String, emails: emails, avatarURL: u["avatar_url"] as? String)
        case .gitlab:
            guard let arr = try? await get(p, "/users?username=\(escaped)", token: nil) as? [JSON], let u = arr.first else { return nil }
            let id = u["id"] as? Int ?? 0
            var emails = [u["public_email"] as? String].compactMap { $0 }.filter { $0.contains("@") }
            if p.isPublicDefault { emails.append("\(id)-\(login)@users.noreply.gitlab.com") }
            return RemoteUser(login: login, name: u["name"] as? String, emails: emails, avatarURL: u["avatar_url"] as? String)
        case .gitea:
            guard let u = try? await get(p, "/users/\(escaped)", token: nil) as? JSON else { return nil }
            let fullName = (u["full_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return RemoteUser(login: login, name: fullName, emails: [], avatarURL: u["avatar_url"] as? String)
        case .bitbucket:
            return nil
        }
    }

    // MARK: Repositories

    static func repos(_ p: Provider, token: String) async throws -> [RemoteRepo] {
        var all: [RemoteRepo] = []
        switch p.kind {
        case .github:
            for page in 1...5 {
                let batch = try await get(p, "/user/repos?per_page=100&sort=pushed&affiliation=owner,collaborator,organization_member&page=\(page)", token: token) as? [JSON] ?? []
                all += batch.compactMap { r in
                    guard let ssh = r["ssh_url"] as? String, let full = r["full_name"] as? String else { return nil }
                    return RemoteRepo(id: "\(r["id"] ?? full)", name: r["name"] as? String ?? full, fullName: full,
                                      isPrivate: r["private"] as? Bool ?? false, language: r["language"] as? String, sshURL: ssh)
                }
                if batch.count < 100 { break }
            }
        case .gitlab:
            for page in 1...5 {
                let batch = try await get(p, "/projects?membership=true&order_by=last_activity_at&per_page=100&page=\(page)", token: token) as? [JSON] ?? []
                all += batch.compactMap { r in
                    guard let ssh = r["ssh_url_to_repo"] as? String, let full = r["path_with_namespace"] as? String else { return nil }
                    return RemoteRepo(id: "\(r["id"] ?? full)", name: r["name"] as? String ?? full, fullName: full,
                                      isPrivate: (r["visibility"] as? String ?? "private") != "public", language: nil, sshURL: ssh)
                }
                if batch.count < 100 { break }
            }
        case .bitbucket:
            var next: String? = "/repositories?role=member&pagelen=100&sort=-updated_on"
            var pages = 0
            while let path = next, pages < 5 {
                let page = try await get(p, path, token: token) as? JSON ?? [:]
                for r in page["values"] as? [JSON] ?? [] {
                    let clones = (r["links"] as? JSON)?["clone"] as? [JSON] ?? []
                    guard let full = r["full_name"] as? String else { continue }
                    let ssh = clones.first(where: { $0["name"] as? String == "ssh" })?["href"] as? String
                        ?? "git@bitbucket.org:\(full).git"
                    all.append(RemoteRepo(id: r["uuid"] as? String ?? full, name: r["name"] as? String ?? full, fullName: full,
                                          isPrivate: r["is_private"] as? Bool ?? true,
                                          language: (r["language"] as? String).flatMap { $0.isEmpty ? nil : $0.capitalized }, sshURL: ssh))
                }
                next = page["next"] as? String
                pages += 1
            }
        case .gitea:
            for page in 1...10 {
                let batch = try await get(p, "/user/repos?limit=50&page=\(page)", token: token) as? [JSON] ?? []
                all += batch.compactMap { r in
                    guard let ssh = r["ssh_url"] as? String, let full = r["full_name"] as? String else { return nil }
                    return RemoteRepo(id: "\(r["id"] ?? full)", name: r["name"] as? String ?? full, fullName: full,
                                      isPrivate: r["private"] as? Bool ?? false,
                                      language: (r["language"] as? String).flatMap { $0.isEmpty ? nil : $0 }, sshURL: ssh)
                }
                if batch.count < 50 { break }
            }
        }
        return all
    }

    // MARK: SSH keys

    static func uploadKey(_ p: Provider, token: String, title: String, publicKey: String) async throws {
        let path: String
        var body: JSON = ["key": publicKey]
        switch p.kind {
        case .github, .gitlab, .gitea:
            path = "/user/keys"
            body["title"] = title
        case .bitbucket:
            guard let me = try await get(p, "/user", token: token) as? JSON, let uuid = me["uuid"] as? String else {
                throw AppError.message("Couldn't read your Bitbucket account.")
            }
            path = "/users/\(uuid.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-"))) ?? uuid)/ssh-keys"
            body["label"] = title
        }
        let (data, http) = try await request(p, path, token: token, method: "POST", body: body)
        let text = String(decoding: data, as: UTF8.self).lowercased()
        if (http.statusCode == 400 || http.statusCode == 422),
           text.contains("already") || text.contains("taken") || text.contains("been used") {
            return // the key is already on the account
        }
        if http.statusCode == 403 || http.statusCode == 404 || (p.kind == .bitbucket && http.statusCode == 401) {
            let needs: String
            switch p.kind {
            case .github: needs = "the admin:public_key permission"
            case .gitlab: needs = "the api scope"
            case .bitbucket: needs = "the write:ssh-key scope"
            case .gitea: needs = "write access to user settings"
            }
            throw AppError.message("This token can't add SSH keys. It needs \(needs).")
        }
        try check(p, data, http)
    }

    // MARK: GitHub CLI import (optional; only if the user already has `gh`)

    static var ghPath: String? { Shell.which("gh") }

    /// Logins the GitHub CLI is signed in to on `host`.
    static func ghAccounts(host: String) -> [String] {
        guard let gh = ghPath else { return [] }
        let r = Shell.run(gh, ["auth", "status", "--hostname", host], timeout: 15)
        var logins: [String] = []
        for line in (r.stdout + r.stderr).split(separator: "\n") {
            guard let range = line.range(of: #"account ([A-Za-z0-9-]+)"#, options: .regularExpression) else { continue }
            let login = String(line[range].dropFirst("account ".count))
            if !logins.contains(login) { logins.append(login) }
        }
        return logins
    }

    static func ghToken(host: String, login: String) -> String? {
        guard let gh = ghPath else { return nil }
        let r = Shell.run(gh, ["auth", "token", "--hostname", host, "--user", login], timeout: 15)
        return r.ok && !r.out.isEmpty ? r.out : nil
    }
}
