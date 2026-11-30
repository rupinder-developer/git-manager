import SwiftUI

struct SettingsView: View {
    @Environment(AccountStore.self) private var store
    @AppStorage(Prefs.showWindowAtLaunch) private var showWindowAtLaunch = true
    @AppStorage(Prefs.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(Prefs.showDockIcon) private var showDockIcon = true
    @AppStorage(Prefs.keepRunningInBackground) private var keepRunningInBackground = true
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
            Section("About") {
                LabeledContent("Version", value: version)
                Link("Source code on GitHub", destination: URL(string: "https://github.com/rupinder-developer/git-manager")!)
                Text("Free and open source under the MIT License.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .activatesApp()
    }
}
