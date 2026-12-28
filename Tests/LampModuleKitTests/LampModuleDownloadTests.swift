import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import LampModuleKit
import Testing

/// Linux's Foundation stops the process when a stub redirects.
#if canImport(FoundationNetworking)
private let stubsCanRedirect = false
#else
private let stubsCanRedirect = true
#endif

/// Serialized: every test here answers through one static stub.
@Suite(.serialized)
struct LampModuleDownloadTests {
    private let published = Data((0..<5_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

    /// Offers `content` and fetches it into a folder of its own, returning
    /// the outcome, the file handed over and what is left in the folder.
    private func fetch(
        offering content: Data? = nil, _ answer: ModuleStubProtocol.Answer,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> (outcome: LampModuleDownload.Outcome, file: Data?, left: Int) {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let outcome = try await start(offering: content ?? published, answer, in: folder, progress: progress)
        var file: Data?
        if case .ready(let url) = outcome { file = try Data(contentsOf: url) }
        return (outcome, file, try FileManager.default.contentsOfDirectory(atPath: folder.path).count)
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-offer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func start(
        offering content: Data, _ answer: ModuleStubProtocol.Answer, in folder: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> LampModuleDownload.Outcome {
        ModuleStubProtocol.answer = answer
        ModuleStubProtocol.requests = 0
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ModuleStubProtocol.self]
        let module = LampOfferedModule(
            id: "KJV", name: "King James Version", abbreviation: "KJV", version: "1",
            url: URL(string: "https://lamp.example/KJV.lamp")!, size: Int64(content.count),
            sha256: LampSyncContentRevision.digest(for: content),
            refusedStorefronts: []
        )
        return try await LampModuleDownload(configuration: configuration, folder: folder)
            .fetch(module, progress: progress)
    }

    @Test func aCheckedFileIsReadyAndReportsItsProgress() async throws {
        let seen = Fractions()
        let result = try await fetch(.init(body: published)) { seen.append($0) }
        #expect(result.file == published)
        #expect(result.left == 1)
        #expect(seen.all.last == 1)
        #expect(seen.all == seen.all.sorted())
    }

    @Test func aWrongSizeOrHashIsDamagedAndLeavesNothing() async throws {
        var changed = published
        changed[100] ^= 1
        for body in [changed, published.dropLast(), published + [0], Data()] {
            let result = try await fetch(.init(body: Data(body)))
            #expect(result.outcome == .damaged)
            #expect(result.left == 0)
        }
    }

    /// The rest never comes, so only the size can end it. Without that it
    /// would run to the time limit, writing all it was sent.
    @Test(.timeLimit(.minutes(1))) func aFileThatRunsPastItsSizeIsStoppedThere() async throws {
        let result = try await fetch(.init(body: published + [0], ending: .none))
        #expect(result.outcome == .damaged)
        #expect(result.left == 0)
    }

    @Test(arguments: [
        (451, LampModuleDownload.Outcome.notOfferedHere), (403, .regionUnknown),
        (404, .tryLater), (429, .tryLater), (503, .tryLater), (206, .tryLater),
    ])
    func aRefusalIsNamedAskedOnceAndLeavesNothing(status: Int, outcome: LampModuleDownload.Outcome) async throws {
        let result = try await fetch(.init(status: status, body: published))
        #expect(result.outcome == outcome)
        #expect(result.left == 0)
        #expect(ModuleStubProtocol.requests == 1)
    }

    @Test(arguments: [
        (URLError.Code.notConnectedToInternet, LampModuleDownload.Outcome.offline),
        (.networkConnectionLost, .offline), (.timedOut, .tryLater), (.cannotConnectToHost, .tryLater),
    ])
    func aFailedConnectionLeavesNothing(code: URLError.Code, outcome: LampModuleDownload.Outcome) async throws {
        // Failing part-way through, with bytes already in the file.
        let result = try await fetch(.init(body: published.prefix(1_000), ending: .failure(code)))
        #expect(result.outcome == outcome)
        #expect(result.left == 0)
    }

    /// Its bytes match the pin, so only its being a page refuses it.
    @Test func aWebPageIsNeverTheModule() async throws {
        let page = Data("<!DOCTYPE html><title>Coming soon</title>".utf8)
        let result = try await fetch(offering: page, .init(type: "text/html; charset=utf-8", body: page))
        #expect(result.outcome == .tryLater)
        #expect(result.left == 0)
    }

    @Test(.enabled(if: stubsCanRedirect)) func aRedirectToAWebPageIsRefused() async throws {
        let page = Data("<!DOCTYPE html><title>Coming soon</title>".utf8)
        let result = try await fetch(offering: page, .init(type: "text/html", body: page, redirect: 307))
        #expect(ModuleStubProtocol.requests == 2)
        #expect(result.outcome == .tryLater)
        #expect(result.left == 0)
    }

    /// As GitHub answers for a release's file: a redirect that calls itself a
    /// page, to another host that has the file. Only the last answer counts.
    /// The stub hands the session its redirect, so what is tested is that the
    /// download lets it be followed, not how the system reads a 302.
    @Test(.enabled(if: stubsCanRedirect)) func aRedirectToTheFileIsFollowedAndTheFileChecked() async throws {
        let whole = try await fetch(.init(body: published, redirect: 302))
        #expect(ModuleStubProtocol.requests == 2)
        #expect(whole.file == published)
        var changed = published
        changed[100] ^= 1
        let damaged = try await fetch(.init(body: changed, redirect: 302))
        #expect(ModuleStubProtocol.requests == 2)
        #expect(damaged.outcome == .damaged)
        #expect(damaged.left == 0)
    }

    @Test func cancellingStopsItAndLeavesNothing() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (arrived, arriving) = AsyncStream.makeStream(of: Double.self)
        let content = published
        let download = Task {
            try await start(offering: content, .init(body: content.prefix(1_000), ending: .none), in: folder) {
                arriving.yield($0)
            }
        }
        for await _ in arrived { break }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
        download.cancel()
        await #expect(throws: CancellationError.self) { try await download.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func theKJVIsPinnedAndNotOfferedInTheUK() {
        let kjv = LampOfferedModule.kjv
        #expect(kjv.url.absoluteString == "https://www.lampbible.com/downloads/kjv/3.1-1/KJV.lamp")
        #expect(kjv.size == 10_123_056)
        #expect(kjv.sha256 == "6d0dded5e7153c164162f551c7df64a29a0f1180785c79ce0a77c203de4111b0")
        for refused in ["GBR", "IMN", "JEY", "GGY", nil, "", "   ", "gbr", "GB", "GBR ", "US", "ÅLA", "826"] {
            #expect(!kjv.isOffered(inStorefront: refused), "\(refused ?? "nil")")
        }
        #expect(kjv.isOffered(inStorefront: "USA"))
        #expect(kjv.isOffered(inStorefront: "IRL"))
    }
}

private final class Fractions: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    var all: [Double] { lock.withLock { values } }
    func append(_ value: Double) { lock.withLock { values.append(value) } }
}

private final class ModuleStubProtocol: URLProtocol, @unchecked Sendable {
    struct Answer {
        enum Ending { case finished, failure(URLError.Code), none }
        var status = 200
        var type = "application/octet-stream"
        var body: Data
        var ending = Ending.finished
        /// The status of a redirect given first, to this answer elsewhere.
        var redirect: Int?
    }

    nonisolated(unsafe) static var answer: Answer?
    nonisolated(unsafe) static var requests = 0

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let answer = Self.answer, let url = request.url else { return }
        Self.requests += 1
        func response(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        }
        let elsewhere = URL(string: "https://files.example/there")!
        if let status = answer.redirect, url != elsewhere {
            let headers = ["Location": elsewhere.absoluteString, "Content-Type": "text/html; charset=utf-8"]
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: elsewhere),
                                redirectResponse: response(status, headers))
            return
        }
        client?.urlProtocol(self, didReceive: response(answer.status, ["Content-Type": answer.type]),
                            cacheStoragePolicy: .notAllowed)
        // In pieces, as a network gives it.
        for start in stride(from: 0, to: answer.body.count, by: 700) {
            client?.urlProtocol(self, didLoad: Data(answer.body.dropFirst(start).prefix(700)))
        }
        switch answer.ending {
        case .finished: client?.urlProtocolDidFinishLoading(self)
        case .failure(let code): client?.urlProtocol(self, didFailWithError: URLError(code))
        case .none: break
        }
    }

    override func stopLoading() {}
}
