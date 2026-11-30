import AppKit
import ServiceManagement
import SwiftUI

@main
struct GitManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AccountStore.shared
    @AppStorage(Prefs.showMenuBarIcon) private var showMenuBarIcon = true

    init() {
        // `GitManager --scan-report` prints what the scanner sees (read-only) and exits. Handy for bug reports.
        if CommandLine.arguments.contains("--scan-report") {
            let r = SetupScanner.scan()
            print("Global identity: \(r.globalName ?? "-") <\(r.globalEmail ?? "-")>")
            print("Folder rules: " + GitConfig.folderRules().map { "\($0.folder) -> \($0.path)" }.joined(separator: ", "))
            print("Server rules: " + Set(GitConfig.hostRules().map { "\($0.host ?? "?") -> \($0.path)" }).sorted().joined(separator: ", "))
            for f in r.found {
                print("✓ \(f.account.username) on \(f.account.host) [\(f.account.label)] email=\(f.account.email.isEmpty ? "?" : f.account.email) key=\(Shell.abbreviate(f.account.keyPath ?? "-")) default=\(f.isDefault) folders=\(f.folders)")
            }
            for s in r.skipped { print("· skipped \(s.key.name): \(s.reason)") }
            print(String(format: "Scanned in %.1fs", r.duration))
            exit(0)
        }
    }

    var body: some Scene {
        Window("Git Manager", id: WindowID.main) {
            MainWindow()
                .environment(store)
                .frame(minWidth: 820, minHeight: 560)
                .preferredColorScheme(.dark)
                .trackingDockIcon()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1000, height: 680)

        Window("Change Default Account", id: WindowID.confirmDefault) {
            ConfirmDefaultView()
                .environment(store)
                .fitsWindowHeight()
                .background(Theme.bg)
                .background(CleanTitleBar())
                .preferredColorScheme(.dark)
                .trackingDockIcon()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("Clone Repository", id: WindowID.clone) {
            CloneView()
                .environment(store)
                .background(Theme.bg)
                .background(CleanTitleBar())
                .preferredColorScheme(.dark)
                .trackingDockIcon()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("Menu", id: "demo-menu") {
            MenuBarView().environment(store).background(Theme.bg).preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                    Task { await Updater.shared.check() }
                }
                .disabled(!Updater.shared.isSupported)
            }
        }

        Settings {
            SettingsView()
                .environment(store)
                .preferredColorScheme(.dark)
                .trackingDockIcon()
        }

        MenuBarExtra(isInserted: $showMenuBarIcon) {
            MenuBarView().environment(store).preferredColorScheme(.dark)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }
}

enum WindowID {
    static let main = "main"
    static let confirmDefault = "confirm-default"
    static let clone = "clone"
}

/// User preferences (UserDefaults keys) for how Git Manager shows up on the Mac.
enum Prefs {
    static let showWindowAtLaunch = "showWindowAtLaunch"
    /// Show the logo in the menu bar.
    static let showMenuBarIcon = "showMenuBarIcon"
    /// Show a Dock icon while a window is open. Off = menu bar only.
    static let showDockIcon = "showDockIcon"
    /// Quitting from the Dock (or ⌘Q) just closes the windows; the menu bar icon keeps running.
    static let keepRunningInBackground = "keepRunningInBackground"
    /// Look for a new version on GitHub once a day.
    static let autoCheckUpdates = "autoCheckUpdates"
    /// Download and install new versions without asking (only while no window is open).
    static let autoInstallUpdates = "autoInstallUpdates"
    static let lastUpdateCheck = "lastUpdateCheck"

    static func bool(_ key: String, default value: Bool = true) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by the menu bar's Quit, which always quits for real.
    private static var quitRequested = false

    static func quitForReal() {
        quitRequested = true
        NSApp.terminate(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = AccountStore.shared
        // Black mono: the app always uses its dark look, whatever the Mac is set to.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let showWindow = Prefs.bool(Prefs.showWindowAtLaunch)
        if store.hasOnboarded && !showWindow {
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue == WindowID.main { window.close() }
            }
        }
        Task { @MainActor in await store.checkEmails() }
        if Demo.isOn {
            // Screenshots: make the demo's window key so it's captured focused (coloured traffic lights).
            let title = ["confirm": "Change Default Account", "clone": "Clone Repository", "menu": "Menu"][Demo.screen ?? ""] ?? "Git Manager"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first { $0.isVisible && $0.title == title }?.makeKeyAndOrderFront(nil)
            }
            return
        }
        // `GitManager --update-now`: check, download and install straight away (for testing releases).
        if CommandLine.arguments.contains("--update-now") {
            Task { @MainActor in
                let updater = Updater.shared
                await updater.check()
                print("Update check: \(updater.state)")
                if updater.pendingRelease != nil { await updater.installNow() }
                print("Update result: \(updater.state)")
            }
        } else {
            Updater.shared.start()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !Self.quitRequested,
              Prefs.bool(Prefs.keepRunningInBackground),
              Prefs.bool(Prefs.showMenuBarIcon),
              !Self.isSystemQuit
        else { return .terminateNow }
        // Quit from the Dock or ⌘Q: close the windows and keep living in the menu bar.
        for window in NSApp.windows where window.isVisible && !(window is NSPanel) && window.canBecomeMain {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
        return .terminateCancel
    }

    /// Log out, restart and shut down send a quit event with a reason; those must always quit.
    private static var isSystemQuit: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication
        else { return false }
        return event.attributeDescriptor(forKeyword: kAEQuitReason) != nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }
}

/// Shows a Dock icon only while a window is open (and only if the user wants one);
/// otherwise the app lives quietly in the menu bar.
private struct DockIconTracker: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear {
                if Prefs.bool(Prefs.showDockIcon) { NSApp.setActivationPolicy(.regular) }
                NSApp.activate(ignoringOtherApps: true)
            }
            .onDisappear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    let visible = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
                    if !visible { NSApp.setActivationPolicy(.accessory) }
                }
            }
    }
}

extension View {
    func trackingDockIcon() -> some View { modifier(DockIconTracker()) }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
