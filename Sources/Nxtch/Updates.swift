import Combine
import Foundation

// The only file in nxtch that goes online. build.sh refuses to build if any other file uses a
// networking API, so this stays true.
//
// What it does, all of it:
//   - Nothing, unless you turn on "Check for Updates". It is off until you do. Off means off:
//     no request is ever made, not at launch, not from the About window.
//   - On: one GET to api.github.com for the latest release of skyphose/nxtch, when you turn it
//     on, then at most once a day, and when you press Check Now.
//   - The request carries no cookie, no token and no identifier. Its User-Agent is the word
//     "nxtch": not the version, not the Mac. GitHub sees what any web request shows it, your IP
//     address and the time.
//   - From the answer nxtch reads one field, the version number, and checks it is only digits
//     and dots. It follows no redirect and opens no address the answer contains.
//   - It never downloads or installs anything. A newer version is a line of text and a link
//     that opens the releases page in your browser.
//   - Turning it off cancels a check in flight and forgets when it last checked and what it saw.

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    /// The one address nxtch ever asks. A constant: nothing can point it elsewhere.
    nonisolated static let endpoint = URL(string: "https://api.github.com/repos/skyphose/nxtch/releases/latest")!
    /// At most one automatic check in this long.
    nonisolated static let interval: TimeInterval = 24 * 3600
    /// A release's JSON is a few KB. Anything far bigger isn't one.
    nonisolated static let maxBytes = 512 * 1024

    enum Status: Equatable {
        case off
        case notYet
        case checking
        case upToDate(Date)
        case available(String, Date)
        case failed(Date)
    }

    /// The opt-in. False until the user turns it on, and nothing in this file runs while false.
    @Published var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            d.set(enabled, forKey: Key.enabled)
            if enabled {
                status = .notYet
                start()
                check()
            } else {
                stop()
            }
        }
    }

    @Published private(set) var status: Status = .off

    /// The newer version, when the last check found one.
    var available: String? { if case .available(let v, _) = status { return v } else { return nil } }

    private enum Key {
        static let enabled = "checkForUpdates"
        static let last = "updateLastChecked"
        static let latest = "updateLatestSeen"
    }

    private let d = UserDefaults.standard
    private var timer: Timer?
    private var task: URLSessionDataTask?
    private let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    private init() {
        enabled = d.bool(forKey: Key.enabled)   // false when never set
        guard enabled else { return }
        // What the last check saw, so the About window has something to say before the next one.
        if let last = d.object(forKey: Key.last) as? Date {
            if let seen = d.string(forKey: Key.latest), Self.isNewer(seen, than: installed) {
                status = .available(seen, last)
            } else {
                status = .upToDate(last)
            }
        } else {
            status = .notYet
        }
        start()
        if due { check() }
    }

    private var due: Bool {
        guard let last = d.object(forKey: Key.last) as? Date else { return true }
        return Date().timeIntervalSince(last) >= Self.interval || last > Date()
    }

    /// While on, look once an hour whether a day has passed. The look itself is a date compare.
    private func start() {
        timer?.invalidate()
        timer = .repeating(3600, tolerance: 600) { [weak self] in
            guard let self, self.enabled, self.due else { return }
            self.check()
        }
    }

    private func stop() {
        timer?.invalidate(); timer = nil
        task?.cancel(); task = nil
        d.removeObject(forKey: Key.last)
        d.removeObject(forKey: Key.latest)
        status = .off
    }

    /// Asks GitHub for the latest release. Does nothing while the opt-in is off.
    func check() {
        guard enabled, task == nil else { return }
        status = .checking
        var request = URLRequest(url: Self.endpoint, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        let task = Self.session.dataTask(with: request) { [weak self] data, response, _ in
            let version = Self.version(inResponse: data, status: (response as? HTTPURLResponse)?.statusCode)
            onMain { self?.finish(version) }
        }
        self.task = task
        task.resume()
        Log.notch.info("update check: asked")
    }

    private func finish(_ latest: String?) {
        task = nil
        guard enabled else { return }   // turned off while the answer was on its way
        let now = Date()
        guard let latest else {
            status = .failed(now)
            Log.notch.info("update check: no answer")
            return
        }
        d.set(now, forKey: Key.last)
        d.set(latest, forKey: Key.latest)
        status = Self.isNewer(latest, than: installed) ? .available(latest, now) : .upToDate(now)
        Log.notch.info("update check: latest=\(latest, privacy: .public) installed=\(self.installed, privacy: .public)")
    }

    /// A session that keeps nothing: no cookies, no cache, no credentials, and no redirects.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.waitsForConnectivity = false
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        c.httpAdditionalHeaders = ["User-Agent": "nxtch", "Accept": "application/vnd.github+json"]
        return URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)   // the address is fixed: an answer pointing elsewhere is dropped
        }
    }

    // MARK: Reading the answer (no network below this line)

    /// The version in GitHub's answer, or nil for anything that isn't a plain 200 with one.
    nonisolated static func version(inResponse data: Data?, status: Int?) -> String? {
        guard status == 200, let data, data.count <= maxBytes,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else { return nil }
        return version(fromTag: tag)
    }

    /// "v0.6.9" -> "0.6.9". Only digits and dots get through: two to four numbers of at most five
    /// digits. The text is shown in the app, so nothing else in a tag name may reach it.
    nonisolated static func version(fromTag tag: String) -> String? {
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let parts = v.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.count <= 5 && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        return v
    }

    /// Compares number by number, so 0.10.0 is newer than 0.9.9, and 0.7 equals 0.7.0.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
