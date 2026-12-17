import Combine
import Foundation

// The only file in nxtch that goes online. build.sh refuses to build if any other file uses a
// networking API, so this stays true.
//
// What it does, all of it:
//   - Nothing on its own. There is no switch, no schedule and no background check. nxtch goes
//     online only when you press "Check for Updates" in the About window, once per press. The
//     button says it asks GitHub, so pressing it is choosing that.
//   - A press sends one GET to api.github.com for the latest release of skyphose/nxtch.
//   - The request carries no cookie, no token and no identifier. Its User-Agent is the word
//     "nxtch": not the version, not the Mac. GitHub sees what any web request shows it, your IP
//     address and the time.
//   - From the answer nxtch reads one field, the version number, and checks it is only digits
//     and dots. It follows no redirect and opens no address the answer contains.
//   - It never downloads or installs anything. A newer version is a line of text and a link
//     that opens the releases page in your browser.
//   - Nothing is saved: not that you checked, not when, not what it saw. The answer is shown
//     until nxtch quits and is gone after.

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    /// The one address nxtch ever asks. A constant: nothing can point it elsewhere.
    nonisolated static let endpoint = URL(string: "https://api.github.com/repos/skyphose/nxtch/releases/latest")!
    /// A release's JSON is a few KB. Anything far bigger isn't one.
    nonisolated static let maxBytes = 512 * 1024

    enum Status: Equatable {
        case notAsked
        case checking
        case upToDate
        case available(String)
        case failed
    }

    /// What the last press found. Kept in memory only.
    @Published private(set) var status: Status = .notAsked

    /// The newer version, when the last press found one.
    var available: String? { if case .available(let v) = status { return v } else { return nil } }

    private var task: URLSessionDataTask?
    private let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    private init() {}

    /// Asks GitHub for the latest release, once. Called only by the Check for Updates button:
    /// nothing in nxtch calls it on a timer, at launch or in the background.
    func checkOnce() {
        guard task == nil else { return }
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
        Log.notch.notice("update check: asked, on a click")
    }

    private func finish(_ latest: String?) {
        task = nil
        guard let latest else {
            status = .failed
            Log.notch.notice("update check: no answer")
            return
        }
        status = Self.isNewer(latest, than: installed) ? .available(latest) : .upToDate
        Log.notch.notice("update check: latest=\(latest, privacy: .public) installed=\(self.installed, privacy: .public)")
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
