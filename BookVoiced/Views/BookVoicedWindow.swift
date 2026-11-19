import SwiftUI

struct BookVoicedWindow: View {
    /// The one minimum content size for the workspace, shared with the hosting window.
    /// It fits a 13-inch MacBook Air at its larger-text display setting.
    static let minimumSize = NSSize(width: 960, height: 640)

    @Bindable var model: BookVoicedModel
    let monitor: WatchFolderService
    @State private var dropTargeted = false
    @State private var confirmClosePastedText = false
    var body: some View {
        Group {
            if model.showAutomaticNarration { AutomaticNarrationView(monitor: monitor) }
            else { manualWorkspace }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .background(Theme.canvas.ignoresSafeArea()).tint(Theme.controlAccent)
        .toolbar { WorkspaceToolbar(model: model, monitor: monitor) }
            .sheet(isPresented: $model.showTextEditor) { TextImportView(model: model) }
            .alert("Close pasted text?", isPresented: $confirmClosePastedText) {
                Button("Close Text", role: .destructive) { model.closeBook() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Pasted text is not saved as a document. Save a copy elsewhere if you want to keep it.")
            }
    }

    private var manualWorkspace: some View {
        VStack(spacing: 18) {
            HStack(alignment: .center) {
                WorkspaceModeHeading(title: "Create an audiobook", detail: "Choose a file or text, then pick a voice and pace.")
                Spacer()
                if model.sourceURL != nil {
                    Button {
                        if model.sourceIsPastedText { confirmClosePastedText = true }
                        else { model.closeBook() }
                    } label: {
                        Label("Back to Start", systemImage: "chevron.left")
                    }.disabled(model.busy).accessibilityIdentifier("backToStartButton")
                }
            }
            if model.sourceURL != nil {
                BookHeaderView(model: model).id(model.sourceURL)
                HStack(alignment: .top, spacing: 18) {
                    BookInspectorView(model: model).frame(maxHeight: .infinity)
                    NarrationPanel(model: model)
                }.frame(maxHeight: .infinity)
            } else {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LinearGradient(colors: [Theme.surface, Theme.paper, Theme.heroTint], startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.hairline, lineWidth: 1))
            }
            StatusView(model: model).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        }
        .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 20)
        .overlay {
            if dropTargeted { RoundedRectangle(cornerRadius: 16).stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8])).padding(12).allowsHitTesting(false) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard !model.busy, let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in model.openBook(url) }
            }
            return true
        }
        .sheet(isPresented: $model.showEngineSetup) { EngineSetupView(model: model) }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image("BrandIcon").resizable().scaledToFit().frame(width: 110, height: 110)
                .shadow(color: .black.opacity(0.16), radius: 14, y: 8)
                .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text("Your words. A new voice.").font(.system(size: 36, weight: .medium, design: .serif))
                Text("Turn an EPUB, a text file, or pasted text into an audiobook.\nChoose a voice, find your pace, and take the words with you.")
                    .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(5)
            }
            HStack(spacing: 12) {
            Button(action: model.chooseBook) { Label("Open EPUB or Text…", systemImage: "plus").padding(.horizontal, 12) }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy).accessibilityIdentifier("chooseBookButton")
            Button { model.showTextEditor = true } label: { Label("Paste Text…", systemImage: "doc.on.clipboard") }
                .controlSize(.large).disabled(model.busy || !model.engineReady).accessibilityIdentifier("pasteTextButton")
            }
            Text("or drop an EPUB or .txt file here").font(.callout).foregroundStyle(.secondary)
            automaticShortcut
            Text("EPUB & plain text · English voices · Narration runs on your Mac")
                .font(.caption).foregroundStyle(.secondary)
            Text("Close this window to keep BookVoiced running in the menu bar.")
                .font(.caption).foregroundStyle(.secondary)
            if !model.engineReady {
                Button("Connect Local Engine…") { model.showEngineSetup = true }.disabled(model.busy)
            }
        }.padding(26)
    }

    private var automaticShortcut: some View {
        Button { model.showAutomaticNarration = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 17))
                    .foregroundStyle(Theme.accent).frame(width: 36, height: 36)
                    .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Automatic narration").font(.system(size: 12, weight: .semibold))
                    Text(monitor.configuration.configured ? "Open your watched folder and queue" : "Set up a folder for new text")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
        }.buttonStyle(.plain).frame(maxWidth: 450).accessibilityIdentifier("automaticShortcut")
    }
}

struct WorkspaceToolbar: ToolbarContent {
    @Bindable var model: BookVoicedModel
    let monitor: WatchFolderService

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Workspace mode", selection: $model.showAutomaticNarration) {
                Text("Convert a file or text").tag(false)
                Text("Automatic narration").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 340)
        }
        ToolbarItem(placement: .primaryAction) {
            MonitorStatus(monitor: monitor, showsSwitch: model.showAutomaticNarration)
        }
    }
}

/// Monitoring status for the toolbar. The switch appears only in Automatic Narration;
/// in the manual workspace the status alone is shown.
struct MonitorStatus: View {
    let monitor: WatchFolderService
    let showsSwitch: Bool

    private var statusColor: Color {
        if monitor.errorMessage != nil { return .orange }
        return monitor.configuration.enabled ? Theme.controlAccent : .secondary
    }

    private var statusText: String {
        if monitor.errorMessage != nil { return "Needs attention" }
        if monitor.configuration.enabled { return "Monitoring on" }
        return monitor.configuration.configured ? "Monitoring paused" : "Monitoring not set up"
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Circle().fill(statusColor).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(statusText)
                Text("·")
                Text("\(monitor.pendingCount) pending").accessibilityIdentifier("pendingCount")
            }.font(.callout).foregroundStyle(statusColor)
            if showsSwitch {
                Toggle("Monitor folder", isOn: Binding(get: { monitor.configuration.enabled }, set: { monitor.setEnabled($0) }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
                    .disabled(!monitor.canEnable && !monitor.configuration.enabled)
                    .accessibilityIdentifier("monitorFolderToggle")
                    .help(monitor.canEnable ? "Monitor the text inbox" : "Choose a text inbox and audio folder first")
            }
        }.padding(.horizontal, 8).fixedSize()
    }
}

struct WorkspaceModeHeading: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 26, weight: .medium, design: .serif))
            Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EngineSetupView: View {
    let model: BookVoicedModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Local engine", systemImage: "desktopcomputer").font(.system(size: 23, weight: .medium))
            Text("Python, FFmpeg, and all English voice models are included in BookVoiced. Narration works offline.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(model.engineRoot.path).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
            if model.engineReady {
                Label("\(model.voices.count) voices ready", systemImage: "checkmark.circle").foregroundStyle(Theme.accent)
            } else if let error = model.errorMessage {
                Text(error).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
            Text("Previews and resumable jobs are saved in this folder. The application and its models stay unchanged.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if !model.engineReady {
                    Button("Try Again", action: model.connectEngine).disabled(model.busy)
                }
                if model.operation == .connecting { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(model.operation == .connecting)
            }
        }.padding(28).frame(width: 460)
    }
}
