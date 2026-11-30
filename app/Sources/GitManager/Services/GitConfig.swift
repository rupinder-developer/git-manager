import Foundation

/// An `[includeIf "gitdir:…"]` rule in the global Git config: repos under `folder` load `path`.
struct FolderRule: Hashable {
    var condition: String   // e.g. "gitdir:~/work/"
    var path: String        // config file it includes, as written in ~/.gitconfig

    /// The folder this rule covers, e.g. "~/work".
    var folder: String {
        var value = condition
        for prefix in ["gitdir/i:", "gitdir:"] where value.hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
        }
        while value.hasSuffix("/") || value.hasSuffix("*") { value.removeLast() }
        return value
    }

    var isGitDirRule: Bool { condition.hasPrefix("gitdir") }
}

/// Reads and writes Git configuration through the `git config` command, so formatting and comments are preserved.
enum GitConfig {
    static var globalFile: String { Shell.home + "/.gitconfig" }

    /// Folder where the app keeps its own per-account config files and backups.
    static var appConfigDir: String { Shell.home + "/.config/git-manager" }
    static var backupDir: String { appConfigDir + "/backups" }

    // MARK: Global

    static func global(_ key: String) -> String? {
        let r = Shell.git(["config", "--global", "--get", key])
        return r.ok && !r.out.isEmpty ? r.out : nil
    }

    static func setGlobal(_ key: String, _ value: String) throws {
        let r = Shell.git(["config", "--global", key, value])
        guard r.ok else { throw AppError.command("git config \(key)", r.err) }
    }

    static func unsetGlobal(_ key: String) {
        Shell.git(["config", "--global", "--unset-all", key])
    }

    static func folderRules() -> [FolderRule] {
        let r = Shell.git(["config", "--global", "--get-regexp", #"^includeif\..*\.path$"#])
        guard r.ok else { return [] }
        return r.out.split(separator: "\n").map(String.init).compactMap { (line: String) -> FolderRule? in
            guard let space = line.firstIndex(of: " ") else { return nil }
            let key = String(line[..<space])          // includeif.gitdir:~/work/.path
            let value = String(line[line.index(after: space)...])
            guard key.hasPrefix("includeif."), key.hasSuffix(".path") else { return nil }
            let condition = String(key.dropFirst("includeif.".count).dropLast(".path".count))
            return FolderRule(condition: condition, path: value)
        }
    }

    static func addFolderRule(folder: String, configPath: String) throws {
        let condition = "gitdir:" + Shell.abbreviate(Shell.expand(folder)) + "/"
        let r = Shell.git(["config", "--global", "--add", "includeIf.\(condition).path", Shell.abbreviate(configPath)])
        guard r.ok else { throw AppError.command("git config includeIf", r.err) }
    }

    static func removeFolderRule(_ rule: FolderRule) throws {
        let r = Shell.git(["config", "--global", "--unset-all", "includeIf.\(rule.condition).path"])
        guard r.ok || r.status == 5 else { throw AppError.command("git config --unset includeIf", r.err) }
    }

    // MARK: Other files

    static func file(_ path: String, _ key: String) -> String? {
        let r = Shell.git(["config", "--file", Shell.expand(path), "--get", key])
        return r.ok && !r.out.isEmpty ? r.out : nil
    }

    static func setFile(_ path: String, _ key: String, _ value: String) throws {
        let r = Shell.git(["config", "--file", Shell.expand(path), key, value])
        guard r.ok else { throw AppError.command("git config --file", r.err) }
    }

    static func unsetFile(_ path: String, _ key: String) {
        Shell.git(["config", "--file", Shell.expand(path), "--unset-all", key])
    }

    // MARK: Repositories

    static func repo(_ repo: String, _ key: String, local: Bool = false) -> String? {
        var args = ["config"]
        if local { args.append("--local") }
        args += ["--get", key]
        let r = Shell.git(args, cwd: repo)
        return r.ok && !r.out.isEmpty ? r.out : nil
    }

    // MARK: SSH command helpers

    /// `ssh -i "<key>" -o IdentitiesOnly=yes`: makes Git use exactly this key.
    static func sshCommand(forKey key: String) -> String {
        "ssh -i \"\(Shell.expand(key))\" -o IdentitiesOnly=yes"
    }

    /// Pulls the key path out of a `core.sshCommand` value, if it has `-i <key>`.
    static func keyPath(fromSSHCommand command: String?) -> String? {
        guard let command else { return nil }
        let tokens = tokenize(command)
        guard let i = tokens.firstIndex(of: "-i"), i + 1 < tokens.count else { return nil }
        return Shell.expand(tokens[i + 1])
    }

    static func tokenize(_ command: String) -> [String] {
        var tokens: [String] = [], current = "", quote: Character? = nil
        for ch in command {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == " " || ch == "\t" {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    // MARK: Backups

    /// Copies ~/.gitconfig (and any other files about to change) into the backups folder.
    @discardableResult
    static func backup(_ paths: [String] = [globalFile]) -> String? {
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = backupDir + "/" + stamp
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var saved = false
        for path in paths {
            let full = Shell.expand(path)
            guard fm.fileExists(atPath: full) else { continue }
            let name = (full as NSString).lastPathComponent
            try? fm.copyItem(atPath: full, toPath: dir + "/" + name)
            saved = true
        }
        return saved ? dir : nil
    }
}
