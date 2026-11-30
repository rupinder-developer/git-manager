import AppKit
import SwiftUI

enum Palette {
    static let gradients: [[Color]] = [
        [Color(red: 0.65, green: 0.55, blue: 0.98), Color(red: 0.39, green: 0.40, blue: 0.95)],
        [Color(red: 0.13, green: 0.83, blue: 0.93), Color(red: 0.23, green: 0.51, blue: 0.96)],
        [Color(red: 0.98, green: 0.75, blue: 0.14), Color(red: 0.98, green: 0.45, blue: 0.09)],
        [Color(red: 0.96, green: 0.45, blue: 0.71), Color(red: 0.88, green: 0.11, blue: 0.47)],
        [Color(red: 0.20, green: 0.83, blue: 0.60), Color(red: 0.05, green: 0.58, blue: 0.53)],
    ]

    static func gradient(_ index: Int) -> LinearGradient {
        let colors = gradients[abs(index) % gradients.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// GitHub profile picture with a colourful initials fallback.
struct Avatar: View {
    let account: Account
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle().fill(Palette.gradient(account.colorIndex))
            Text(account.initials)
                .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            if let url = account.avatarURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
                .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
    }
}

struct Tag: View {
    enum Style { case neutral, accent, good, warning }
    let text: String
    var style: Style = .neutral
    var dot = false

    private var color: Color {
        switch style {
        case .neutral: return .secondary
        case .accent: return .accentColor
        case .good: return .green
        case .warning: return .orange
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if dot { Circle().fill(color).frame(width: 6, height: 6) }
            Text(text)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(color)
        .padding(.horizontal, 9).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(style == .neutral ? 0.12 : 0.14)))
        .fixedSize()
    }
}

/// A rounded panel used for blocks of information.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .textBackgroundColor).opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
    }
}

/// "To continue, type confirm" — the guard used before changing anything important.
struct TypeToConfirm: View {
    @Binding var text: String
    var word = "confirm"
    var onSubmit: () -> Void = {}

    static func matches(_ text: String, _ word: String = "confirm") -> Bool {
        text.trimmingCharacters(in: .whitespaces).lowercased() == word
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            (Text("To continue, type ") + Text(word).font(.system(.body, design: .monospaced)).bold())
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            TextField("", text: $text, prompt: Text(word).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 14, design: .monospaced))
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(
                    TypeToConfirm.matches(text, word) ? Color.green.opacity(0.7) : Color.accentColor.opacity(0.45),
                    lineWidth: 1.5))
                .autocorrectionDisabled()
                .onSubmit(onSubmit)
        }
    }
}

/// Collapsed "Show technical details" list of config changes.
struct ChangeList: View {
    let changes: [ConfigChange]
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(changes) { change in
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(change.file) · \(change.key)")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 2)
                        if let old = change.old {
                            diffLine("−  \(old)", color: .red)
                        }
                        if let new = change.new {
                            diffLine("+  \(new)", color: .green)
                        }
                    }
                }
                if changes.isEmpty {
                    Text("Nothing in your Git settings needs to change.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(10)
                }
                Text("A backup is saved to ~/.config/git-manager/backups before any change.")
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary).padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.04)))
            .padding(.top, 6)
        } label: {
            Text("Show technical details").font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }

    private func diffLine(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(color.opacity(0.9))
            .lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 10).padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.08))
    }
}

struct ErrorText: View {
    let message: String?
    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension View {
    /// Brings the app forward; needed because Git Manager lives in the menu bar.
    func activatesApp() -> some View {
        onAppear { NSApp.activate(ignoringOtherApps: true) }
    }
}

enum Finder {
    static func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: Shell.expand(path))])
    }

    static func openInTerminal(_ path: String) {
        let url = URL(fileURLWithPath: Shell.expand(path))
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    static func chooseFolder(prompt: String, startingAt: String? = nil) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        if let start = startingAt { panel.directoryURL = URL(fileURLWithPath: Shell.expand(start)) }
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
