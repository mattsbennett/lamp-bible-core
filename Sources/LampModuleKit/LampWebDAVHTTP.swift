import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Shared HTTP transport for the iOS module and macOS archive WebDAV clients.
/// Callers decide which status codes are valid for each WebDAV operation.
public struct LampWebDAVHTTP: Sendable {
    public struct Credentials: Sendable {
        public let username: String
        public let password: String

        public init(username: String, password: String) {
            self.username = username
            self.password = password
        }
    }

    public enum TransportError: Error {
        case invalidPath
        case invalidResponse
    }

    public let baseURL: URL
    private let credentials: Credentials?
    private let session: URLSession
    private let stallLimit: TimeInterval

    /// How long one request may take, however steadily it moves: long enough
    /// for the largest module over a slow connection, and short enough that a
    /// server sending a byte at a time can't hold sync up for days.
    static let transferLimit: TimeInterval = 6 * 60 * 60

    public init(
        baseURL: URL,
        credentials: Credentials? = nil,
        session: URLSession? = nil
    ) {
        self.init(baseURL: baseURL, credentials: credentials, session: session, stallLimit: 60)
    }

    /// `stallLimit` is how long a request may go with nothing moving either
    /// way before it ends, and `transferLimit` how long it may take in all.
    /// Only a test gives shorter ones.
    init(
        baseURL: URL,
        credentials: Credentials? = nil,
        session: URLSession? = nil,
        stallLimit: TimeInterval,
        transferLimit: TimeInterval = LampWebDAVHTTP.transferLimit
    ) {
        self.baseURL = baseURL
        self.credentials = credentials
        self.stallLimit = stallLimit
        self.session = session ?? URLSession(
            configuration: Self.configuration(stallLimit: stallLimit, transferLimit: transferLimit)
        )
    }

    public func makeRequest(
        method: String,
        path: String,
        headers: [String: String] = [:],
        body: Data? = nil
    ) throws -> URLRequest {
        let url: URL
        if path.isEmpty {
            url = baseURL
        } else {
            let segments = LampPath.components(path)
            let hasTrailingSlash = segments.last?.isEmpty == true
            let components = hasTrailingSlash ? Array(segments.dropLast()) : segments
            guard !components.isEmpty,
                  components.allSatisfy(LampPath.isComponent) else {
                throw TransportError.invalidPath
            }
            var built = baseURL
            for component in components {
                built.appendPathComponent(component)
            }
            if hasTrailingSlash && !LampPath.hasSuffix("/", in: built.path),
               var parts = URLComponents(url: built, resolvingAgainstBaseURL: false) {
                parts.path += "/"
                built = parts.url ?? built
            }
            url = built
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = stallLimit
        request.httpBody = body
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let credentials {
            let token = Data("\(credentials.username):\(credentials.password)".utf8)
                .base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// No request starts in a task already cancelled, here and below.
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw TransportError.invalidResponse
        }
        return (data, response)
    }

    /// Like `send`, but the body goes to a file instead of into memory. The
    /// file is the caller's to move or remove.
    public func download(_ request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        try Task.checkCancellation()
        let (url, response) = try await session.download(for: request)
        guard let response = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: url)
            throw TransportError.invalidResponse
        }
        return (url, response)
    }

    /// Like `send`, but the request body is read from a file.
    public func upload(_ request: URLRequest, fromFile url: URL) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (data, response) = try await session.upload(for: request, fromFile: url)
        guard let response = response as? HTTPURLResponse else {
            throw TransportError.invalidResponse
        }
        return (data, response)
    }

    /// The stall limit's timer starts again whenever data arrives, and as an
    /// upload's data goes out, so a slow transfer that keeps moving goes on.
    /// The transfer limit counts the whole of it, moving or not. Nothing here
    /// resumes a transfer, so a file that needs longer starts again and fails
    /// at every pass.
    static func configuration(
        stallLimit: TimeInterval, transferLimit: TimeInterval = LampWebDAVHTTP.transferLimit
    ) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = stallLimit
        configuration.timeoutIntervalForResource = transferLimit
        return configuration
    }
}
