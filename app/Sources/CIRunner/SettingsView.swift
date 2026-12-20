import RunnerCore
import SwiftUI

struct GeneralTab: View {
    @AppStorage(Prefs.language) var language = "system"
    @AppStorage(Prefs.openAtLogin) var openAtLogin = true
    @AppStorage(Prefs.elapsedInBar) var elapsedInBar = true
    @AppStorage(Prefs.notifyDone) var notifyDone = false
    @AppStorage(Prefs.notifyFailed) var notifyFailed = true
    @AppStorage(Prefs.notifyAttention) var notifyAttention = true
    @AppStorage(Prefs.usageInterval) var usageInterval = 2.0

    var body: some View {
        let _ = language   // redraw in the new language as soon as it changes
        Form {
            Section {
                Picker(L.language, selection: $language) {
                    Text(L.systemLanguage).tag("system")
                    Divider()
                    ForEach(Lang.allCases, id: \.self) { Text($0.name).tag($0.rawValue) }
                }
                Toggle(L.openAtLogin, isOn: $openAtLogin)
                Toggle(L.showTimeInBar, isOn: $elapsedInBar)
            }
            Section(L.notifications) {
                Toggle(L.jobFinished, isOn: $notifyDone)
                Toggle(L.jobFailed, isOn: $notifyFailed)
                Toggle(L.attention, isOn: $notifyAttention)
            }
            Section(L.thisMac) {
                Picker(L.refreshUsage, selection: $usageInterval) {
                    Text(L.every(1)).tag(1.0)
                    Text(L.every(2)).tag(2.0)
                    Text(L.every(5)).tag(5.0)
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct RunnerTab: View {
    @EnvironmentObject var controller: Controller
    @AppStorage(Prefs.language) var language = "system"
    @AppStorage(Prefs.runnerEnabled) var runnerEnabled = true
    @AppStorage(Prefs.slots) var slots = 1
    @AppStorage(Prefs.vmSize) var vmSize = "8,16384"
    @AppStorage(Prefs.keepAwake) var keepAwake = true
    @State private var confirmRebuild = false

    var body: some View {
        let _ = language
        Form {
            Section(L.runner) {
                Toggle(L.runnerEnabled, isOn: $runnerEnabled)
                Picker(L.jobsAtOnce, selection: $slots) {
                    Text(L.count(1)).tag(1)
                    Text(L.count(2)).tag(2)
                }
                Picker(L.vmSize, selection: $vmSize) {
                    Text(L.cores(4, gigabytes: 8)).tag("4,8192")
                    Text(L.cores(6, gigabytes: 12)).tag("6,12288")
                    Text(L.cores(8, gigabytes: 16)).tag("8,16384")
                }
            }
            Section("GitHub") {
                LabeledContent(L.organization, value: controller.org)
                LabeledContent(L.token) {
                    HStack {
                        Text(controller.tokenPresent ? L.inKeychain : L.none).foregroundStyle(.secondary)
                        Button(controller.tokenPresent ? L.replace : L.paste) { controller.pasteToken() }
                    }
                }
            }
            Section(L.image) {
                LabeledContent(L.runnerImage) {
                    HStack {
                        Text(controller.xcode).foregroundStyle(.secondary)
                        Button(L.rebuildEllipsis) { confirmRebuild = true }
                    }
                }
                LabeledContent(L.runnerVersion, value: controller.runnerVersion)
            }
            Section {
                Toggle(L.preventSleep, isOn: $keepAwake)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog(L.rebuildQuestion, isPresented: $confirmRebuild) {
            Button(L.rebuild) { controller.rebuildImage() }
        }
    }
}

struct ItemsTab: View {
    @EnvironmentObject var controller: Controller
    @AppStorage(Prefs.language) var language = "system"
    @State private var hidden = Prefs.hidden

    var body: some View {
        let _ = language
        Form {
            Section(L.showInMenu) {
                row(L.ciRunner, id: "ci")
                row(L.thisMac, id: "mac")
                ForEach(controller.providers, id: \.id) { p in
                    row(p.status.title, id: p.id)
                }
            }
            Section {
                Button(L.openStatusFolder) { controller.openStatusFolder() }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, id: String) -> some View {
        Toggle(title, isOn: Binding(get: { !hidden.contains(id) }, set: { show in
            Prefs.setHidden(id, !show)
            hidden = Prefs.hidden
        }))
    }
}
