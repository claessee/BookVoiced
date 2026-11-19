import AppKit
import Foundation
import Observation

struct ReleaseVersion: Comparable {
    private let components: [Int]

    init?(_ value: String) {
        let version = value.hasPrefix("v") ? String(value.dropFirst()) : value
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              parts.allSatisfy({ Int($0) != nil }) else { return nil }
        components = parts.compactMap { Int($0) } + Array(repeating: 0, count: 3 - parts.count)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }
}

@MainActor
@Observable
final class UpdateChecker {
    private(set) var checking = false
    /// A newer release found by any check; shown as a menu item rather than interrupting.
    private(set) var availableVersion: String? {
        didSet { UserDefaults.standard.set(availableVersion, forKey: availableKey) }
    }
    @ObservationIgnored private let apiURL = URL(string: "https://api.github.com/repos/claessee/BookVoiced/releases/latest")!
    @ObservationIgnored private let releasesURL = URL(string: "https://github.com/claessee/BookVoiced/releases/latest")!
    /// The earliest time for the next automatic check: a day after success, a few hours after failure.
    @ObservationIgnored private let nextCheckKey = "nextUpdateCheck"
    @ObservationIgnored private var schedule: Task<Void, Never>?
    @ObservationIgnored private let availableKey = "availableUpdateVersion"

    init() {
        // Keep showing a release found by an earlier check until it is installed or superseded.
        if let saved = UserDefaults.standard.string(forKey: availableKey), let latest = ReleaseVersion(saved),
           let current = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap(ReleaseVersion.init),
           latest > current {
            availableVersion = saved
        } else {
            UserDefaults.standard.removeObject(forKey: availableKey)
        }
    }

    func start() {
        checkIfDue()
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                self?.checkIfDue()
            }
        }
    }

    private func checkIfDue() {
        let next = UserDefaults.standard.object(forKey: nextCheckKey) as? Date ?? .distantPast
        if Date() >= next { check(manual: false) }
    }

    private func scheduleNextCheck(after interval: TimeInterval) {
        UserDefaults.standard.set(Date().addingTimeInterval(interval), forKey: nextCheckKey)
    }

    func check(manual: Bool) {
        guard !checking else { return }
        checking = true
        Task {
            defer { checking = false }
            do {
                var request = URLRequest(url: apiURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw UpdateError.unavailable }
                let release = try JSONDecoder().decode(Release.self, from: data)
                guard let latest = ReleaseVersion(release.tag_name),
                      let currentString = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                      let current = ReleaseVersion(currentString) else { throw UpdateError.unavailable }
                scheduleNextCheck(after: 24 * 60 * 60)
                if latest > current {
                    availableVersion = release.tag_name
                    // Only a check the user asked for interrupts; automatic checks update the menu item.
                    guard manual else { return }
                    let alert = NSAlert()
                    alert.messageText = "BookVoiced \(release.tag_name) is available"
                    alert.informativeText = "You have version \(currentString). Open the GitHub release page to review and download the update."
                    alert.addButton(withTitle: "View Release")
                    alert.addButton(withTitle: "Later")
                    if alert.runModal() == .alertFirstButtonReturn { openReleasePage() }
                } else {
                    availableVersion = nil
                    guard manual else { return }
                    showMessage("BookVoiced is up to date", "You have version \(currentString).")
                }
            } catch {
                scheduleNextCheck(after: 4 * 60 * 60)
                if manual {
                    showMessage("Couldn’t check for updates", "Check your internet connection and try again. Updates will be available once the BookVoiced GitHub repository and a release are public.")
                }
            }
        }
    }

    func openReleasePage() {
        NSWorkspace.shared.open(releasesURL)
    }

    private func showMessage(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private struct Release: Decodable { let tag_name: String }
    private enum UpdateError: Error { case unavailable }
}
