import AppKit
import SwiftUI

final class BrowserManager: ObservableObject {
    static let shared = BrowserManager()

    @Published var browsers: [Browser] = []
    @Published var currentDefault: String?

    private let selfBundleID = "com.browsar.app"
    private var isChanging = false

    init() {
        refresh()
    }

    func refresh() {
        browsers = detectBrowsers()
        currentDefault = currentDefaultBrowser()
    }

    func setDefault(_ browser: Browser) {
        guard !isChanging, browser.bundleID != currentDefault else { return }
        isChanging = true

        // macOS shows one confirmation prompt per scheme change. Change https first
        // (this is what the OS prompt is about), then only touch http if the system
        // did not already carry it over, so the user isn't asked twice.
        NSWorkspace.shared.setDefaultApplication(
            at: browser.url, toOpenURLsWithScheme: "https"
        ) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.isChanging = false }
                if error != nil {
                    // User cancelled or the change failed; reflect the real state.
                    self.currentDefault = self.currentDefaultBrowser()
                    return
                }
                if self.defaultBrowser(forScheme: "http") != browser.bundleID {
                    LSSetDefaultHandlerForURLScheme("http" as CFString, browser.bundleID as CFString)
                }
                self.currentDefault = self.currentDefaultBrowser()
            }
        }
    }

    func forwardURL(_ url: URL) {
        guard let defaultID = currentDefault,
              let browser = browsers.first(where: { $0.bundleID == defaultID }) else {
            NSWorkspace.shared.open(url)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([url], withApplicationAt: browser.url, configuration: config)
    }

    // MARK: - Private

    private func detectBrowsers() -> [Browser] {
        guard let appURLs = LSCopyApplicationURLsForURL(
            URL(string: "https://example.com")! as CFURL, .all
        )?.takeRetainedValue() as? [URL] else {
            return []
        }

        // Launch Services can return several copies of the same app (e.g. in
        // /Applications and ~/Downloads or a mounted DMG). Keep one per bundle ID,
        // preferring /Applications.
        var byID: [String: Browser] = [:]
        for appURL in appURLs {
            guard let bundle = Bundle(url: appURL),
                  let bundleID = bundle.bundleIdentifier,
                  bundleID.lowercased() != selfBundleID,
                  isBrowser(bundle) else {
                continue
            }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? appURL.deletingPathExtension().lastPathComponent
            let candidate = Browser(bundleID: bundleID, name: name, url: appURL)
            if let existing = byID[bundleID] {
                let existingInApps = existing.url.path.hasPrefix("/Applications/")
                let candidateInApps = candidate.url.path.hasPrefix("/Applications/")
                if candidateInApps && !existingInApps { byID[bundleID] = candidate }
            } else {
                byID[bundleID] = candidate
            }
        }
        return byID.values
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Many non-browsers (iTerm2, mail clients, Electron apps) register for http/https.
    /// Real browsers also declare the `file` scheme, since they open local files, so we
    /// require it. If a legitimate browser is ever missing from the menu, check that its
    /// Info.plist CFBundleURLTypes includes "file".
    private func isBrowser(_ bundle: Bundle) -> Bool {
        guard let urlTypes = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
            return false
        }
        return urlTypes.contains { type in
            (type["CFBundleURLSchemes"] as? [String])?.contains { $0.lowercased() == "file" } ?? false
        }
    }

    private func currentDefaultBrowser() -> String? {
        defaultBrowser(forScheme: "https")
    }

    private func defaultBrowser(forScheme scheme: String) -> String? {
        guard let url = URL(string: "\(scheme)://example.com"),
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: url),
              let bundle = Bundle(url: appURL) else {
            return nil
        }
        return bundle.bundleIdentifier
    }
}
