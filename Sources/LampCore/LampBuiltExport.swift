import Foundation
import LampModuleKit

/// A file or folder made ready, whole, in a temporary folder of its own, to be
/// put where the person chooses. What is said of it is what goes. `remove` it
/// whatever becomes of it.
public struct LampBuiltExport: Sendable {
    public enum PlaceError: Error, Equatable, Sendable {
        /// Something else is there than when the person chose the place.
        case taken
    }

    public let url: URL
    public let isFolder: Bool
    /// The pictures and recordings in it.
    public let mediaCount: Int
    /// Those its words lead to that couldn't be used. Each link to one is its
    /// caption.
    public let missing: Int
    /// A file's length, or 0 for a folder.
    public let size: Int64

    /// `make` is given the temporary folder, and makes the one thing in it.
    static func build(
        in temporary: URL, _ make: (URL) throws -> (url: URL, isFolder: Bool, mediaCount: Int, missing: Int)
    ) throws -> LampBuiltExport {
        let folder = temporary.appendingPathComponent("lamp-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let (url, isFolder, mediaCount, missing) = try make(folder)
            let size = isFolder ? 0 : try LampFileIdentity(regularFileAt: url).size
            return LampBuiltExport(url: url, isFolder: isFolder, mediaCount: mediaCount, missing: missing, size: size)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    public func remove() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    /// Puts the file at `destination`, in one step: over the file `expected`
    /// describes, which the person agreed to replace, or where nothing is.
    public func place(at destination: URL, replacing expected: LampFileIdentity?) throws {
        try beside(destination.deletingLastPathComponent()) { staging in
            let placement = LampExclusivePlacement(stagingFolder: staging)
            let staged = try placement.stage(copyOf: url)
            do { try Task.checkCancellation() } catch { try? FileManager.default.removeItem(at: staged); throw error }
            guard let expected, LampExclusivePlacement.FileIdentity(of: destination) != nil else {
                if case .leftAlone = try placement.place(staged: staged, at: destination) { throw PlaceError.taken }
                return
            }
            let moves = LampExclusivePlacement.Moves.system
            let replaced = try moves.replace(expected, at: destination, with: staged) { other in
                let name = "\(UUID().uuidString.prefix(8))-\(destination.lastPathComponent)"
                guard moves.moveExclusively(other, to: destination.deletingLastPathComponent().appendingPathComponent(name)) == 0
                else { throw PlaceError.taken }
            }
            guard replaced == .replaced else { throw PlaceError.taken }
        }
    }

    /// Puts the folder in `parent`, under the first name nothing has.
    public func place(in parent: URL) throws -> URL {
        try beside(parent) { staging in
            let copy = staging.appendingPathComponent("folder", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: copy) }
            try FileManager.default.copyItem(at: url, to: copy)
            var number = 1
            while true {
                try Task.checkCancellation()
                let name = url.lastPathComponent + (number == 1 ? "" : " \(number)")
                let place = parent.appendingPathComponent(name, isDirectory: true)
                number += 1
                do {
                    // Never over anything.
                    try FileManager.default.moveItem(at: copy, to: place)
                    return place
                } catch where LampExclusivePlacement.FileIdentity(of: place) != nil {
                    continue
                }
            }
        }
    }

    /// A hidden folder on the destination's own disk, from which a rename puts
    /// a thing in place whole. It goes only once empty: another's file that
    /// could not be put back would be in it.
    private func beside<T>(_ parent: URL, _ body: (URL) throws -> T) throws -> T {
        let scope = LampSecurityScope(parent)
        defer { scope.end() }
        let staging = parent.appendingPathComponent(".lamp-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { rmdir(staging.path) }
        return try body(staging)
    }
}
