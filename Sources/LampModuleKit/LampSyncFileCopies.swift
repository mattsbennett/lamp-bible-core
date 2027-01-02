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
/// download. And only once the bundle names that copy. Stopped before then, the
/// folder still has every copy, and any device's next pass settles them. And
/// it must end: a device with nothing to add writes nothing, or two
/// that settle at once would each make the other a new version, for ever.
/// (`Verification/SyncMerge.lean`: `settlingAtOnceEnds`.)
enum LampSyncFileCopies {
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
    /// copy at the path repeats, nor the copy a deletion of this file was of,
    /// which would bring back what was deleted. That copy can also be the one
    /// `named` as the member, written again with the same bytes since, and is
    /// then a copy like any other. (`settleTakes`.)
    static func takes(_ version: String, current: String, deleted: String?, named: String?) -> Bool {
        if LampSyncConditionalWrite.namesSameRevision(version, current) { return false }
        return LampSyncConditionalWrite.namesSameRevision(version, named)
            || !LampSyncConditionalWrite.namesSameRevision(version, deleted)
    }

    /// Whether `other`, in the folder of a member the manifest names at
    /// `named`, may hold the bytes named. Only their digest says so: the
    /// name proves nothing, and the file is read before it is believed.
    /// `listed` is the revision in hand for it, without a read. One held
    /// here under its own name is a file of its own. (`besideMayBeTheNamed`.)
    static func mayBeTheNamed(listed: String?, named: String, isHeldHere: Bool) -> Bool {
        !isHeldHere && LampSyncDirectoryStore.isRevision(named) && LampSyncConditionalWrite.namesSameRevision(listed, named)
    }

    /// The revision a settled file takes the place of in the manifest: the one
    /// it names where that copy was read, or else the copy at the path.
    /// (`settleReplaces`.)
    static func replaces(named: String?, current: String?, read: Set<String>) -> String? {
        named.flatMap { named in
            read.contains { LampSyncConditionalWrite.namesSameRevision($0, named) } ? named : nil
        } ?? current
    }
}
