import AppKit
import ServiceManagement
import SwiftUI

struct BookVoicedMenu: View {
    @ObservedObject var model: BookVoicedModel
    @ObservedObject var monitor: WatchFolderService
    let showWorkspace: (Bool) -> Void

    var body: some View {
        Text("BookVoiced")
        Text(monitor.menuStatus)
        if monitor.isProcessing { Text(monitor.worker.status) }
        if model.busy { Text(model.status) }
        Divider()
        Button("Open BookVoiced…") { show(automatic: false) }
        Button("Open EPUB or Text…") { show(automatic: false); model.chooseBook() }
            .keyboardShortcut("o").disabled(model.busy)
        Button("Paste Text…") { show(automatic: false); model.showTextEditor = true }
            .keyboardShortcut("n").disabled(model.busy || !model.engineReady)
        Divider()
        Button("Automatic Narration…") { show(automatic: true) }
        Toggle("Monitor Text Folder", isOn: Binding(get: { monitor.configuration.enabled }, set: monitor.setEnabled))
            .disabled(!monitor.canEnable)
        if monitor.configuration.configured {
            Button("Open Text Inbox") { monitor.revealFolder(input: true) }
            Button("Open Audio Folder") { monitor.revealFolder(input: false) }
        }
        if monitor.failedCount > 0 {
            Button("\(monitor.failedCount) file(s) need attention…") { show(automatic: true) }
        }
        Divider()
        Toggle("Launch at Login", isOn: Binding(get: { monitor.launchAtLogin }, set: monitor.setLaunchAtLogin))
        if monitor.loginNeedsApproval { Button("Allow in Login Items…", action: SMAppService.openSystemSettingsLoginItems) }
        Button("Quit BookVoiced") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func show(automatic: Bool) {
        showWorkspace(automatic)
    }
}

struct TextImportView: View {
    @ObservedObject var model: BookVoicedModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Turn text into an audiobook", systemImage: "text.alignleft").font(.title2)
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).accessibilityIdentifier("textTitleField")
            Text("The title names your audiobook. Every paragraph below will be narrated.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.system(size: 14)).padding(8)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                .accessibilityLabel("Text to narrate").accessibilityIdentifier("pasteTextEditor")
            HStack {
                Button("Paste from Clipboard") { text = NSPasteboard.general.string(forType: .string) ?? text }
                Text("\(text.count.formatted()) characters").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use Text") {
                    if model.importText(text, title: title) { dismiss() }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("useTextButton")
            }
        }.padding(24).frame(width: 680, height: 530)
    }
}

struct AutomaticNarrationView: View {
    @ObservedObject var monitor: WatchFolderService

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Automatic narration").font(.system(size: 28, weight: .medium, design: .serif))
                    Text("Save a text file from any device. Collect a ready-to-listen M4B in your audio folder.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Monitor folder", isOn: Binding(get: { monitor.configuration.enabled }, set: monitor.setEnabled))
                    .toggleStyle(.switch).disabled(!monitor.canEnable).accessibilityIdentifier("monitorFolderToggle")
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 18) {
                    folderRow("Text inbox", path: monitor.configuration.inputPath, input: true)
                    Divider()
                    folderRow("Audio folder", path: monitor.configuration.outputPath, input: false)
                    Text("All unprocessed .txt files in the inbox are queued, including files already there when monitoring starts. Changed files create a new version. Originals are kept.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading).card()
                VStack(alignment: .leading, spacing: 15) {
                    Eyebrow(text: "Automatic narration settings")
                    if !monitor.worker.voices.isEmpty {
                        Picker("Voice", selection: Binding(get: { monitor.configuration.voice }, set: monitor.setVoice)) {
                            ForEach(monitor.worker.voices) { voice in Text(voice.name).tag(voice.id) }
                        }.accessibilityIdentifier("automaticVoicePicker")
                    } else { Text("Connecting the included voices…").foregroundStyle(.secondary) }
                    HStack {
                        Text("Pace")
                        Slider(value: Binding(get: { monitor.configuration.speed }, set: monitor.setSpeed), in: 0.5...2, step: 0.1)
                        Text(monitor.configuration.speed.formatted(.number.precision(.fractionLength(1))) + "×")
                            .monospacedDigit().frame(width: 40)
                    }
                    Text("M4B · English narration · One chapter per text file").font(.caption).foregroundStyle(.secondary)
                    Divider()
                    Toggle("Launch BookVoiced at login", isOn: Binding(get: { monitor.launchAtLogin }, set: monitor.setLaunchAtLogin))
                    if monitor.loginNeedsApproval {
                        Button("Allow BookVoiced in Login Items…", action: SMAppService.openSystemSettingsLoginItems)
                    }
                    Text("Closing this window keeps BookVoiced in the menu bar. The Mac must be awake to begin new conversions; the queue catches up after sleep or relaunch.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(20).frame(width: 385, alignment: .leading).card()
            }
            if let error = monitor.errorMessage {
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text(error).font(.caption).textSelection(.enabled)
                    Spacer()
                    Button { monitor.errorMessage = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }.padding(14).background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                if monitor.isProcessing { ProgressView().controlSize(.small) }
                Text(monitor.isProcessing ? monitor.worker.status : monitor.status).font(.system(size: 12))
                Spacer()
                if monitor.isProcessing {
                    if let progress = monitor.worker.progress { ProgressView(value: progress).frame(width: 130) }
                    Button("Cancel Current", action: monitor.cancelActive)
                        .disabled(!monitor.worker.busy || monitor.worker.operation == .saving || monitor.worker.operation == .cancelling)
                }
                Text("\(monitor.pendingCount) pending · \(monitor.failedCount) need attention").font(.caption).foregroundStyle(.secondary)
            }
            history.card()
        }.padding(24).onAppear { monitor.refreshLoginStatus() }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Eyebrow(text: "Queue & history"); Spacer(); Text("\(monitor.jobs.count) files").font(.caption).foregroundStyle(.secondary) }.padding(16)
            Divider()
            if monitor.jobs.isEmpty {
                ContentUnavailableView("Your listening inbox", systemImage: "tray",
                                       description: Text("Choose your folders, enable monitoring, then save a .txt file into the inbox."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(monitor.jobs.reversed()) { job in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: job.state == .completed ? "checkmark.circle.fill" : job.state == .failed ? "exclamationmark.circle" : "waveform")
                            .foregroundStyle(job.state == .failed ? Color.orange : Theme.accent).padding(.top, 3)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(job.sourceName).fontWeight(.medium)
                            Text(job.message ?? job.completedPath ?? "\(job.voice) · \(job.speed.formatted())×")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                        }
                        Spacer()
                        Text(job.state.rawValue.capitalized).font(.caption).foregroundStyle(.secondary)
                        if job.state == .failed { Button("Retry") { monitor.retry(job.id) } }
                        if job.state == .completed { Button("Show in Finder") { monitor.reveal(job) } }
                    }.padding(.vertical, 7)
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }.frame(maxHeight: .infinity)
    }

    private func folderRow(_ title: String, path: String, input: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(title, systemImage: input ? "tray.and.arrow.down" : "headphones").fontWeight(.medium)
                Spacer()
                Button("Choose…") { monitor.chooseFolder(input: input) }.disabled(!monitor.canConfigure)
            }
            if path.isEmpty { Text("No folder selected").font(.caption).foregroundStyle(.secondary) }
            else {
                Button { monitor.revealFolder(input: input) } label: {
                    Text(path).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
                }.buttonStyle(.plain).foregroundStyle(.secondary).help(path)
            }
        }
    }
}
