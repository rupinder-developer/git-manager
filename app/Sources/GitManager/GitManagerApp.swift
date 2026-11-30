import AppKit
import ServiceManagement
import SwiftUI

@main
struct GitManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AccountStore.shared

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
                .background(Theme.bg)
                .background(CleanTitleBar())
                .preferredColorScheme(.dark)
                .trackingDockIcon()
        }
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
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("Menu", id: "demo-menu") {
            MenuBarView().environment(store).background(Theme.bg).preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environment(store)
                .preferredColorScheme(.dark)
                .trackingDockIcon()
        }

        MenuBarExtra {
            MenuBarView().environment(store).preferredColorScheme(.dark)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

enum WindowID {
    static let main = "main"
    static let confirmDefault = "confirm-default"
    static let clone = "clone"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = AccountStore.shared
        // Black mono: the app always uses its dark look, whatever the Mac is set to.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let showWindow = UserDefaults.standard.object(forKey: "showWindowAtLaunch") as? Bool ?? true
        if store.hasOnboarded && !showWindow {
            DispatchQueue.main.async {
                for window in NSApp.windows where window.identifier?.rawValue == WindowID.main { window.close() }
            }
        }
        Task { @MainActor in await store.checkEmails() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }
}

/// Shows a Dock icon only while a window is open; otherwise the app lives quietly in the menu bar.
private struct DockIconTracker: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear {
                NSApp.setActivationPolicy(.regular)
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
