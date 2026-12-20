import RunnerCore
import SwiftUI

// The settings tabs, laid out as Mac apps' own settings windows are: labels in a right-aligned column,
// then checkboxes, pop-up menus and push buttons.

/// A column label: "Language:".
private func column(_ text: String) -> String { text + ":" }

struct GeneralTab: View {
    @AppStorage(Prefs.language) var language = "system"
    @AppStorage(Prefs.openAtLogin) var openAtLogin = true
    @AppStorage(Prefs.elapsedInBar) var elapsedInBar = true
    @AppStorage(Prefs.notifyDone) var notifyDone = false
    @AppStorage(Prefs.notifyFailed) var notifyFailed = true
    @AppStorage(Prefs.notifyAttention) var notifyAttention = true
    @AppStorage(Prefs.usageInterval) var usageInterval = 2.0
    @AppStorage(Prefs.autoUpdate) var autoUpdate = true
    @EnvironmentObject var controller: Controller

    var body: some View {
        let _ = language   // redraw in the new language as soon as it changes
        Form {
            Section {
                Picker(column(L.language), selection: $language) {
                    Text(L.systemLanguage).tag("system")
                    Divider()
                    ForEach(Lang.allCases, id: \.self) { Text($0.name).tag($0.rawValue) }
                }
                .fixedSize()
                LabeledContent(column(L.general)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(L.openAtLogin, isOn: $openAtLogin)
                        Toggle(L.showTimeInBar, isOn: $elapsedInBar)
                    }
                }
            }
            Divider()
            Section {
                LabeledContent(column(L.notifications)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(L.jobFinished, isOn: $notifyDone)
                        Toggle(L.jobFailed, isOn: $notifyFailed)
                        Toggle(L.attention, isOn: $notifyAttention)
                    }
                }
            }
            Divider()
            Section {
                Picker(column(L.refreshUsage), selection: $usageInterval) {
                    Text(L.every(1)).tag(1.0)
                    Text(L.every(2)).tag(2.0)
                    Text(L.every(5)).tag(5.0)
                }
                .fixedSize()
            }
            Divider()
            Section {
                LabeledContent(column(L.updates)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(L.installUpdatesAutomatically, isOn: $autoUpdate)
                        UpdateRow(updater: controller.updater)
                    }
                }
            }
            Divider()
            LabeledContent(column(L.version)) {
                Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    .textSelection(.enabled)
            }
        }
        .formStyle(.columns)
        .toggleStyle(.checkbox)
        .padding(20)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// "Check Now" and what the last look found.
struct UpdateRow: View {
    @ObservedObject var updater: Updater

    var body: some View {
        HStack(spacing: 8) {
            Button(L.checkNow) { updater.check() }
                .disabled(updater.working)
            Text(updater.status)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct RunnerTab: View {
    @EnvironmentObject var controller: Controller
    @AppStorage(Prefs.language) var language = "system"
    @AppStorage(Prefs.runnerEnabled) var runnerEnabled = true
    @AppStorage(Prefs.slots) var slots = 1
    @AppStorage(Prefs.vmSize) var vmSize = "8,16384"
    @AppStorage(Prefs.keepAwake) var keepAwake = true
    @AppStorage(Prefs.resourceCheck) var resourceCheck = true
    @AppStorage(Prefs.onlyOnPower) var onlyOnPower = false
    @AppStorage(Prefs.onlyWhenIdle) var onlyWhenIdle = false
    @AppStorage(Prefs.owner) var owner = ""
    @AppStorage(Prefs.ownerKind) var ownerKind = "org"
    @AppStorage(Prefs.label) var label = "ci-runner"
    @State private var confirmRebuild = false

    var body: some View {
        let _ = language
        Form {
            Section {
                LabeledContent(column(L.runner)) {
                    Toggle(L.runnerEnabled, isOn: $runnerEnabled)
                }
                Picker(column(L.jobsAtOnce), selection: $slots) {
                    Text(L.count(1)).tag(1)
                    Text(L.count(2)).tag(2)
                }
                .fixedSize()
                Picker(column(L.vmSize), selection: $vmSize) {
                    Text(L.cores(4, gigabytes: 8)).tag("4,8192")
                    Text(L.cores(6, gigabytes: 12)).tag("6,12288")
                    Text(L.cores(8, gigabytes: 16)).tag("8,16384")
                }
                .fixedSize()
                LabeledContent(column(L.takeJobs)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(L.onlyWithRoom, isOn: $resourceCheck)
                        Toggle(L.onlyOnPower, isOn: $onlyOnPower)
                        Toggle(L.onlyWhenIdle, isOn: $onlyWhenIdle)
                    }
                }
                LabeledContent(column(L.power)) {
                    Toggle(L.preventSleep, isOn: $keepAwake)
                }
            }
            Divider()
            Section {
                LabeledContent(column(L.account)) {
                    HStack(spacing: 8) {
                        if !owner.isEmpty {
                            Text("\(owner) (\(ownerKind == "user" ? L.personalKind : L.organizationKind))")
                        }
                        Button(owner.isEmpty ? L.connect + "…" : L.replace + "…") { controller.connectAccount() }
                    }
                }
                LabeledContent(column(L.token)) {
                    HStack(spacing: 8) {
                        Text(controller.tokenPresent ? L.inKeychain : L.none)
                        Button(controller.tokenPresent ? L.replace + "…" : L.paste) { controller.pasteToken() }
                    }
                }
                LabeledContent(column(L.workflowLabel)) {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("", text: $label, prompt: Text(verbatim: "ci-runner"))
                            .labelsHidden()
                            .frame(width: 180)
                        Text(verbatim: "runs-on: [self-hosted, \(Prefs.labelName)]")
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            Divider()
            Section {
                LabeledContent(column(L.runnerImage)) {
                    HStack(spacing: 8) {
                        Text(controller.xcode)
                        Button(L.rebuildEllipsis) { confirmRebuild = true }
                    }
                }
                LabeledContent(column(L.runnerVersion)) { Text(controller.runnerVersion) }
            }
        }
        .formStyle(.columns)
        .toggleStyle(.checkbox)
        .padding(20)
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
            LabeledContent(column(L.showInMenu)) {
                VStack(alignment: .leading, spacing: 6) {
                    row(L.ciRunner, id: "ci")
                    row(L.thisMac, id: "mac")
                    ForEach(controller.providers, id: \.id) { p in
                        row(p.status.title, id: p.id)
                    }
                }
            }
            LabeledContent("") {
                Button(L.openStatusFolder) { controller.openStatusFolder() }
            }
        }
        .formStyle(.columns)
        .toggleStyle(.checkbox)
        .padding(20)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, id: String) -> some View {
        Toggle(title, isOn: Binding(get: { !hidden.contains(id) }, set: { show in
            Prefs.setHidden(id, !show)
            hidden = Prefs.hidden
        }))
    }
}
