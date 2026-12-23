#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Fetches an offered module to a temporary file and checks it. Installing
/// it is the app's.
public struct LampModuleDownload: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// The file, its size and hash checked. The caller's to remove once
        /// installed.
        case ready(URL)
        case offline
        case notOfferedHere
        /// The server couldn't tell which country the request came from.
        case regionUnknown
        /// What arrived is not the file Lamp published.
        case damaged
        case tryLater
    }

    private let configuration: URLSessionConfiguration
    private let folder: URL

    /// A test gives a configuration that answers without a network.
    public init(
        configuration: URLSessionConfiguration = .ephemeral,
        folder: URL = FileManager.default.temporaryDirectory
    ) {
        self.configuration = configuration
        self.folder = folder
    }

    /// Asks once: trying again is the reader's choice.
    ///
    /// `progress` is given the fraction received, off the main actor. Throws
    /// `CancellationError` when its task is cancelled, or the file error when
    /// the download can't be written. Only `ready` leaves a file behind.
    public func fetch(
        _ module: LampOfferedModule, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> Outcome {
        try Task.checkCancellation()
        let file = folder.appendingPathComponent("\(module.id)-\(UUID().uuidString).lamp")
        try Data().write(to: file)
        var isReady = false
        defer { if !isReady { try? FileManager.default.removeItem(at: file) } }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }

        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let receiver = Receiver(module: module, file: file, handle: handle, progress: progress)
        let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: queue)
        defer { session.invalidateAndCancel() }
        let outcome = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation { receiver.begin(continuation) }
                session.dataTask(with: module.url).resume()
            }
        } onCancel: {
            queue.addOperation { receiver.finish(.failure(CancellationError())) }
        }
        try Task.checkCancellation()
        if case .ready = outcome { isReady = true }
        return outcome
    }

    /// Everything here runs on the session's serial queue. The first result
    /// stands, and nothing is written after it.
    private final class Receiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let module: LampOfferedModule
        private let file: URL
        private let handle: FileHandle
        private let progress: @Sendable (Double) -> Void
        private var hasher = SHA256()
        private var received: Int64 = 0
        private var result: Result<Outcome, Error>?
        private var continuation: CheckedContinuation<Outcome, Error>?

        init(
            module: LampOfferedModule, file: URL, handle: FileHandle, progress: @escaping @Sendable (Double) -> Void
        ) {
            self.module = module
            self.file = file
            self.handle = handle
            self.progress = progress
        }

        func begin(_ continuation: CheckedContinuation<Outcome, Error>) {
            // Cancelling can finish it first.
            if let result { return continuation.resume(with: result) }
            self.continuation = continuation
        }

        func finish(_ result: Result<Outcome, Error>) {
            guard self.result == nil else { return }
            self.result = result
            continuation?.resume(with: result)
            continuation = nil
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200:
                // A web page, as a redirect can end at, is never the module.
                if response.mimeType?.lowercased().contains("html") == true { finish(.success(.tryLater)) }
            case 451: finish(.success(.notOfferedHere))
            case 403: finish(.success(.regionUnknown))
            default: finish(.success(.tryLater))
            }
            completionHandler(result == nil ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard result == nil else { return }
            received += Int64(data.count)
            guard received <= module.size else { return finish(.success(.damaged)) }
            do { try handle.write(contentsOf: data) } catch { return finish(.failure(error)) }
            hasher.update(data: data)
            progress(Double(received) / Double(module.size))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                switch (error as? URLError)?.code {
                case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                    finish(.success(.offline))
                default: finish(.success(.tryLater))
                }
                return
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            finish(.success(received == module.size && digest == module.sha256 ? .ready(file) : .damaged))
        }
    }
}
