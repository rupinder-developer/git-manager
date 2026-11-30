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

/// An `[includeIf "hasconfig:remote.*.url:…"]` rule: repos whose remote is on `host` load `path`.
/// Git Manager writes one per pattern (SSH, ssh://, https) so every way of cloning is covered.
struct HostRule: Hashable {
    var pattern: String     // e.g. "git@gitlab.com:*/**"
    var path: String

    static let prefix = "hasconfig:remote.*.url:"

    var condition: String { HostRule.prefix + pattern }

    /// The server this pattern matches, e.g. "gitlab.com".
    var host: String? {
        var p = pattern.lowercased()
        for scheme in ["ssh://", "https://", "http://"] where p.hasPrefix(scheme) { p = String(p.dropFirst(scheme.count)) }
        if let at = p.firstIndex(of: "@") { p = String(p[p.index(after: at)...]) }
        let end = p.firstIndex { $0 == ":" || $0 == "/" } ?? p.endIndex
        let host = String(p[..<end])
        return host.isEmpty || host.contains("*") ? nil : host
    }

    static func patterns(for host: String) -> [String] {
        ["git@\(host):*/**", "ssh://git@\(host)/**", "https://\(host)/**", "https://*@\(host)/**"]
    }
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

    static func hostRules() -> [HostRule] {
        let r = Shell.git(["config", "--global", "--get-regexp", #"^includeif\.hasconfig:remote\..*\.path$"#])
        guard r.ok else { return [] }
        return r.out.split(separator: "\n").map(String.init).compactMap { (line: String) -> HostRule? in
            guard let space = line.firstIndex(of: " ") else { return nil }
            let key = String(line[..<space])
            let value = String(line[line.index(after: space)...])
            let condition = String(key.dropFirst("includeif.".count).dropLast(".path".count))
            guard condition.lowercased().hasPrefix(HostRule.prefix) else { return nil }
            return HostRule(pattern: String(condition.dropFirst(HostRule.prefix.count)), path: value)
        }
    }

    /// Adds rules so every repo whose remote is on `host` uses `configPath`.
    ///
    /// Written *before* any folder (`gitdir:`) rules: in Git the last matching include wins,
    /// so a folder rule still beats a host rule.
    static func addHostRule(host: String, configPath: String) throws {
        let path = Shell.abbreviate(configPath)
        let block = HostRule.patterns(for: host).map { "[includeIf \"\(HostRule.prefix)\($0)\"]\n\tpath = \(path)\n" }.joined()
        // Follow a symlinked ~/.gitconfig (dotfiles repos) instead of replacing the link.
        let file = URL(fileURLWithPath: globalFile).resolvingSymlinksInPath().path
        let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        var lines = text.components(separatedBy: "\n")
        if let i = lines.firstIndex(where: { line in
            let l = line.trimmingCharacters(in: .whitespaces).lowercased()
            return l.hasPrefix("[includeif \"gitdir")
        }) {
            lines.insert(contentsOf: block.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init), at: i)
            try lines.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        } else {
            let sep = text.isEmpty || text.hasSuffix("\n") ? "" : "\n"
            try (text + sep + block).write(toFile: file, atomically: true, encoding: .utf8)
        }
        // Make sure Git can still read the file.
        let check = Shell.git(["config", "--global", "--list"])
        guard check.ok else { throw AppError.command("git config", check.err) }
    }

    static func removeHostRule(_ rule: HostRule) {
        Shell.git(["config", "--global", "--remove-section", "includeIf.\(rule.condition)"])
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

    /// Puts every folder (`gitdir:`) rule after the rules of the folders that contain it.
    ///
    /// In Git the last matching include wins, so `~/code/personal/` must come after `~/code/`
    /// or repos in the subfolder would get the parent folder's account. Only the folder rules move,
    /// and only into the places folder rules already had, so everything else in the file stays put.
    static func sortFolderRules() throws {
        let file = URL(fileURLWithPath: globalFile).resolvingSymlinksInPath().path
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return }
        let sorted = sortedFolderRules(in: text)
        guard sorted != text else { return }
        try sorted.write(toFile: file, atomically: true, encoding: .utf8)
        // Make sure Git can still read the file; put the original back if it can't.
        let check = Shell.git(["config", "--global", "--list"])
        if !check.ok {
            try? text.write(toFile: file, atomically: true, encoding: .utf8)
            throw AppError.command("git config", check.err)
        }
    }

    /// The text of a Git config file with its folder rules reordered (see `sortFolderRules`).
    static func sortedFolderRules(in text: String) -> String {
        let lines = text.components(separatedBy: "\n")

        // Split the file into sections: each starts at a "[...]" header and runs to the next one.
        struct Block { var lines: [String]; var folder: String? }
        var blocks: [Block] = [Block(lines: [], folder: nil)]   // lines before the first header
        func isComment(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("#") || t.hasPrefix(";")
        }
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") {
                // Comments written just above a header belong to that section and move with it.
                // (Text before the first section, like a comment at the top of the file, stays put.)
                var lead: [String] = []
                if blocks.count > 1 {
                    let previous = blocks[blocks.count - 1].lines   // starts with its own header line
                    var start = previous.count
                    while start > 1, isComment(previous[start - 1]) || previous[start - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                        start -= 1
                    }
                    while start < previous.count, !isComment(previous[start]) { start += 1 }   // blank lines before the comments stay
                    lead = Array(previous[start...])
                    blocks[blocks.count - 1].lines.removeSubrange(start...)
                }
                blocks.append(Block(lines: lead + [line], folder: folderOfHeader(t)))
            } else {
                blocks[blocks.count - 1].lines.append(line)
            }
        }

        // Blank lines after a section stay where they are; only the section's own lines move.
        func trailingBlanks(_ lines: [String]) -> Int {
            lines.reversed().prefix { $0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        }

        // Reorder the folder blocks so a folder always comes before any folder inside it.
        let slots = blocks.indices.filter { blocks[$0].folder != nil }
        var ordered: [Block] = []
        for slot in slots {
            var block = blocks[slot]
            block.lines.removeLast(trailingBlanks(block.lines))
            if let i = ordered.firstIndex(where: { isInside($0.folder!, block.folder!) }) {
                ordered.insert(block, at: i)
            } else {
                ordered.append(block)
            }
        }
        for (slot, block) in zip(slots, ordered) {
            let blanks = Array(blocks[slot].lines.suffix(trailingBlanks(blocks[slot].lines)))
            blocks[slot] = Block(lines: block.lines + blanks, folder: block.folder)
        }
        return blocks.flatMap(\.lines).joined(separator: "\n")
    }

    /// "~/code/personal" for a `[includeIf "gitdir:~/code/personal/"]` header; nil for any other section.
    private static func folderOfHeader(_ header: String) -> String? {
        let h = header.lowercased()
        guard h.hasPrefix("[includeif"), let open = header.firstIndex(of: "\""),
              let close = header[header.index(after: open)...].firstIndex(of: "\"") else { return nil }
        let condition = String(header[header.index(after: open)..<close])
        let rule = FolderRule(condition: condition, path: "")
        guard rule.isGitDirRule else { return nil }
        return Shell.expand(rule.folder)
    }

    /// True when `child` is a folder inside `parent` (macOS paths ignore case, so this does too).
    private static func isInside(_ child: String, _ parent: String) -> Bool {
        let c = child.lowercased(), p = parent.lowercased()
        return c != p && c.hasPrefix(p.hasSuffix("/") ? p : p + "/")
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
