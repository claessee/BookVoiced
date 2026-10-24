import SwiftUI

struct BookVoicedWindow: View {
    @ObservedObject var model: BookVoicedModel
    @ObservedObject var monitor: WatchFolderService
    @State private var dropTargeted = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Workspace", selection: $model.showAutomaticNarration) {
                    Text("Convert a file or text").tag(false)
                    Text("Automatic narration").tag(true)
                }.pickerStyle(.segmented).frame(width: 380)
                Spacer()
                Text("BookVoiced keeps running in the menu bar").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 24).padding(.top, 20)
            if model.showAutomaticNarration { AutomaticNarrationView(monitor: monitor) }
            else { manualWorkspace }
        }.background(Theme.canvas).frame(minWidth: 1000, minHeight: 750)
            .sheet(isPresented: $model.showTextEditor) { TextImportView(model: model) }
    }

    private var manualWorkspace: some View {
        VStack(spacing: 18) {
            HStack {
                HStack(spacing: 10) {
                    Image(systemName: "book.pages").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.accent)
                    Text("BookVoiced").font(.system(size: 19, weight: .semibold))
                }
                Spacer()
                Label("Local by design", systemImage: "lock.shield").font(.system(size: 11)).foregroundStyle(.secondary)
                Button { model.showEngineSetup = true } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).help("Local engine settings").disabled(model.busy)
            }.padding(.horizontal, 4)
            if model.sourceURL != nil {
                BookHeaderView(model: model).id(model.sourceURL)
                HStack(alignment: .top, spacing: 18) {
                    BookInspectorView(model: model).frame(maxHeight: .infinity)
                    NarrationPanel(model: model)
                }.frame(maxHeight: .infinity)
            } else {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity).card()
            }
            StatusView(model: model).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        }
        .padding(24).background(Theme.canvas)
        .frame(minWidth: 1000, minHeight: 750)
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
        VStack(spacing: 22) {
            Image("BrandIcon").resizable().scaledToFit().frame(width: 104, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 24)).shadow(color: .black.opacity(0.09), radius: 10, y: 5)
            VStack(spacing: 10) {
                Text("Your words. A new voice.").font(.system(size: 34, weight: .medium, design: .serif))
                Text("Turn an EPUB, a text file, or pasted text into an audiobook.\nChoose a voice, find your pace, and take the words with you.")
                    .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(5)
            }
            HStack(spacing: 12) {
            Button(action: model.chooseBook) { Label("Open EPUB or Text…", systemImage: "plus").padding(.horizontal, 12) }
                .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.busy).accessibilityIdentifier("chooseBookButton")
            Button { model.showTextEditor = true } label: { Label("Paste Text…", systemImage: "doc.on.clipboard") }
                .controlSize(.large).disabled(model.busy || !model.engineReady).accessibilityIdentifier("pasteTextButton")
            }
            Text("or drop an EPUB or .txt file here").font(.caption).foregroundStyle(.tertiary)
            HStack(spacing: 34) {
                workflowStep("1", "Inspect your book")
                workflowStep("2", "Choose your voice")
                workflowStep("3", "Create & listen")
            }.padding(.top, 20)
            Text("EPUB & plain text · English voices · Narration runs on your Mac")
                .font(.system(size: 11)).foregroundStyle(.tertiary).padding(.top, 12)
            if !model.engineReady {
                Button("Connect Local Engine…") { model.showEngineSetup = true }.disabled(model.busy)
            }
        }.padding(40)
    }

    private func workflowStep(_ number: String, _ label: String) -> some View {
        HStack(spacing: 8) {
            Text(number).font(.system(size: 11, weight: .medium)).frame(width: 23, height: 23)
                .background(Theme.accent.opacity(0.09), in: Circle()).foregroundStyle(Theme.accent)
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

struct EngineSetupView: View {
    @ObservedObject var model: BookVoicedModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Local engine", systemImage: "desktopcomputer").font(.system(size: 23, weight: .medium))
            Text(model.usesBundledEngine ? "Python, FFmpeg, and all English voice models are included in BookVoiced. Narration works offline." : "Connect BookVoiced to your prepared converter folder. Your voices, models, and resumable speech chunks stay there.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !model.usesBundledEngine { Text("Choose the epub-to-m4b folder containing .venv. If it is not prepared yet, run setup.sh in that folder first. FFmpeg and ffprobe are also required.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let root = model.engineRoot {
                Text(root.path).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
            }
            if let error = model.errorMessage { Text(error).font(.caption).foregroundStyle(.orange).textSelection(.enabled) }
            Text(model.usesBundledEngine ? "Previews and resumable jobs are saved in this folder. The application and its models stay unchanged." : "The first narration downloads the voice model if needed. Book text is processed locally.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if EngineConfiguration.hasBundledEngine && !model.usesBundledEngine {
                    Button("Use Included Engine") { model.connectEngine(EngineConfiguration.defaultDataRoot, bundled: true) }.disabled(model.busy)
                }
                if !model.usesBundledEngine { Button("Choose Engine Folder…", action: model.chooseEngine).disabled(model.busy) }
                if model.operation == .connecting { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(model.busy)
            }
        }.padding(28).frame(width: 460)
    }
}
