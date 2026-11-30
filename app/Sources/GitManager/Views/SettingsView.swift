import SwiftUI

struct SettingsView: View {
    @Environment(AccountStore.self) private var store
    @AppStorage(Prefs.showWindowAtLaunch) private var showWindowAtLaunch = true
    @AppStorage(Prefs.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(Prefs.showDockIcon) private var showDockIcon = true
    @AppStorage(Prefs.keepRunningInBackground) private var keepRunningInBackground = true
    @AppStorage(Prefs.autoCheckUpdates) private var autoCheckUpdates = true
    @AppStorage(Prefs.autoInstallUpdates) private var autoInstallUpdates = true
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var error: String?

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(v) (\(b))"
    }

    private var footer: String {
        if !showMenuBarIcon {
            return "Without the menu bar icon, quitting closes Git Manager. Open it again from Applications."
        }
        if keepRunningInBackground {
            return "Quitting from the Dock or with ⌘Q only closes the window; Git Manager stays in the menu bar. Choose Quit in its menu bar menu to quit completely."
        }
        return "Quitting from the Dock or with ⌘Q quits Git Manager completely, including the menu bar icon."
    }

    var body: some View {
        Form {
            Section {
                Toggle("Start Git Manager when you log in", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do { try LaunchAtLogin.set(on) } catch {
                            self.error = "Couldn't change this: \(error.localizedDescription)"
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }
                Toggle("Open the window when Git Manager starts", isOn: $showWindowAtLaunch)
                ErrorText(message: error)
            }
            Section {
                Toggle("Show Git Manager in the menu bar", isOn: $showMenuBarIcon)
                    .disabled(!showDockIcon)
                Toggle("Show Git Manager in the Dock", isOn: $showDockIcon)
                    .disabled(!showMenuBarIcon)
                    .onChange(of: showDockIcon) { _, on in
                        NSApp.setActivationPolicy(on ? .regular : .accessory)
                        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
                    }
                Toggle("Keep running in the background", isOn: $keepRunningInBackground)
                    .disabled(!showMenuBarIcon)
            } header: {
                Text("Menu bar & Dock")
            } footer: {
                Text(footer).foregroundStyle(.secondary)
            }
            Section("Your setup") {
                LabeledContent("Accounts", value: "\(store.accounts.count)")
                LabeledContent("Folder rules", value: "\(store.folderRules.count)")
                HStack {
                    Button("Scan for accounts…") {
                        NotificationCenter.default.post(name: .rescanSetup, object: nil)
                    }
                    Button("Show backups in Finder") {
                        try? FileManager.default.createDirectory(atPath: GitConfig.backupDir, withIntermediateDirectories: true)
                        Finder.reveal(GitConfig.backupDir)
                    }
                }
            }
            Section {
                Toggle("Check for updates automatically", isOn: $autoCheckUpdates)
                Toggle("Install updates automatically", isOn: $autoInstallUpdates)
                    .disabled(!autoCheckUpdates)
                UpdateStatusRow()
            } header: {
                Text("Updates")
            } footer: {
                Text(autoCheckUpdates && autoInstallUpdates
                     ? "New versions install in the background while no Git Manager window is open, then it restarts by itself."
                     : "New versions come from GitHub and are checked to be signed by Git Manager's developer before they install.")
                    .foregroundStyle(.secondary)
            }
            Section("About") {
                LabeledContent("Version", value: version)
                Link("Source code on GitHub", destination: URL(string: "https://github.com/rupinder-developer/git-manager")!)
                Text("Free and open source under the MIT License.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // A fixed height that fits small screens; the grouped form scrolls when its content is taller.
        .frame(width: 460, height: 560)
        .activatesApp()
    }
}

/// "Up to date · checked 2 hours ago   [Check Now]" or "Version 1.1.0 is available   [Install and Restart]".
struct UpdateStatusRow: View {
    private var updater: Updater { Updater.shared }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary) }
            }
            Spacer()
            switch updater.state {
            case .checking, .downloading, .installing:
                ProgressView().controlSize(.small)
            case .available, .ready:
                if let release = updater.pendingRelease {
                    Link("What's new", destination: release.pageURL).font(.system(size: 12))
                }
                Button("Install and Restart") { Task { await updater.installNow() } }
            default:
                Button("Check Now") { Task { await updater.check() } }
                    .disabled(!updater.isSupported)
            }
        }
    }

    private var title: String {
        switch updater.state {
        case .checking: "Checking for updates…"
        case .available(let r): "Version \(r.version) is available"
        case .downloading(let r): "Downloading version \(r.version)…"
        case .ready(let r): "Version \(r.version) is ready to install"
        case .installing(let r): "Installing version \(r.version)…"
        case .failed: "Couldn't update"
        case .upToDate, .idle: updater.isSupported ? "Git Manager is up to date" : "Updates are off in this build"
        }
    }

    private var detail: String? {
        switch updater.state {
        case .failed(let message): return message
        case .upToDate, .idle:
            guard updater.isSupported else { return "Only the released app can update itself." }
            guard let last = updater.lastChecked else { return nil }
            return "Checked " + last.formatted(.relative(presentation: .named))
        default: return nil
        }
    }
}
