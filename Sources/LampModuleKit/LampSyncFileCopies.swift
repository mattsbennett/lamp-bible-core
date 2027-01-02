import Foundation

/// How a folder's other copies of one file are settled.
///
/// Two devices can write a file at once. iCloud then keeps one at its path and
/// the other as an unresolved version of it, or in a new folder renames one to
/// sit beside the path ("notes 2.lamp"). A pass takes each other copy in as
/// the download it would have been, and the copy at the path last. Then it
/// writes only what that copy lacks.
///
/// Resolving a version throws it away. So it is done only where the copy at
/// the path, or the one just written over it, has all that every copy read
/// had, or what it lacks is set aside here for a person to choose, as from any
/// download. And only once the bundle names that copy. Stopped before then,
/// every version is still there, and the next pass settles them. Where the
/// copy the bundle names was written over, that is the pass of any device that
/// has had it, such as the one that wrote it. And it must end: a device with
/// nothing to add writes nothing, or two that settle at once would each make
/// the other a new version, for ever.
/// (`Verification/SyncMerge.lean`: `settlingAtOnceEnds`.)
package enum LampSyncFileCopies {
    /// The files that merge by item, each of whose copies says something of
    /// its own. A library settles those it holds as its own.
    package static func mayBeSettled(_ path: String) -> Bool {
        let kind = LampSyncFolderLayout.kind(of: path)
        return kind == .module(.notes) || kind == .module(.devotionals)
    }

    /// What is done once every copy has been taken in.
    enum Step: Equatable {
        /// Write what is here over the copy at the path, then resolve the rest.
        case send
        /// That copy has it all: resolve the rest, and write nothing.
        case resolve
        /// Change nothing.
        case leave
    }

    /// `tookInEverything` of each copy read, and after the last of them,
    /// whether the library kept more than that copy has (`holdsMore`) or says
    /// the copy answers for all of it (`answered`). With neither, something
    /// changed here meanwhile, or couldn't be told. (`settleStep`.)
    static func step(tookInEverything: Bool, holdsMore: Bool, answered: Bool) -> Step {
        guard tookInEverything else { return .leave }
        return holdsMore ? .send : answered ? .resolve : .leave
    }

    /// Whether a version has to be taken in before it is resolved. Not one the
    /// copy at the path repeats, nor the copy a deletion was of.
    /// (`settleTakes`.)
    static func takes(_ version: String, current: String, deleted: String?, named: String?) -> Bool {
        !LampSyncConditionalWrite.namesSameRevision(version, current)
            && !isTheDeleted(version, deleted: deleted, named: named)
    }

    /// Whether a copy is the one a deletion of this file was of. Taken in, it
    /// would bring back what was deleted, so at the path it is only what the
    /// result is written over. It can also be the one `named` as the member,
    /// written again with the same bytes since, and is then like any other.
    static func isTheDeleted(_ copy: String, deleted: String?, named: String?) -> Bool {
        LampSyncConditionalWrite.namesSameRevision(copy, deleted)
            && !LampSyncConditionalWrite.namesSameRevision(copy, named)
    }

    /// Whether `other`, in the folder of a member the manifest names at
    /// `named`, may hold the bytes named. Only their digest says so: the
    /// name proves nothing, and the file is read before it is believed.
    /// `listed` is the revision in hand for it, without a read. One held
    /// here under its own name is a file of its own. (`besideMayBeTheNamed`.)
    static func mayBeTheNamed(listed: String?, named: String, isHeldHere: Bool) -> Bool {
        !isHeldHere && LampSyncDirectoryStore.isRevision(named) && LampSyncConditionalWrite.namesSameRevision(listed, named)
    }

    /// The revision a settled file takes the place of in the manifest. It is
    /// the one named where that copy was read, or this device has `had` it.
    /// Either way the library took in all it said, and the result has all the
    /// library has. Any other could still come, so the result is only put in
    /// place of the copy at the path. (`settleReplaces`.)
    static func replaces(named: String?, current: String?, read: Set<String>, had: Bool) -> String? {
        named.flatMap { named in
            had || read.contains { LampSyncConditionalWrite.namesSameRevision($0, named) } ? named : nil
        } ?? current
    }
}
