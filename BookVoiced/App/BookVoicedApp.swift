import AppKit
import SwiftUI

@main
struct BookVoicedApp: App {
    @NSApplicationDelegateAdaptor(BookVoicedDelegate.self) private var delegate
    var body: some Scene {
        MenuBarExtra("BookVoiced", systemImage: "book.pages") {
            BookVoicedMenu(model: delegate.model, monitor: delegate.monitor, updater: delegate.updater, showWorkspace: delegate.showWindow)
        }
        .commands {
            BookVoicedCommands(model: delegate.model, showWorkspace: delegate.showWindow)
        }
    }
}

struct BookVoicedCommands: Commands {
    let model: BookVoicedModel
    let showWorkspace: (Bool) -> Void

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open EPUB or Text…") { showWorkspace(false); model.chooseBook() }
                .keyboardShortcut("o").disabled(model.busy)
            Button("Paste Text…") { showWorkspace(false); model.showTextEditor = true }
                .keyboardShortcut("n").disabled(model.busy || !model.engineReady)
        }
    }
}

@MainActor
final class BookVoicedDelegate: NSObject, NSApplicationDelegate {
    let model = BookVoicedModel()
    lazy var monitor = WatchFolderService(manual: model)
    let updater = UpdateChecker()
    private var workspaceWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        monitor.start()
        showWindow(false)
        updater.start()
    }

    func showWindow(_ automatic: Bool) {
        model.showAutomaticNarration = automatic
        if workspaceWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 840),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "BookVoiced"
            window.identifier = NSUserInterfaceItemIdentifier("bookvoiced")
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 1000, height: 820)
            window.contentView = NSHostingView(rootView: BookVoicedWindow(model: model, monitor: monitor))
            window.center()
            window.setFrameAutosaveName("BookVoicedWorkspace")
            workspaceWindow = window
        }
        workspaceWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        showWindow(false)
        model.openBook(url)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(model.showAutomaticNarration)
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if monitor.isSaving && model.operation != .saving {
            showAlert("An automatic audiobook is being saved.",
                      "Please wait for saving to finish before quitting. It continues in the background.")
            return .terminateCancel
        }
        if model.busy {
            guard model.requestQuit() else { return .terminateCancel }
        } else if monitor.isProcessing {
            let alert = NSAlert()
            alert.messageText = "Stop automatic narration and quit?"
            alert.informativeText = "The queue and completed speech chunks are kept. Unfinished work resumes the next time BookVoiced runs."
            alert.addButton(withTitle: "Stop and Quit"); alert.addButton(withTitle: "Keep Running")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        Task {
            let stopped = await Self.stopForQuit(model: model, monitor: monitor)
            if !stopped {
                showAlert("BookVoiced could not stop in time.",
                          "Narration or saving is still finishing. Try quitting again in a moment.")
            }
            sender.reply(toApplicationShouldTerminate: stopped)
        }
        return .terminateLater
    }

    private func showAlert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    static func stopForQuit(model: BookVoicedModel, monitor: WatchFolderService) async -> Bool {
        monitor.stopForQuit()
        model.stopPreview()
        model.cancel()
        let deadline = ContinuousClock.now + .seconds(5)
        let escalation = ContinuousClock.now + .seconds(2)
        while model.busy || monitor.isProcessing || monitor.engine.busy {
            if ContinuousClock.now >= escalation {
                model.forceStop()
                monitor.forceStop()
            }
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
