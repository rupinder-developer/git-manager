import AppKit
import SwiftUI

/// Black mono: pure black, white type, hairlines, and one colour dot per account.
enum Theme {
    static let bg = Color.black
    static let surface = Color(white: 0.045)      // #0b0b0b
    static let raised = Color(white: 0.07)        // #111
    static let hover = Color(white: 0.09)         // #171717
    static let line = Color(white: 0.11)          // #1c1c1c
    static let line2 = Color(white: 0.18)         // #2e2e2e
    static let text = Color.white
    static let text2 = Color(white: 0.56)         // #8f8f8f
    static let text3 = Color(white: 0.36)         // #5c5c5c
    static let good = Color(red: 0.29, green: 0.87, blue: 0.50)
    static let warn = Color(red: 0.98, green: 0.75, blue: 0.14)
    static let bad = Color(red: 0.97, green: 0.44, blue: 0.44)
}

enum Palette {
    /// The one colour that stands for an account everywhere.
    static let dots: [Color] = [
        Color(red: 0.545, green: 0.361, blue: 0.965),  // violet  #8b5cf6
        Color(red: 0.055, green: 0.647, blue: 0.914),  // sky     #0ea5e9
        Color(red: 0.961, green: 0.620, blue: 0.043),  // amber   #f59e0b
        Color(red: 0.925, green: 0.282, blue: 0.600),  // pink    #ec4899
        Color(red: 0.063, green: 0.725, blue: 0.506),  // emerald #10b981
    ]
    static func dot(_ index: Int) -> Color { dots[abs(index) % dots.count] }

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

extension ProviderKind {
    /// Brand-ish colour used for the small service badge.
    var tint: Color {
        switch self {
        case .github: return Color(red: 0.40, green: 0.42, blue: 0.47)
        case .gitlab: return Color(red: 0.99, green: 0.43, blue: 0.15)
        case .bitbucket: return Color(red: 0.15, green: 0.52, blue: 1.0)
        case .gitea: return Color(red: 0.38, green: 0.60, blue: 0.15)
        }
    }
}

/// "● GitLab": which service an account is on.
struct ServiceBadge: View {
    let account: Account
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(account.kind.tint).frame(width: 7, height: 7)
            Text(account.service)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8).padding(.vertical, 2.5)
        .background(Capsule().fill(account.kind.tint.opacity(0.12)))
        .fixedSize()
    }
}

/// The account's colour dot.
struct AccountDot: View {
    let account: Account
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(Palette.dot(account.colorIndex)).frame(width: size, height: size)
    }
}

/// Mono avatar: initials on black, ringed in the account's colour.
struct Avatar: View {
    let account: Account
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle().fill(Theme.raised)
            Text(account.initials)
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundStyle(Theme.text)
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Palette.dot(account.colorIndex), lineWidth: max(1.5, size / 28)))
    }
}

/// Rounded pill buttons: white for the main action, outlined for the rest.
struct PillButtonStyle: ButtonStyle {
    var primary = false
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .padding(.horizontal, compact ? 12 : 16)
            .frame(height: compact ? 26 : 34)
            .foregroundStyle(primary ? Color.black : Theme.text)
            .background(Capsule().fill(primary ? Color.white : (configuration.isPressed ? Theme.hover : Color.clear)))
            .overlay(Capsule().strokeBorder(primary ? Color.clear : Theme.line2))
            .opacity(isEnabled ? (configuration.isPressed && primary ? 0.85 : 1) : 0.4)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var pillPrimary: PillButtonStyle { PillButtonStyle(primary: true) }
}

/// A row in the black mono layout: muted key on the left, value, optional trailing detail, hairline below.
struct InfoRow<Value: View, Trailing: View>: View {
    let key: String
    @ViewBuilder var value: Value
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(key).foregroundStyle(Theme.text2).frame(width: 130, alignment: .leading)
            value.frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .font(.system(size: 14))
        .padding(.vertical, 15)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
}

extension InfoRow where Trailing == EmptyView {
    init(key: String, @ViewBuilder value: () -> Value) {
        self.key = key; self.value = value(); self.trailing = EmptyView()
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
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
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(
                    TypeToConfirm.matches(text, word) ? Theme.good.opacity(0.8) : Theme.line2,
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
        VStack(alignment: .leading, spacing: 0) {
            // The whole row toggles, not just the chevron.
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 10)
                    Text(expanded ? "Hide technical details" : "Show technical details")
                        .font(.system(size: 12.5))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded { details }
        }
    }

    private var details: some View {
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
        .padding(.top, 8)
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
