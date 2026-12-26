import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import LampModuleKit

/// Serialized: every test here answers through one static stub handler.
@Suite(.serialized)
struct LampWebDAVStorageTests {
    @Test func acceptsOnlyOneStrongEntityTag() {
        for revision in ["\"\"", "\"one\"", "\"a,b\"", "\"back\\slash\""] {
            #expect(LampWebDAVStorage.isStrongETag(revision))
        }
        for revision in [
            "W/\"one\"", "\"a\",\"b\"", "\"a\" \"b\"",
            "\"a\\\"b\"", "\"a b\"", "\"a\n\"", "\"a\r\"", "\"a\t\"",
            "unquoted", "\"unfinished",
        ] {
            #expect(!LampWebDAVStorage.isStrongETag(revision))
        }
    }

    @Test func requestsPreserveDirectoryPathsAndRejectTraversal() throws {
        let baseURL = try #require(URL(string: "https://dav.example.com/sync/"))
        let storage = LampWebDAVStorage(
            baseURL: baseURL,
            credentials: .init(username: "reader", password: "secret")
        )
        let request = try storage.makeRequest(method: "PROPFIND", path: "Notes/My Study/")
        #expect(request.url?.absoluteString == "https://dav.example.com/sync/Notes/My%20Study/")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Basic cmVhZGVyOnNlY3JldA==")
        #expect(throws: LampWebDAVStorage.StorageError.self) {
            try storage.makeRequest(method: "GET", path: "../secrets")
        }
        #expect(throws: LampWebDAVStorage.StorageError.self) {
            try storage.makeRequest(method: "GET", path: "/outside")
        }
    }

    @Test func workspacePutCreatesEachParentAndListsTheExactName() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebDAVTestURLProtocol.self]
        let storage = LampWebDAVStorage(
            baseURL: try #require(URL(string: "https://dav.example.com/sync/")),
            session: URLSession(configuration: configuration)
        )
        defer { WebDAVTestURLProtocol.handler = nil }
        for bad in WorkspacePathExamples.unsafe where !bad.isEmpty {
            #expect(throws: LampWebDAVStorage.StorageError.self) {
                try storage.makeRequest(method: "PUT", path: bad)
            }
        }
        for name in WorkspacePathExamples.names {
            let filename = name + ".pdf"
            let context = ["Workspaces", "Writing", "w", "Context"]
            for parts in [["Notes"], context, context + [name]] {
                let directory = parts.joined(separator: "/")
                let path = directory + "/" + filename
                var log: [String] = []
                var uploaded: URL?
                WebDAVTestURLProtocol.handler = { request in
                    let url = try #require(request.url)
                    let method = try #require(request.httpMethod)
                    log.append(method + " " + url.path)
                    var body = Data()
                    let status: Int
                    switch method {
                    case "MKCOL": status = 201
                    case "PUT":
                        status = log.count == 1 ? 409 : 201
                        if status == 201 { uploaded = url }
                    case "PROPFIND":
                        let href = try #require(uploaded).absoluteString
                        body = Data("""
                            <d:multistatus xmlns:d="DAV:">
                              <d:response><d:href>\(href)</d:href></d:response>
                            </d:multistatus>
                            """.utf8)
                        status = 207
                    default: status = 500
                    }
                    return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, body)
                }
                _ = try await storage.write(Data(name.utf8), to: path, condition: .ifAbsent)
                let listing = try #require(try await storage.list(directory: directory))
                let entry = try #require(listing.first)
                #expect(entry.name.utf8.elementsEqual(filename.utf8))
                #expect(entry.path.utf8.elementsEqual(("/sync/" + path).utf8))
                let put = "PUT /sync/" + path
                let parents = (1...parts.count).map { "MKCOL /sync/" + parts.prefix($0).joined(separator: "/") }
                let expected = [put] + parents + [put, "PROPFIND /sync/" + directory]
                #expect(log.map { Array($0.utf8) } == expected.map { Array($0.utf8) })
            }
        }
    }

    @Test func aCollectionCanStartWithAMarkAfterAPrependedScalar() {
        let name = "\u{FF9E}folder"
        let item = LampWebDAVItem(
            path: name + "/", name: name, isDirectory: true, etag: nil, lastModified: nil, size: nil
        )
        #expect(LampWebDAVStorage.listsCollection([item], at: "root\u{600}/" + name))
        #expect(!LampWebDAVStorage.listsCollection([item], at: "root" + name))
    }

    @Test func parserReadsMetadataAndEncodedNames() throws {
        let data = Data(#"""
            <?xml version="1.0" encoding="UTF-8"?>
            <d:multistatus xmlns:d="DAV:">
              <d:response><d:href>/sync/Notes/</d:href>
                <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
              </d:response>
              <d:response><d:href>/sync/Notes/My%20Study.lamp</d:href>
                <d:propstat><d:prop><d:getetag>"abc"</d:getetag>
                  <d:getcontentlength>42</d:getcontentlength>
                  <d:getlastmodified>Wed, 21 Oct 2015 07:28:00 GMT</d:getlastmodified>
                </d:prop></d:propstat>
              </d:response>
              <d:response><d:href>https://dav.example.com/sync/Notes/Plan%23Draft.lamp</d:href></d:response>
            </d:multistatus>
            """#.utf8)
        let items = try LampWebDAVDirectoryParser.parse(data)
        #expect(items.count == 3)
        #expect(items[0].isDirectory)
        #expect(items[1].name == "My Study.lamp")
        #expect(items[1].etag == "\"abc\"")
        #expect(items[1].size == 42)
        #expect(items[1].lastModified != nil)
        #expect(items[2].name == "Plan#Draft.lamp")
        #expect(items[2].path == "/sync/Notes/Plan#Draft.lamp")
        #expect(throws: LampWebDAVDirectoryParser.ParseError.self) {
            try LampWebDAVDirectoryParser.parse(Data("<error/>".utf8))
        }
    }

    @Test func conditionalWritesSendExactETagsAndRejectStaleWrites() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebDAVTestURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let baseURL = try #require(URL(string: "https://dav.example.com/sync/"))
        let storage = LampWebDAVStorage(baseURL: baseURL, session: session)

        WebDAVTestURLProtocol.handler = { request in
            let url = try #require(request.url)
            if request.httpMethod == "GET" {
                return (HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil,
                    headerFields: ["ETag": "\"old\""]
                )!, Data("remote".utf8))
            }
            if request.httpMethod == "HEAD" {
                return (HTTPURLResponse(
                    url: url, statusCode: 405, httpVersion: nil, headerFields: nil
                )!, Data())
            }
            #expect(request.httpMethod == "PUT")
            if request.value(forHTTPHeaderField: "If-None-Match") == "*" {
                return (HTTPURLResponse(
                    url: url, statusCode: 201, httpVersion: nil,
                    headerFields: ["ETag": "\"new\""]
                )!, Data())
            }
            #expect(request.value(forHTTPHeaderField: "If-Match") == "\"old\"")
            return (HTTPURLResponse(
                url: url, statusCode: 412, httpVersion: nil, headerFields: nil
            )!, Data())
        }

        let remote = try #require(try await storage.read(path: "settings.db"))
        #expect(remote.data == Data("remote".utf8))
        #expect(remote.revision == "\"old\"")
        #expect(try await storage.revision(path: "settings.db") == "\"old\"")
        #expect(try await storage.exists("settings.db"))
        let newRevision = try await storage.write(
            Data("local".utf8), to: "settings.db", condition: .ifAbsent
        )
        #expect(newRevision == "\"new\"")
        do {
            _ = try await storage.write(
                Data("local".utf8), to: "settings.db",
                condition: .ifRevision("\"old\"")
            )
            Issue.record("Expected a stale write to fail")
        } catch LampWebDAVStorage.StorageError.preconditionFailed {
            // The server rejected the write atomically.
        }
        do {
            _ = try await storage.write(
                Data("local".utf8), to: "settings.db",
                condition: .ifRevision("W/\"old\"")
            )
            Issue.record("A weak ETag cannot guard a conditional write")
        } catch LampWebDAVStorage.StorageError.preconditionFailed {
            // Weak validators cannot be used with If-Match.
        }
        do {
            _ = try await storage.write(
                Data("local".utf8), to: "settings.db",
                condition: .ifRevision("\"a\",\"b\"")
            )
            Issue.record("A combined ETag cannot guard a conditional write")
        } catch LampWebDAVStorage.StorageError.preconditionFailed {
            // A validator list is not the one entity-tag that was observed.
        }

        WebDAVTestURLProtocol.handler = { request in
            let url = try #require(request.url)
            let status: Int
            switch (request.httpMethod, url.lastPathComponent) {
            case ("HEAD", "missing.db"), ("GET", "get-missing.db"):
                status = 404
            case ("HEAD", "forbidden.db"):
                status = 403
            case ("HEAD", "present.db"), ("GET", "get-present.db"):
                status = 204
            case ("HEAD", "get-present.db"), ("HEAD", "get-missing.db"):
                status = 405
            default:
                Issue.record("Unexpected WebDAV existence request: \(request)")
                status = 500
            }
            return (HTTPURLResponse(
                url: url, statusCode: status, httpVersion: nil, headerFields: nil
            )!, Data())
        }
        #expect(try await storage.exists("present.db"))
        #expect(try await storage.exists("get-present.db"))
        #expect(try await storage.exists("missing.db") == false)
        #expect(try await storage.exists("get-missing.db") == false)
        do {
            _ = try await storage.exists("forbidden.db")
            Issue.record("An authorization failure must not look like an absent file")
        } catch LampWebDAVStorage.StorageError.httpStatus(403) {
            // The caller can distinguish a server failure from a missing file.
        }

        WebDAVTestURLProtocol.handler = { request in
            let url = try #require(request.url)
            if request.httpMethod == "MKCOL" {
                return (HTTPURLResponse(
                    url: url, statusCode: 409, httpVersion: nil, headerFields: nil
                )!, Data())
            }
            #expect(request.httpMethod == "PROPFIND")
            #expect(request.value(forHTTPHeaderField: "Depth") == "0")
            let status = url.lastPathComponent == "missing" ? 404 : 207
            let resourceType = url.lastPathComponent == "file"
                ? "" : "<d:collection/>"
            let body = Data("""
                <d:multistatus xmlns:d="DAV:"><d:response>
                  <d:href>\(url.path)/</d:href>
                  <d:propstat><d:prop><d:resourcetype>\(resourceType)</d:resourcetype>
                  </d:prop></d:propstat>
                </d:response></d:multistatus>
                """.utf8)
            return (HTTPURLResponse(
                url: url, statusCode: status, httpVersion: nil, headerFields: nil
            )!, body)
        }
        try await storage.createDirectory("Notes/existing")
        for path in ["Notes/missing", "Notes/file"] {
            do {
                try await storage.createDirectory(path)
                Issue.record("A missing collection or file must keep the MKCOL conflict")
            } catch LampWebDAVStorage.StorageError.httpStatus(409) {
                // A verified collection is the only accepted conflict.
            }
        }
    }

    // Apple's only: Linux's FoundationNetworking gives a URLProtocol
    // neither an upload's file as its body nor a download's file to write,
    // so the stub sees an empty body, and completing a download it served
    // traps. Real requests there go through curl, which no test here
    // reaches.
    #if canImport(Darwin)
    @Test func aBodyIsSentFromAFileUnderItsCondition() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebDAVTestURLProtocol.self]
        let storage = LampWebDAVStorage(
            baseURL: try #require(URL(string: "https://dav.example.com/sync/")),
            session: URLSession(configuration: configuration)
        )
        let body = Data(repeating: 4, count: 200_000)
        WebDAVTestURLProtocol.handler = { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "PUT")
            #expect(request.value(forHTTPHeaderField: "If-Match") == "\"old\"")
            var sent = Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 65_536)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
                    sent.append(buffer, count: count)
                }
            }
            let status = sent == body ? 201 : 412
            return (HTTPURLResponse(
                url: url, statusCode: status, httpVersion: nil,
                headerFields: status == 201 ? ["ETag": "\"new\""] : nil
            )!, Data())
        }
        let file = LampSyncScratchFile.url()
        defer { try? FileManager.default.removeItem(at: file) }
        try body.write(to: file)
        #expect(try await storage.write(fileAt: file, to: "archive", condition: .ifRevision("\"old\"")) == "\"new\"")
        await #expect(throws: LampWebDAVStorage.StorageError.self) {
            try await storage.write(fileAt: file, to: "archive", condition: .ifRevision("W/\"old\""))
        }
    }

    @Test func downloadsStreamTheBodyToAFile() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebDAVTestURLProtocol.self]
        let storage = LampWebDAVStorage(
            baseURL: try #require(URL(string: "https://dav.example.com/sync/")),
            session: URLSession(configuration: configuration)
        )
        let body = Data(repeating: 9, count: 200_000)
        WebDAVTestURLProtocol.handler = { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "GET")
            let status = switch url.lastPathComponent {
            case "archive": 200
            case "missing": 404
            default: 500
            }
            return (HTTPURLResponse(
                url: url, statusCode: status, httpVersion: nil,
                headerFields: status == 200 ? ["ETag": "\"a\""] : nil
            )!, status == 200 ? body : Data("error page".utf8))
        }
        let file = LampSyncScratchFile.url()
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("stale".utf8).write(to: file)

        let downloaded = try #require(try await storage.read(path: "archive", into: file))
        #expect(downloaded.url == file)
        #expect(downloaded.revision == "\"a\"")
        #expect(try Data(contentsOf: file) == body)

        #expect(try await storage.read(path: "missing", into: LampSyncScratchFile.url()) == nil)
        await #expect(throws: LampWebDAVStorage.StorageError.self) {
            try await storage.read(path: "broken", into: LampSyncScratchFile.url())
        }
    }
    #endif

    /// A reap: deleted only while still at the revision seen. A file already
    /// gone is done; one at another revision stays, and says so.
    /// A PUT into a folder that isn't there is a 409. The folders are made
    /// and the same PUT asked once more, under the same condition; folders
    /// already there answer MKCOL with 405.
    @Test func aWriteIntoAMissingFolderMakesItAndAsksAgain() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebDAVTestURLProtocol.self]
        let storage = LampWebDAVStorage(
            baseURL: try #require(URL(string: "https://dav.example.com/sync/")),
            session: URLSession(configuration: configuration)
        )
        var folders: Set<String> = ["/sync", "/sync/Workspaces"]
        var conflictAlways = false
        var log: [String] = []
        WebDAVTestURLProtocol.handler = { request in
            let url = try #require(request.url)
            let path = url.path.hasSuffix("/") ? String(url.path.dropLast()) : url.path
            let method = try #require(request.httpMethod)
            log.append("\(method) \(path)")
            func respond(_ status: Int) -> (HTTPURLResponse, Data) {
                (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, Data())
            }
            switch method {
            case "MKCOL":
                guard !folders.contains(path) else { return respond(405) }
                folders.insert(path)
                return respond(201)
            case "PUT":
                #expect(request.value(forHTTPHeaderField: "If-None-Match") == "*")
                let parent = (path as NSString).deletingLastPathComponent
                return respond(!conflictAlways && folders.contains(parent) ? 201 : 409)
            default:
                return respond(500)
            }
        }
        _ = try await storage.write(
            Data("[]".utf8), to: "Workspaces/Devotionals/w1/EnabledSkills.json", condition: .ifAbsent
        )
        #expect(log == [
            "PUT /sync/Workspaces/Devotionals/w1/EnabledSkills.json",
            "MKCOL /sync/Workspaces",
            "MKCOL /sync/Workspaces/Devotionals",
            "MKCOL /sync/Workspaces/Devotionals/w1",
            "PUT /sync/Workspaces/Devotionals/w1/EnabledSkills.json",
        ])

        // A file streamed from disk the same way; a second 409 is reported.
        let source = LampSyncScratchFile.url()
        defer { try? FileManager.default.removeItem(at: source) }
        try Data("png".utf8).write(to: source)
        log = []
        _ = try await storage.write(fileAt: source, to: "WritingMedia/w/d/a.png", condition: .ifAbsent)
        #expect(log.filter { $0.hasPrefix("PUT") }.count == 2)
        conflictAlways = true
        log = []
        await #expect(throws: LampWebDAVStorage.StorageError.self) {
            try await storage.write(Data(), to: "Notes/notes.lamp", condition: .ifAbsent)
        }
        #expect(log.filter { $0.hasPrefix("PUT") }.count == 2)
    }

    // Apple's only, as the file tests above: the prefix is a download.
    #if canImport(Darwin)
    /// Only the start is asked for. A server that honours Range answers 206;
    /// one that ignores it answers 200 with everything, which is cut.
    @Test func aPrefixIsAskedForByRange() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebDAVTestURLProtocol.self]
        let storage = LampWebDAVStorage(
            baseURL: try #require(URL(string: "https://dav.example.com/sync/")),
            session: URLSession(configuration: configuration)
        )
        let body = Data((0..<200).map { UInt8($0) })
        WebDAVTestURLProtocol.handler = { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Range") == "bytes=0-15")
            let (status, data): (Int, Data) = switch url.lastPathComponent {
            case "ranged.lampsync": (206, body.prefix(16))
            case "whole.lampsync": (200, body)
            default: (404, Data())
            }
            return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                    headerFields: ["ETag": "\"e1\""])!, data)
        }
        let ranged = try #require(try await storage.readPrefix(path: "ranged.lampsync", count: 16))
        #expect(ranged.data == body.prefix(16) && ranged.revision == "\"e1\"")
        let whole = try #require(try await storage.readPrefix(path: "whole.lampsync", count: 16))
        #expect(whole.data == body.prefix(16))
        #expect(try await storage.readPrefix(path: "missing.lampsync", count: 16) == nil)
    }
    #endif

    @Test func aDeleteIsSentUnderItsCondition() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebDAVTestURLProtocol.self]
        let storage = LampWebDAVStorage(
            baseURL: try #require(URL(string: "https://dav.example.com/sync/")),
            session: URLSession(configuration: configuration)
        )
        WebDAVTestURLProtocol.handler = { request in
            let url = try #require(request.url)
            if request.httpMethod == "HEAD" {
                let status = switch url.lastPathComponent {
                case "gone-412.lamp": 404
                case "unseen.lamp": 500
                default: 200
                }
                return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, Data())
            }
            #expect(request.httpMethod == "DELETE")
            #expect(request.value(forHTTPHeaderField: "If-Match") == "\"1\"")
            let status = switch url.lastPathComponent {
            case "seen.lamp": 204
            case "gone.lamp": 404
            case "moved.lamp", "gone-412.lamp", "unseen.lamp": 412
            default: 500
            }
            return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, Data())
        }
        try await storage.delete(path: "Notes/seen.lamp", condition: .ifRevision("\"1\""))
        try await storage.delete(path: "Notes/gone.lamp", condition: .ifRevision("\"1\""))
        try await storage.delete(path: "Notes/gone-412.lamp", condition: .ifRevision("\"1\""))
        for refused in ["moved.lamp", "unseen.lamp"] {
            await #expect {
                try await storage.delete(path: "Notes/" + refused, condition: .ifRevision("\"1\""))
            } throws: { LampSyncConditionalWrite.isRefusal($0) }
        }
        await #expect(throws: LampWebDAVStorage.StorageError.self) {
            try await storage.delete(path: "Notes/broken.lamp", condition: .ifRevision("\"1\""))
        }
        // A weak revision cannot protect a delete any more than a write.
        await #expect(throws: LampWebDAVStorage.StorageError.self) {
            try await storage.delete(path: "Notes/seen.lamp", condition: .ifRevision("W/\"1\""))
        }
    }
}

private final class WebDAVTestURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let (response, data) = try Self.handler?(request)
                ?? { throw URLError(.badServerResponse) }()
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
