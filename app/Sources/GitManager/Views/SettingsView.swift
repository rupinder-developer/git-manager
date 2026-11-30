import SwiftUI

struct SettingsView: View {
    @Environment(AccountStore.self) private var store
    @AppStorage("showWindowAtLaunch") private var showWindowAtLaunch = true
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var error: String?

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(v) (\(b))"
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
