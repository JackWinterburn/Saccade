import FormeModel
import ImageIO
import UIKit

/// What came back from a web page. The picture is small, and made afresh, so nothing else in the page's file comes with it.
struct LinkPage: Sendable {
    var details = PageDetails()
    var picture: Data?
}

/// Looks up web pages for bookmarks. It's the only thing in the app that uses the network, and tests put something else in its place.
protocol LinkFetching: Sendable {
    func fetch(_ url: URL) async throws -> LinkPage
}

enum LinkError: LocalizedError {
    case offline, noAnswer(String), refused(String)

    var errorDescription: String? {
        switch self {
        case .offline: "This device is offline. Try again when there’s a connection."
        case .noAnswer(let host): "\(host) couldn’t be reached. It’s as it was before."
        case .refused(let host): "\(host) wouldn’t show the page to anyone who isn’t signed in, or it’s no longer there. The bookmark is as it was before."
        }
    }
}

/// Reads a page with a plain request. Apple's LinkPresentation would do it in a line, but it doesn't give the description or the
/// site's name, has no limit on size, and runs the page's scripts.
///
/// The request says nothing about who is asking: no cookies, no language, no name of the app, and nothing is kept afterwards.
struct WebLinkFetcher: LinkFetching {
    static let pageBytes = 2_000_000, pictureBytes = 8_000_000, seconds = 12.0
    /// The most a picture is across, in pixels. A card never shows it larger.
    static let pictureWidth: CGFloat = 900
    /// Stands in for the network in tests.
    var protocols: [AnyClass]?

    func fetch(_ url: URL) async throws -> LinkPage {
        guard let address = Self.cleaned(url) else { throw LinkError.noAnswer(url.host() ?? "That page") }
        let host = address.host() ?? "", session = URLSession(configuration: settings)
        defer { session.invalidateAndCancel() }
        let answer: LimitedLoad.Answer
        do {
            answer = try await LimitedLoad(limit: Self.pageBytes, takesPart: true).run(request(address, accept: "text/html,application/xhtml+xml,*/*;q=0.5"), in: session)
        } catch let error as LimitedLoad.Refusal {
            throw error == .tooLarge ? LinkError.noAnswer(host) : LinkError.refused(host)
        } catch let error as URLError where [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(error.code) {
            throw LinkError.offline
        } catch is CancellationError {
            throw CancellationError()
        } catch { throw LinkError.noAnswer(host) }

        var page = LinkPage()
        let type = answer.type?.lowercased() ?? "text/html"
        guard type.contains("html") else {
            // A link straight to a file.
            page.details.title = address.lastPathComponent == "/" ? "" : address.lastPathComponent
            if type.hasPrefix("image/"), !answer.isPart { page.picture = Self.shrunk(answer.data) }
            return page
        }
        page.details = PageDetails(html: Self.text(answer.data, answer.encoding), at: answer.url ?? address)
        try Task.checkCancellation()
        // A page without its picture is still worth having.
        if let source = page.details.picture.flatMap(Self.cleaned),
           let picture = try? await LimitedLoad(limit: Self.pictureBytes, takesPart: false).run(request(source, accept: "image/*"), in: session) { page.picture = Self.shrunk(picture.data) }
        return page
    }

    /// Over a secure connection, without a name or password, or the part after the # that's only for a browser.
    static func cleaned(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true), ["http", "https"].contains(parts.scheme?.lowercased()), parts.host?.isEmpty == false else { return nil }
        if parts.scheme?.lowercased() == "http" {
            parts.scheme = "https"
            if parts.port == 80 { parts.port = nil }
        }
        (parts.user, parts.password, parts.fragment) = (nil, nil, nil)
        return parts.url
    }

    private var settings: URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = Self.seconds
        settings.timeoutIntervalForResource = Self.seconds
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.httpCookieAcceptPolicy = .never
        settings.urlCache = nil
        settings.urlCredentialStorage = nil
        settings.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        settings.waitsForConnectivity = false
        if let protocols { settings.protocolClasses = protocols }
        return settings
    }

    private func request(_ url: URL, accept: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue(accept, forHTTPHeaderField: "Accept")
        // The system would otherwise give the languages this person reads, and the names of the app and the system.
        request.setValue("*", forHTTPHeaderField: "Accept-Language")
        request.setValue("Mozilla/5.0 (compatible; LinkPreview/1.0)", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func text(_ data: Data, _ named: String?) -> String {
        let start = String(decoding: data.prefix(2048), as: UTF8.self)
        let name = named ?? start.firstMatch(of: /charset\s*=\s*["']?\s*([A-Za-z0-9_\-:]+)/.ignoresCase()).map { String($0.1) }
        guard let name, !["utf-8", "utf8"].contains(name.lowercased()) else { return String(decoding: data, as: UTF8.self) }
        let known = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard known != kCFStringEncodingInvalidId else { return String(decoding: data, as: UTF8.self) }
        return String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(known))) ?? String(decoding: data, as: UTF8.self)
    }

    /// Nil if it isn't a picture, or claims to be an enormous one.
    static func shrunk(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Double, let height = facts[kCGImagePropertyPixelHeight] as? Double, width > 1, height > 1, width * height < 60_000_000 else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pictureWidth] as [CFString: Any]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let size = CGSize(width: small.width, height: small.height), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // What's see-through would come out black.
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { output in
            UIColor.white.setFill()
            output.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: small).draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// One request that stops as soon as there's more than wanted, whatever the server said it would send.
private final class LimitedLoad: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Refusal: Error { case tooLarge, status }

    struct Answer {
        var data: Data
        var type: String?
        var encoding: String?
        var url: URL?
        /// Cut off at the limit.
        var isPart: Bool
    }

    private let limit: Int
    /// Whether the beginning will do, as it does for a page, which says what it is at the top.
    private let takesPart: Bool
    private let lock = NSLock()
    private var data = Data()
    private var redirects = 0
    private var response: URLResponse?
    private var waiting: CheckedContinuation<Answer, Error>?

    init(limit: Int, takesPart: Bool) { (self.limit, self.takesPart) = (limit, takesPart) }

    func run(_ request: URLRequest, in session: URLSession) async throws -> Answer {
        let task = session.dataTask(with: request)
        task.delegate = self
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { waiting = continuation }
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    private func finish(_ result: Result<Answer, Error>) {
        let waiting = lock.withLock { let now = self.waiting; self.waiting = nil; return now }
        waiting?.resume(with: result)
    }

    private func answer(isPart: Bool) -> Answer { Answer(data: data, type: response?.mimeType, encoding: response?.textEncodingName, url: response?.url, isPart: isPart) }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 6, let url = request.url.flatMap(WebLinkFetcher.cleaned) else { return completionHandler(nil) }
        var next = request
        next.url = url
        next.setValue(nil, forHTTPHeaderField: "Referer")
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        self.response = response
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            finish(.failure(Refusal.status))
            return completionHandler(.cancel)
        }
        if !takesPart, response.expectedContentLength > Int64(limit) {
            finish(.failure(Refusal.tooLarge))
            return completionHandler(.cancel)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive new: Data) {
        data.append(new.prefix(limit - data.count + 1))
        guard data.count > limit else { return }
        data.removeLast(data.count - limit)
        finish(takesPart ? .success(answer(isPart: true)) : .failure(Refusal.tooLarge))
        dataTask.cancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure((error as? URLError)?.code == .cancelled ? CancellationError() : error)) } else { finish(.success(answer(isPart: false))) }
    }
}
