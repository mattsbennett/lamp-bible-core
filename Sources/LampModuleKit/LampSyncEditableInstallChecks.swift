import Foundation

/// What a client's pass promises about an editable collection, checked
/// against the client's whole real pass.
///
/// An editable collection (notes, a writing collection, a highlight set) is
/// merged into the library when it arrives and published as this client's
/// own export, and two clients spell the same content in different bytes.
/// `LampSyncPassLibrary.install` answers what the client holds afterwards,
/// and a pass records that answer as agreed with the server. Two ways to get
/// it wrong, each the other's opposite:
///
/// - Answer the bytes that arrived, and the next pass finds its own export
///   unlike them and publishes it. The other device does the same with what
///   it gets, and the two trade spellings for ever.
/// - Answer its own export when the person changed the collection while the
///   pass ran, or when a change of theirs is still waiting to go up, and the
///   change is recorded as sent. Nothing publishes it until the collection
///   is changed again. A pass can't see this for itself: what it planned
///   from was the gathered export, which an edit to the library leaves as
///   it was.
///
/// So each check runs the client's pass as the app runs it, against a
/// server another device also writes to, and judges by what reaches the
/// server: by the file's revision, not its contents. A client's test hands
/// in its pass, the server, and the hooks that make the edit or the pending
/// change, and the check throws a `Failure` naming what went wrong. The
/// window an edit lands in is wherever the client's hook puts it.
public enum LampSyncEditableInstallChecks {
    /// One client, its server, and the collection being checked.
    public struct Device {
        /// The collection's path on the server, as `LampSyncFolderLayout`
        /// names it (`Notes/notes.lamp`).
        public var path: String
        /// The server, as another device reaches it: the checks publish
        /// another device's copy through it.
        public var store: any LampSyncRemoteStore
        /// One whole pass, as the app runs it, answering the paths it took
        /// in from the server, installed or merged: a check that never
        /// reached the install would check nothing.
        public var pass: () async throws -> Set<String>

        public init(path: String, store: any LampSyncRemoteStore, pass: @escaping () async throws -> Set<String>) {
            self.path = path
            self.store = store
            self.pass = pass
        }
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The client's first pass left nothing at the path. A fault in how
        /// the test set the client up: it must hold the collection.
        case notPublished(String)
        /// A pass with nothing changed anywhere moved the file. A fault in
        /// the set-up or the client, before any check began.
        case notSettled(String)
        /// The file on the server isn't a packed SQLite file, so another
        /// device's spelling of it can't be made.
        case notPacked(String)
        /// The client's pass didn't take in another device's copy: it
        /// skipped the file, or its install failed.
        case notTakenIn(String)
        /// The client published again after taking another device's copy it
        /// hadn't changed: it recorded the bytes that arrived.
        case sentAgain(String)
        /// A change made here never reached the server: it was recorded as
        /// sent.
        case notSent(String)
        /// The client kept publishing after sending its change.
        case neverSettled(String)

        public var description: String {
            switch self {
            case .notPublished(let path): "\(path): the client's first pass left nothing on the server"
            case .notSettled(let path): "\(path): a pass with nothing changed moved the file"
            case .notPacked(let path): "\(path): not a packed SQLite file"
            case .notTakenIn(let path): "\(path): the pass didn't take in another device's copy"
            case .sentAgain(let path): "\(path): published again after taking an unchanged copy"
            case .notSent(let path): "\(path): a change made here never reached the server"
            case .neverSettled(let path): "\(path): still publishing after the change went up"
            }
        }
    }

    /// Another device publishes the collection unchanged, in its own
    /// spelling. The client takes it, and then sends nothing on this pass
    /// or the next.
    ///
    /// A client that records the downloaded digest fails this.
    public static func anUnchangedInstallSendsNothing(_ device: Device) async throws {
        let theirs = try await anotherDevicePublishes(device)
        try await takesIn(device)
        for pass in 0..<2 {
            if pass > 0 { _ = try await device.pass() }
            guard same(try await device.store.revision(path: device.path), theirs) else {
                throw Failure.sentAgain(device.path)
            }
        }
    }

    /// Another device publishes the collection, and the person changes it
    /// here while the client downloads that copy. Within two passes the
    /// client sends its change, and then settles.
    ///
    /// `armEdit` arranges for the change to be made during the client's
    /// next download of `path`. It must add something, not change what
    /// both sides hold, so that taking the two in is a merge with no
    /// conflict. A client whose install answers its own export whatever
    /// happened fails this.
    public static func anEditDuringAPassIsSent(
        _ device: Device, armEdit: () async throws -> Void
    ) async throws {
        let theirs = try await anotherDevicePublishes(device)
        try await armEdit()
        try await sendsAndSettles(device, over: theirs)
    }

    /// The person changed the collection here and the change is waiting to
    /// go up when another device's copy arrives. Within two passes the
    /// client sends what it holds, and then settles.
    ///
    /// `markPending` puts the client in that state, as its own record of an
    /// unpublished change, after the other device has published. For a
    /// client that keeps such a record, as the iPhone does; a client that
    /// keeps none has nothing to check here.
    public static func aPendingPublicationIsSent(
        _ device: Device, markPending: () async throws -> Void
    ) async throws {
        let theirs = try await anotherDevicePublishes(device)
        try await markPending()
        try await sendsAndSettles(device, over: theirs)
    }

    /// Two passes to take the copy in and send the change: a client whose
    /// gathered file moved during the download leaves the install to the
    /// next pass, which merges.
    private static func sendsAndSettles(_ device: Device, over theirs: String) async throws {
        let tookIn = try await device.pass().union(try await device.pass())
        guard tookIn.contains(device.path) else { throw Failure.notTakenIn(device.path) }
        guard let sent = try await device.store.revision(path: device.path), !same(sent, theirs) else {
            throw Failure.notSent(device.path)
        }
        _ = try await device.pass()
        guard same(try await device.store.revision(path: device.path), sent) else {
            throw Failure.neverSettled(device.path)
        }
    }

    /// One revision however the server spells it from one answer to the next.
    private static func same(_ one: String?, _ other: String?) -> Bool {
        LampSyncConditionalWrite.namesSameRevision(one, other)
    }

    /// One pass, which must take in the other device's copy.
    private static func takesIn(_ device: Device) async throws {
        guard try await device.pass().contains(device.path) else { throw Failure.notTakenIn(device.path) }
    }

    /// Settles the client, then writes another device's spelling of what it
    /// published over it, as that device's pass would: the file, then the
    /// bundle's record of the write. Returns the file's new revision.
    private static func anotherDevicePublishes(_ device: Device) async throws -> String {
        let (store, path) = (device.store, device.path)
        _ = try await device.pass()
        guard let settled = try await store.revision(path: path) else { throw Failure.notPublished(path) }
        _ = try await device.pass()
        guard same(try await store.revision(path: path), settled),
              let file = try await store.read(path: path)
        else { throw Failure.notSettled(path) }

        // Confirmed by reading back, as a device's own write is: a server
        // that names no revision for a while would otherwise have the old
        // one recorded as theirs.
        guard case .written(let theirs) = try await LampSyncConditionalWrite.write(
            try respelled(file.data, at: path), to: path, in: store, condition: .ifRevision(settled)
        ) else { throw Failure.notSettled(path) }
        let now = Int64(Date().timeIntervalSince1970 * 1_000)
        try await LampSyncSettingsStore.update(in: store) { bundle in
            bundle.manifest = try bundle.manifest.recordingWrite(path, revision: theirs, replacing: settled, at: now)
        }
        return theirs
    }

    /// The same content in other bytes: the SQLite file with another writer
    /// version in its header, as a device whose SQLite isn't the one
    /// `LampPublishedSQLite` names would publish it. Nothing a reader takes
    /// in changes. Never the version already there, so a second publication
    /// over a first is other bytes again, even to a store whose revisions
    /// come from the bytes.
    static func respelled(_ packed: Data, at path: String) throws -> Data {
        let header = Data("SQLite format 3\u{0}".utf8)
        guard var database = try? LampZlib.decompress(packed),
              database.count >= 100, database.prefix(header.count) == header
        else { throw Failure.notPacked(path) }
        let start = database.startIndex
        let field = (start + 96)..<(start + 100)
        let current = database[field].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let version = LampPublishedSQLite.writerVersion + (current == LampPublishedSQLite.writerVersion + 1 ? 2 : 1)
        database.replaceSubrange(field, with: withUnsafeBytes(of: version.bigEndian) { Data($0) })
        return try LampZlib.compress(database)
    }
}
