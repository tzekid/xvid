import Foundation
import XvidCore

struct MediaItem: Codable, Identifiable, Sendable {
    let id: String
    let ordinal: Int
    let kind: String
    var url: String?
    let width: Int?
    let height: Int?
    var available: Bool { url != nil && kind != "unknown" }
}
struct ResolvedPlan: Codable, Sendable {
    let provider: String
    let title: String
    let requires_selection: Bool
    let items: [MediaItem]
}
struct RequestHeader: Codable, Sendable { let name: String; let value: String }
struct CoreRequest: Codable, Sendable {
    let url: String
    let method: String
    let headers: [RequestHeader]
    let body: String?
    let maximum: Int
    let provider: String
}
struct CoreStep: Decodable {
    let kind: String
    let code: String?
    let request: CoreRequest?
    let plan: ResolvedPlan?
}
struct MetadataResponse: Sendable {
    let status: Int
    let body: Data
    var location = ""
    var csrf = ""
}
enum XvidError: Error, LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let value) = self { return value }; return nil }
    static func provider(_ code: String) -> XvidError {
        switch code {
        case let v where v.contains("Private") || v.contains("LoginRequired"): return .message("This post needs an account. Use a public post.")
        case let v where v.contains("Challenge"): return .message("Instagram requires verification. Try again later.")
        case let v where v.contains("RateLimit"): return .message("The provider is limiting requests. Try again later.")
        case let v where v.contains("NoMedia") || v.contains("NoDirectVideo"): return .message("No supported original media was found.")
        case let v where v.contains("TooLarge") || v == "OutOfMemory": return .message("This post is too large to process safely.")
        case let v where v.contains("InvalidUrl") || v.contains("InvalidXUrl"): return .message("Use a public X or Instagram post link.")
        case "NetworkUnavailable": return .message("Could not reach the provider. Check your connection and try again.")
        default: return .message("The provider could not supply this post. Try again later.")
        }
    }
}

actor NativeResolver {
    typealias Transport = @Sendable (CoreRequest) async throws -> MetadataResponse
    private let transport: Transport
    init(transport: @escaping Transport = { try await MetadataTransport.fetch($0) }) { self.transport = transport }
    func resolve(_ input: String) async throws -> ResolvedPlan {
        let candidate = try Self.link(in: input)
        let bytes = Array(candidate.utf8)
        guard let core = bytes.withUnsafeBufferPointer({ xvid_create($0.baseAddress!, $0.count) }) else { throw XvidError.message("The link is too long or memory is unavailable.") }
        defer { xvid_destroy(core) }
        for _ in 0..<12 {
            try Task.checkCancellation()
            let view = xvid_step(core)
            let data = Data(bytes: view.ptr, count: view.len)
            let step = try JSONDecoder().decode(CoreStep.self, from: data)
            if step.kind == "error" { throw XvidError.provider(step.code ?? "Unknown") }
            if let plan = step.plan { return plan }
            guard let request = step.request else { throw XvidError.message("The provider returned an invalid response.") }
            let response: MetadataResponse
            do { response = try await transport(request) }
            catch is CancellationError { throw CancellationError() }
            catch {
                try Task.checkCancellation()
                response = MetadataResponse(status: 0, body: Data())
            }
            try Task.checkCancellation()
            var body = Array(response.body); body.append(0)
            var location = Array(response.location.utf8); location.append(0)
            var csrf = Array(response.csrf.utf8); csrf.append(0)
            body.withUnsafeBufferPointer { b in location.withUnsafeBufferPointer { l in csrf.withUnsafeBufferPointer { c in
                xvid_receive(core, UInt16(clamping: response.status), b.baseAddress!, response.body.count, l.baseAddress!, l.count - 1, c.baseAddress!, c.count - 1)
            } } }
        }
        throw XvidError.message("The provider redirected too many times.")
    }
    nonisolated static func link(in text: String) throws -> String {
        guard text.utf8.count <= 16384 else { throw XvidError.message("The shared text is too long.") }
        let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let links = matches.compactMap(\.url).filter { ["x.com","www.x.com","mobile.x.com","twitter.com","www.twitter.com","mobile.twitter.com","m.twitter.com","instagram.com","www.instagram.com","m.instagram.com"].contains($0.host?.lowercased() ?? "") }
        guard let url = links.first, links.count == 1, url.user == nil, url.password == nil else { throw XvidError.message("Share one public X or Instagram post link.") }
        return url.absoluteString
    }
    nonisolated static func mediaAllowed(_ url: URL, provider: String, kind: String) -> Bool {
        let bytes = Array(url.absoluteString.utf8)
        return bytes.withUnsafeBufferPointer { xvid_media_allowed($0.baseAddress!, $0.count, provider == "x" ? 0 : 1, kind == "video") }
    }
}

/// One bounded metadata request. Redirects are returned to the Zig state machine.
final class MetadataTransport: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let limit: Int
    private var data = Data()
    private var response: HTTPURLResponse?
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var cancelled = false
    private var continuation: CheckedContinuation<MetadataResponse, Error>?
    init(limit: Int) { self.limit = limit }
    static func fetch(_ request: CoreRequest) async throws -> MetadataResponse {
        guard let url = URL(string: request.url), url.scheme == "https", url.user == nil, url.password == nil,
              (request.provider == "x" ? ["api.x.com","x.com","cdn.syndication.twimg.com"] : ["instagram.com","www.instagram.com","m.instagram.com"]).contains(url.host?.lowercased() ?? ""),
              (1...(4*1024*1024)).contains(request.maximum) else { throw XvidError.message("The provider request was rejected.") }
        var native = URLRequest(url: url, timeoutInterval: 20)
        native.httpMethod = request.method
        native.httpBody = request.body?.data(using: .utf8)
        native.setValue("application/json", forHTTPHeaderField: "Accept")
        for header in request.headers { native.setValue(header.value, forHTTPHeaderField: header.name) }
        let delegate = MetadataTransport(limit: request.maximum)
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                let config = URLSessionConfiguration.ephemeral
                config.httpCookieStorage = nil
                config.urlCredentialStorage = nil
                config.urlCache = nil
                config.timeoutIntervalForResource = 25
                let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
                delegate.lock.lock()
                delegate.continuation = continuation
                let task = session.dataTask(with: native)
                delegate.task = task
                let cancelled = delegate.cancelled
                delegate.lock.unlock()
                task.resume()
                if cancelled { task.cancel() }
            }
        }, onCancel: { delegate.cancel() })
    }
    private func cancel() { lock.lock(); cancelled = true; let active = task; lock.unlock(); active?.cancel() }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        self.response = response as? HTTPURLResponse
        completionHandler(response.expectedContentLength > Int64(limit) ? .cancel : .allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard self.data.count <= limit - data.count else { dataTask.cancel(); return }
        self.data.append(data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        lock.lock(); let continuation = self.continuation; self.continuation = nil; let cancelled = self.cancelled; lock.unlock()
        if cancelled { continuation?.resume(throwing: CancellationError()); return }
        if let error { continuation?.resume(throwing: error); return }
        guard let response else { continuation?.resume(throwing: XvidError.message("No provider response.")); return }
        let cookie = response.value(forHTTPHeaderField: "Set-Cookie") ?? ""
        let cookies = response.url.map { HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie":cookie], for:$0) } ?? []
        let csrf = cookies.first(where: { $0.name == "csrftoken" })?.value ?? ""
        continuation?.resume(returning: MetadataResponse(status: response.statusCode, body: data, location: response.value(forHTTPHeaderField: "Location") ?? "", csrf: csrf))
    }
}
