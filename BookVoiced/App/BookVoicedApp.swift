import AppKit
import SwiftUI
import UserNotifications

@main
struct BookVoicedApp: App {
    @NSApplicationDelegateAdaptor(BookVoicedDelegate.self) private var delegate
    var body: some Scene {
        MenuBarExtra("BookVoiced", systemImage: "book.pages") {
            BookVoicedMenu(model: delegate.model, monitor: delegate.monitor, updater: delegate.updater, showWorkspace: delegate.showWindow)
        }
        .commands {
            BookVoicedCommands(model: delegate.model, updater: delegate.updater, showWorkspace: delegate.showWindow)
        }
    }
}

struct BookVoicedCommands: Commands {
    let model: BookVoicedModel
    let updater: UpdateChecker
    let showWorkspace: (Bool) -> Void

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            UpdateMenuItem(updater: updater)
        }
        CommandGroup(replacing: .newItem) {
            Button("Open EPUB or Text…") { showWorkspace(false); model.chooseBook() }
                .keyboardShortcut("o").disabled(model.busy)
            Button("Paste Text…") { showWorkspace(false); model.showTextEditor = true }
                .keyboardShortcut("n").disabled(model.busy || !model.engineReady)
        }
    }
}

@MainActor
final class BookVoicedDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = BookVoicedModel()
    lazy var monitor = WatchFolderService(manual: model)
    let updater = UpdateChecker()
    let notifier = CompletionNotifier()
    private var workspaceWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        notifier.onOpen = { [weak self] automatic in self?.showWindow(automatic) }
        notifier.isWorkspaceFrontmost = { [weak self] in
            NSApp.isActive && self?.workspaceWindow?.isVisible == true && self?.workspaceWindow?.isMiniaturized == false
        }
        notifier.install()
        model.notifier = notifier
        monitor.notifier = notifier
        monitor.start()
        showWindow(false)
        updater.start()
    }

    func showWindow(_ automatic: Bool) {
        model.showAutomaticNarration = automatic
        if workspaceWindow == nil {
            let minimum = BookVoicedWindow.minimumSize
            let visible = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1100, height: 760)
            let size = NSSize(width: max(minimum.width, min(1100, visible.width - 40)),
                              height: max(minimum.height, min(760, visible.height - 40)))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "BookVoiced"
            window.identifier = NSUserInterfaceItemIdentifier("bookvoiced")
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.delegate = self
            // The hosting view sets the window's minimum size from BookVoicedWindow.minimumSize.
            let hosting = NSHostingView(rootView: BookVoicedWindow(model: model, monitor: monitor))
            // The workspace's SwiftUI toolbar (mode switch and monitoring status) becomes the window toolbar.
            hosting.sceneBridgingOptions = [.toolbars]
            window.contentView = hosting
            window.center()
            // Renamed when the default size changed, so earlier saved frames are not reused.
            window.setFrameAutosaveName("BookVoicedWorkspace2")
            workspaceWindow = window
        }
        // A visible workspace behaves like a regular app: Dock icon, Cmd-Tab and the app menu.
        NSApp.setActivationPolicy(.regular)
        workspaceWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === workspaceWindow else { return }
        // Back to a menu-bar app; monitoring continues.
        NSApp.setActivationPolicy(.accessory)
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

struct UpdateMenuItem: View {
    let updater: UpdateChecker

    var body: some View {
        if let version = updater.availableVersion {
            Button("Update Available: BookVoiced \(version)…") { updater.openReleasePage() }
        } else {
            Button(updater.checking ? "Checking for Updates…" : "Check for Updates…") { updater.check(manual: true) }
                .disabled(updater.checking)
        }
    }
}

/// What a finished narration reports, independent of how it is shown.
struct NarrationNotice: Equatable {
    let title: String
    let body: String
    let succeeded: Bool
    let automatic: Bool
}

@MainActor
protocol NarrationNotifying: AnyObject {
    /// Called when a conversion starts, while the user is likely present to answer the permission prompt.
    func prepare()
    func post(_ notice: NarrationNotice)
}

/// Local notifications for conversions that finish while the workspace is closed or in the background.
@MainActor
final class CompletionNotifier: NSObject, NarrationNotifying, UNUserNotificationCenterDelegate {
    var onOpen: ((Bool) -> Void)?
    var isWorkspaceFrontmost: () -> Bool = { false }
    private var requested = false

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    func prepare() {
        guard !requested else { return }
        requested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(_ notice: NarrationNotice) {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.sound = .default
        content.userInfo = ["automatic": notice.automatic]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // The workspace already shows the result when it is in front; keep a record in Notification Center.
        await MainActor.run { isWorkspaceFrontmost() } ? [.list] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let automatic = response.notification.request.content.userInfo["automatic"] as? Bool ?? false
        await MainActor.run { onOpen?(automatic) }
    }
}
