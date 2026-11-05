import AppKit
import Foundation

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
final class UpdateChecker: ObservableObject {
    @Published private(set) var checking = false
    private let apiURL = URL(string: "https://api.github.com/repos/claessee/BookVoiced/releases/latest")!
    private let releasesURL = URL(string: "https://github.com/claessee/BookVoiced/releases/latest")!
    private let lastCheckKey = "lastUpdateCheck"
    private var timer: Timer?

    func start() {
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
    }

    private func checkIfDue() {
        let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date ?? .distantPast
        if Date().timeIntervalSince(last) >= 24 * 60 * 60 { check(manual: false) }
    }

    func check(manual: Bool) {
        guard !checking else { return }
        checking = true
        UserDefaults.standard.set(Date(), forKey: lastCheckKey)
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
                if latest > current {
                    let alert = NSAlert()
                    alert.messageText = "BookVoiced \(release.tag_name) is available"
                    alert.informativeText = "You have version \(currentString). Open the GitHub release page to review and download the update."
                    alert.addButton(withTitle: "View Release")
                    alert.addButton(withTitle: "Later")
                    if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(releasesURL) }
                } else if manual {
                    showMessage("BookVoiced is up to date", "You have version \(currentString).")
                }
            } catch {
                if manual {
                    showMessage("Couldn’t check for updates", "Check your internet connection and try again. Updates will be available once the BookVoiced GitHub repository and a release are public.")
                }
            }
        }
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
