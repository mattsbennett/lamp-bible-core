import Foundation
@testable import LampModuleKit
import Testing

struct LampWebDAVTransferLimitTests {
    /// A minute with nothing moving, and six hours in all.
    @Test func aRequestIsLimitedByStallingAndInAll() throws {
        let configuration = LampWebDAVHTTP.configuration(stallLimit: 60)
        #expect(configuration.timeoutIntervalForRequest == 60)
        #expect(configuration.timeoutIntervalForResource == 6 * 60 * 60)

        let url = try #require(URL(string: "https://dav.example.com/sync/"))
        #expect(try LampWebDAVHTTP(baseURL: url).makeRequest(method: "GET", path: "a").timeoutInterval == 60)
    }

    /// `URLSession` would answer with an error of its own.
    @Test func aCancelledTaskStartsNoRequest() async throws {
        let http = LampWebDAVHTTP(baseURL: try #require(URL(string: "http://127.0.0.1:9/")))
        let request = try http.makeRequest(method: "GET", path: "a")
        let calls: [(String, @Sendable () async throws -> Void)] = [
            ("send", { _ = try await http.send(request) }),
            ("download", { _ = try await http.download(request) }),
            ("upload", { _ = try await http.upload(request, fromFile: URL(fileURLWithPath: "/dev/null")) }),
        ]
        for (name, call) in calls {
            await #expect(throws: CancellationError.self, "\(name)") {
                try await Task {
                    withUnsafeCurrentTask { $0?.cancel() }
                    try await call()
                }.value
            }
        }
    }
}

#if canImport(Darwin)
/// Real transfers with a server on this machine, since what is held here is
/// how `URLSession` counts its limits, which no stub answers for.
@Suite(.serialized)
struct LampWebDAVSlowTransferTests {
    /// The stall limit these transfers run under. Each slow one moves a piece
    /// every 50 ms, for more than twice as long as this.
    private let stallLimit: TimeInterval = 2
    private let slowPieces = 90

    private func http(
        _ server: SlowServer, stallLimit: TimeInterval, transferLimit: TimeInterval = LampWebDAVHTTP.transferLimit
    ) throws -> LampWebDAVHTTP {
        LampWebDAVHTTP(
            baseURL: try #require(URL(string: "http://127.0.0.1:\(server.port)/")),
            stallLimit: stallLimit, transferLimit: transferLimit
        )
    }

    private func withBody<T>(_ size: Int, _ work: (URL) async throws -> T) async throws -> T {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lamp-slow-\(UUID().uuidString)")
        try Data(repeating: 7, count: size).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try await work(file)
    }

    /// More than the sockets between the two hold, so a server that stops
    /// reading stops the upload.
    private let uploadSize = 16 << 20

    @Test func aSlowDownloadThatKeepsMovingFinishes() async throws {
        let server = try SlowServer { connection in
            connection.readRequestHead()
            connection.beginBody(length: slowPieces * 1_024)
            for _ in 0..<slowPieces {
                connection.send(Data(repeating: 7, count: 1_024))
                connection.pause()
            }
        }
        defer { server.stop() }

        let http = try http(server, stallLimit: stallLimit)
        let (file, response) = try await http.download(http.makeRequest(method: "GET", path: "module"))
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(response.statusCode == 200)
        #expect(try Data(contentsOf: file).count == slowPieces * 1_024)
    }

    @Test func aSlowUploadThatKeepsMovingFinishes() async throws {
        let server = try SlowServer { connection in
            // Slow for longer than the limit, then as fast as it comes, so
            // the last of it isn't left waiting in a socket.
            for _ in 0..<slowPieces {
                connection.receive(upTo: 65_536)
                connection.pause()
            }
            while connection.received < uploadSize, connection.receive(upTo: 1 << 20) > 0 {}
            connection.answerCreated()
        }
        defer { server.stop() }

        let http = try http(server, stallLimit: stallLimit)
        let status = try await withBody(uploadSize) { body in
            try await http.upload(http.makeRequest(method: "PUT", path: "module"), fromFile: body).1.statusCode
        }
        #expect(status == 201)
    }

    @Test func aDownloadThatStopsMovingEnds() async throws {
        let server = try SlowServer { connection in
            connection.readRequestHead()
            connection.beginBody(length: 4_096)
            connection.send(Data(repeating: 7, count: 1_024))
            connection.waitUntilStopped()
        }
        defer { server.stop() }

        let http = try http(server, stallLimit: stallLimit)
        await #expect { _ = try await http.download(http.makeRequest(method: "GET", path: "module")) } throws: {
            ($0 as? URLError)?.code == .timedOut
        }
    }

    @Test func anUploadThatStopsMovingEnds() async throws {
        let server = try SlowServer { connection in
            connection.receive(upTo: 65_536)
            connection.waitUntilStopped()
        }
        defer { server.stop() }

        let http = try http(server, stallLimit: stallLimit)
        try await withBody(uploadSize) { body in
            await #expect {
                _ = try await http.upload(http.makeRequest(method: "PUT", path: "module"), fromFile: body)
            } throws: { ($0 as? URLError)?.code == .timedOut }
        }
    }

    /// A server that goes on sending or taking a little never stalls, so only
    /// the limit on the whole ends these. This one goes on for five times
    /// that, and then finishes, so a longer limit lets it.
    @Test(arguments: [false, true])
    func aTransferThatKeepsMovingIsEndedInAll(isUpload: Bool) async throws {
        let pieces = Int(stallLimit * 5 / 0.05)
        let server = try SlowServer { connection in
            if !isUpload {
                connection.readRequestHead()
                connection.beginBody(length: pieces * 1_024)
            }
            for _ in 0..<pieces {
                guard isUpload ? connection.receive(upTo: 4_096) > 0 : connection.send(Data(repeating: 7, count: 1_024))
                else { return }
                connection.pause()
            }
            guard isUpload else { return }
            while connection.received < uploadSize, connection.receive(upTo: 1 << 20) > 0 {}
            connection.answerCreated()
        }
        defer { server.stop() }

        let http = try http(server, stallLimit: 3_600, transferLimit: stallLimit)
        try await withBody(uploadSize) { body in
            await #expect {
                if isUpload {
                    _ = try await http.upload(http.makeRequest(method: "PUT", path: "module"), fromFile: body)
                } else {
                    _ = try await http.download(http.makeRequest(method: "GET", path: "module"))
                }
            } throws: { ($0 as? URLError)?.code == .timedOut }
        }
    }

    /// The server never answers. Were the cancellation lost, the limit on the
    /// whole would end these with another error, half a minute on.
    @Test(arguments: [false, true])
    func aCancelledTransferEndsAtOnce(isUpload: Bool) async throws {
        let (begun, hasBegun) = AsyncStream<Void>.makeStream()
        let server = try SlowServer { connection in
            if isUpload {
                connection.receive(upTo: 65_536)
            } else {
                connection.readRequestHead()
                connection.beginBody(length: 4_096)
                connection.send(Data(repeating: 7, count: 1_024))
            }
            hasBegun.finish()
            connection.waitUntilStopped()
        }
        defer { server.stop() }

        let http = try http(server, stallLimit: 3_600, transferLimit: 30)
        try await withBody(uploadSize) { body in
            let transfer = Task {
                // One that ends before the server begins ends the wait too.
                defer { hasBegun.finish() }
                if isUpload {
                    _ = try await http.upload(http.makeRequest(method: "PUT", path: "module"), fromFile: body)
                } else {
                    _ = try await http.download(http.makeRequest(method: "GET", path: "module"))
                }
            }
            for await _ in begun {}
            transfer.cancel()
            await #expect { try await transfer.value } throws: { ($0 as? URLError)?.code == .cancelled }
        }
    }
}

/// An HTTP server on the loopback that answers one connection as told, at
/// its own pace. Its receive buffer is small, so what it hasn't read holds
/// the sender back.
private final class SlowServer: @unchecked Sendable {
    let port: UInt16
    private let listener: Int32
    private let stopped = DispatchSemaphore(value: 0)

    init(_ answer: @escaping @Sendable (Connection) -> Void) throws {
        listener = socket(AF_INET, SOCK_STREAM, 0)
        try #require(listener >= 0)
        var size: Int32 = 8_192
        setsockopt(listener, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let listener = listener
        let ready = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && listen(listener, 4) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        try #require(ready)
        port = UInt16(bigEndian: address.sin_port)
        let stopped = stopped
        // A thread of its own: it blocks, and must not take the test's. One
        // connection, as each test makes one request.
        Thread.detachNewThread {
            let accepted = accept(listener, nil, nil)
            guard accepted >= 0 else { return }
            var on: Int32 = 1
            setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            answer(Connection(socket: accepted, stopped: stopped))
            close(accepted)
        }
    }

    func stop() {
        stopped.signal()
        close(listener)
    }

    final class Connection {
        private let socket: Int32
        private let stopped: DispatchSemaphore
        private(set) var received = 0

        init(socket: Int32, stopped: DispatchSemaphore) {
            self.socket = socket
            self.stopped = stopped
        }

        @discardableResult
        func receive(upTo count: Int) -> Int {
            var buffer = [UInt8](repeating: 0, count: count)
            let read = max(read(socket, &buffer, count), 0)
            received += read
            return read
        }

        /// The requests here carry no body, so their head is all there is.
        func readRequestHead() { receive(upTo: 65_536) }

        @discardableResult
        func send(_ data: Data) -> Bool {
            data.withUnsafeBytes { write(socket, $0.baseAddress, data.count) } > 0
        }

        func beginBody(length: Int) {
            send(Data("HTTP/1.1 200 OK\r\nContent-Length: \(length)\r\nConnection: close\r\n\r\n".utf8))
        }

        func answerCreated() {
            send(Data("HTTP/1.1 201 Created\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
        }

        func pause() { usleep(50_000) }

        func waitUntilStopped() { stopped.wait() }
    }
}
#endif
