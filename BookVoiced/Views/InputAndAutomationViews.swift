import AppKit
import ServiceManagement
import SwiftUI

struct BookVoicedMenu: View {
    let model: BookVoicedModel
    let monitor: WatchFolderService
    let updater: UpdateChecker
    let showWorkspace: (Bool) -> Void

    var body: some View {
        Text("BookVoiced")
        Text(monitor.menuStatus)
        if monitor.isProcessing { Text(monitor.activityDetail) }
        if model.busy { Text(model.liveStatus) }
        Divider()
        Button("Open BookVoiced…") { show(automatic: false) }
        Button("Open EPUB or Text…") { show(automatic: false); model.chooseBook() }
            .keyboardShortcut("o").disabled(model.busy)
        Button("Paste Text…") { show(automatic: false); model.showTextEditor = true }
            .keyboardShortcut("n").disabled(model.busy || !model.engineReady)
        Divider()
        Button("Automatic Narration…") { show(automatic: true) }
        Toggle("Monitor Text Folder", isOn: Binding(get: { monitor.configuration.enabled }, set: { monitor.setEnabled($0) }))
            .disabled(!monitor.canEnable && !monitor.configuration.enabled)
        if monitor.configuration.configured {
            Button("Open Text Inbox") { monitor.revealFolder(input: true) }
            Button("Open Audio Folder") { monitor.revealFolder(input: false) }
        }
        if monitor.failedCount > 0 {
            Button("\(monitor.failedCount) file(s) need attention…") { show(automatic: true) }
        }
        Divider()
        Toggle("Launch at Login", isOn: Binding(get: { monitor.launchAtLogin }, set: { monitor.setLaunchAtLogin($0) }))
        if monitor.loginNeedsApproval { Button("Allow in Login Items…", action: SMAppService.openSystemSettingsLoginItems) }
        UpdateMenuItem(updater: updater)
        if let notices = Bundle.main.resourceURL?.appendingPathComponent("Notices/README.txt"),
           FileManager.default.fileExists(atPath: notices.path) {
            Button("Licences and Sources…") { NSWorkspace.shared.open(notices) }
        }
        Button("Quit BookVoiced") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func show(automatic: Bool) {
        showWorkspace(automatic)
    }
}

struct TextImportView: View {
    let model: BookVoicedModel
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
                Text("\(text.count.formatted()) characters").font(.callout).foregroundStyle(.secondary)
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
    let monitor: WatchFolderService

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkspaceModeHeading(title: "Automatic narration", detail: "Save text to your inbox and collect a ready-to-listen audiobook.")
            HStack(alignment: .top, spacing: 18) {
                // Folders, then live status, fill the column beside the settings card.
                VStack(spacing: 12) {
                    folderRow("Text inbox", path: monitor.configuration.inputPath, input: true)
                    folderRow("Audio folder", path: monitor.configuration.outputPath, input: false)
                    if let error = monitor.errorMessage {
                        HStack(alignment: .top) {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                            Text(error).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button { monitor.errorMessage = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                                .accessibilityLabel("Dismiss error")
                        }.padding(14).background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    }
                    activity
                }.frame(maxWidth: .infinity, alignment: .leading)
                settings
            }
            history.frame(minHeight: 150).card()
        }.padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 24).onAppear { monitor.refreshLoginStatus() }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(text: "Automatic narration settings")
            VStack(alignment: .leading, spacing: 12) {
                if !monitor.engine.voices.isEmpty {
                    Picker("Voice", selection: Binding(get: { monitor.configuration.voice }, set: { monitor.setVoice($0) })) {
                        ForEach(monitor.engine.voices) { voice in Text(voice.name).tag(voice.id) }
                    }.accessibilityIdentifier("automaticVoicePicker")
                } else if let error = monitor.engine.connectionError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Try Again") { monitor.reconnectEngine() }.disabled(monitor.engine.busy)
                    }
                } else { Text("Connecting the included voices…").foregroundStyle(.secondary) }
                HStack {
                    Text("Pace")
                    Slider(value: Binding(get: { monitor.configuration.speed }, set: { monitor.setSpeed($0) }), in: 0.5...2, step: 0.1)
                        .accessibilityLabel("Automatic narration pace")
                    Text(monitor.configuration.speed.formatted(.number.precision(.fractionLength(1))) + "×")
                        .monospacedDigit().frame(width: 40)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Picker("Cover style", selection: Binding(get: { monitor.configuration.coverStyle ?? .automatic }, set: { monitor.setCoverStyle($0) })) {
                        ForEach(FallbackCoverStyle.allCases) { style in Text(style.title).tag(style) }
                    }.accessibilityIdentifier("automaticCoverStylePicker")
                    Text("For files without a cover · M4B, one chapter per text file")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.disabled(!monitor.storageHealthy)
            Divider()
            Toggle("Launch BookVoiced at login", isOn: Binding(get: { monitor.launchAtLogin }, set: { monitor.setLaunchAtLogin($0) }))
            if monitor.loginNeedsApproval {
                Button("Allow BookVoiced in Login Items…", action: SMAppService.openSystemSettingsLoginItems)
            }
            Text("Runs from the menu bar when this window is closed. The queue catches up after sleep or relaunch.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .help("The Mac must be awake to begin new conversions.")
        }.padding(18).frame(width: 360, alignment: .leading).card()
    }

    private var activity: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: monitor.isProcessing ? "waveform" : "checkmark.circle")
                .foregroundStyle(monitor.configuration.enabled || monitor.isProcessing ? Theme.accent : Color.secondary)
            VStack(alignment: .leading, spacing: 4) {
                if monitor.isProcessing {
                    Text(monitor.activityTitle)
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(monitor.activityDetail).font(.system(size: 12)).lineLimit(2)
                if let lastScan = monitor.lastSuccessfulScan {
                    HStack(spacing: 4) {
                        Text("Last successful check:")
                        Text(lastScan, style: .time)
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if monitor.isProcessing {
                if !monitor.isSaving, let progress = monitor.engine.progress {
                    ProgressView(value: progress).tint(Theme.accent).frame(width: 100)
                }
                else { ProgressView().controlSize(.small) }
                Button("Cancel Current", action: monitor.cancelActive)
                    .disabled(!monitor.engine.busy || monitor.engine.activity == .cancelling)
            }
            if monitor.failedCount > 0 {
                Text("\(monitor.failedCount) need attention").font(.caption).foregroundStyle(.orange)
            }
        }.padding(.horizontal, 6).padding(.top, 4)
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Eyebrow(text: "Queue & history"); Spacer(); Text("\(monitor.jobs.count) files").font(.caption).foregroundStyle(.secondary) }.padding(16)
            Divider()
            if monitor.jobs.isEmpty {
                emptyHistory
            } else {
                List(monitor.jobs.reversed()) { job in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: job.state == .completed ? "checkmark.circle.fill" : job.state == .failed ? "exclamationmark.circle" : "waveform")
                            .foregroundStyle(job.state == .failed ? Color.orange : Theme.accent).padding(.top, 3)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(job.sourceName).fontWeight(.medium)
                            Text(job.message ?? job.completedPath ?? "\(voiceName(job.voice)) · \(job.speed.formatted())×")
                                .font(.callout).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                            if let characters = job.characterCount {
                                ListeningEstimate(characters: characters, speed: job.speed)
                            }
                        }
                        Spacer()
                        Text(job.state.rawValue.capitalized).font(.caption).foregroundStyle(.secondary)
                        if job.state == .failed { Button("Retry") { monitor.retry(job.id) } }
                        if job.state == .completed { Button("Show in Finder") { monitor.reveal(job) } }
                    }.padding(.vertical, 10)
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }.frame(maxHeight: .infinity)
    }

    private var emptyHistory: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(Theme.accent.opacity(0.08)).frame(width: 142, height: 94)
                Image(systemName: "tray.full.fill").font(.system(size: 48, weight: .light)).foregroundStyle(Theme.accent.opacity(0.8))
                Image(systemName: "waveform").font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.surface).offset(y: 6)
            }.padding(.bottom, 2).accessibilityHidden(true)
            Text(monitor.configuration.enabled ? "Your listening inbox is ready" : "Make space for your next listen")
                .font(.system(size: 18, weight: .semibold))
            Text(monitor.configuration.enabled ? "Save a .txt file into your inbox to start converting." :
                    (monitor.configuration.configured ? "Turn on Monitor Folder at the top of the window to create audiobooks automatically." :
                        "Choose your folders, then turn on monitoring to create audiobooks automatically."))
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if monitor.configuration.inputPath.isEmpty {
                Button("Choose Text Inbox…") { monitor.chooseFolder(input: true) }.disabled(!monitor.canConfigure)
            } else if monitor.configuration.outputPath.isEmpty {
                Button("Choose Audio Folder…") { monitor.chooseFolder(input: false) }.disabled(!monitor.canConfigure)
            } else if monitor.configuration.enabled {
                Button("Open Text Inbox") { monitor.revealFolder(input: true) }
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func voiceName(_ id: String) -> String {
        monitor.engine.voices.first { $0.id == id }?.name ?? id
    }

    private func folderRow(_ title: String, path: String, input: Bool) -> some View {
        HStack(spacing: 16) {
            Image(systemName: input ? "tray.and.arrow.down.fill" : "folder.fill")
                .font(.system(size: 27, weight: .medium)).foregroundStyle(Theme.accent)
                .frame(width: 56, height: 56).background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(path.isEmpty ? "Not connected" : (input && monitor.configuration.enabled ? "Monitoring" : "Connected"))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(path.isEmpty ? Color.secondary : Theme.accent)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Theme.accent.opacity(path.isEmpty ? 0.04 : 0.10), in: Capsule())
                }
                if path.isEmpty {
                    Text(input ? "Choose where text files arrive" : "Choose where audiobooks are saved")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Button { monitor.revealFolder(input: input) } label: {
                        Text(path).font(.callout).lineLimit(2).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain).foregroundStyle(.secondary).help(path)
                }
            }
            Spacer(minLength: 4)
            Button(path.isEmpty ? "Choose…" : "Change…") { monitor.chooseFolder(input: input) }
                .disabled(!monitor.canConfigure)
        }.padding(16).frame(maxWidth: .infinity, minHeight: 104, alignment: .leading).card()
    }
}
