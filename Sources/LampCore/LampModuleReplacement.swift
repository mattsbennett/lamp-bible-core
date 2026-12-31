import Foundation
import GRDB
import LampModuleKit

/// A module file that would replace another one installed, for the person to
/// decide. Its answer is itself, given back: it stands only for the two files
/// it was asked about.
public struct LampModuleReplacementQuestion: Error, Equatable, Sendable {
    public struct Edition: Equatable, Sendable {
        public let name: String
        /// As the module declares it. Only dictionaries and books have one.
        public let version: String?
    }

    public enum FileAge: Equatable, Sendable {
        case older, newer, unknown
    }

    public let moduleID: String
    public let kind: LampModuleKind
    /// Nil where Lamp can't read what is installed.
    public let installed: Edition?
    public let file: Edition
    public let fileAge: FileAge
    let installedDigest: String
    let fileDigest: String

    /// Whether `file` is, byte for byte, the one asked about.
    public func isAbout(_ file: URL) throws -> Bool {
        try LampSyncContentRevision.digest(forFileAt: file) == fileDigest
    }

    func answers(_ question: Self) -> Bool {
        LampExactID.same(moduleID, question.moduleID)
            && installedDigest == question.installedDigest && fileDigest == question.fileDigest
    }

    /// By their versions, where both are numbers and dots and they differ.
    static func age(of file: String?, beside installed: String?) -> FileAge {
        func numbers(_ version: String?) -> [Int]? {
            guard let parts = version?.split(separator: ".", omittingEmptySubsequences: false) else { return nil }
            let numbers = parts.compactMap { $0.utf8.allSatisfy { (0x30...0x39).contains($0) } ? Int($0) : nil }
            return numbers.count == parts.count ? numbers : nil
        }
        guard let file = numbers(file), let installed = numbers(installed) else { return .unknown }
        for index in 0..<max(file.count, installed.count) {
            let (one, other) = (index < file.count ? file[index] : 0, index < installed.count ? installed[index] : 0)
            if one != other { return one < other ? .older : .newer }
        }
        return .unknown
    }
}

public enum LampModuleInstallOutcome: Equatable, Sendable {
    case installed(LampModuleInstallation)
    /// Nothing is changed.
    case asks(LampModuleReplacementQuestion)
}

extension LampLibrary {
    /// What an install does where a module has its ID already.
    enum Replacing {
        case always
        /// Throws `AlreadyInstalled`.
        case never
        /// Asks, unless this is the answer to the same question, what is
        /// installed is the same, or it is the edition agreed to already.
        case asking(LampModuleReplacementQuestion?, agreed: LampModuleRevision?)
    }

    /// Installs a module file the person chose, as `installReporting(from:)`
    /// does, but asks before it replaces a module that isn't the same. The
    /// question given back as `answering` is a yes. It is asked again if
    /// either file has changed since. `agreed` is an installed edition the
    /// person has said may go.
    public func installAsking(
        from url: URL, answering answer: LampModuleReplacementQuestion? = nil, replacing agreed: LampModuleRevision? = nil
    ) throws -> LampModuleInstallOutcome {
        do {
            return .installed(try installReporting(from: url, dating: .localImport, replacing: .asking(answer, agreed: agreed)))
        } catch let question as LampModuleReplacementQuestion {
            return .asks(question)
        }
    }

    /// What to ask before `module` takes the place of what is installed, or
    /// nil where nothing is or it is the same. `picked` is the file as it was
    /// chosen, and `stored` as it would be kept. `existing` is nil where what
    /// is installed can't be read, and `unpacked` is where its archive was
    /// unpacked, if it had to be.
    static func replacementQuestion(
        for module: LampInstalledModule, database: URL, picked: URL, stored: URL,
        over existing: LampInstalledModule?, installed: (database: URL, archive: URL), unpacked: URL
    ) throws -> LampModuleReplacementQuestion? {
        guard let held = [installed.archive, installed.database].first(where: {
            (try? LampFileIdentity(regularFileAt: $0)) != nil
        }) else { return nil }
        let installedDigest = try LampSyncContentRevision.digest(forFileAt: held)
        guard try LampSyncContentRevision.digest(forFileAt: stored) != installedDigest else { return nil }
        let version = declaredVersion(of: module.kind, at: database)
        let edition = existing.map { existing in
            LampModuleReplacementQuestion.Edition(
                name: existing.name,
                version: declaredVersion(of: module.kind, at: installed.database)
                    ?? declaredVersion(of: module.kind, at: unpacked)
            )
        }
        return LampModuleReplacementQuestion(
            moduleID: module.id, kind: module.kind, installed: edition,
            file: .init(name: module.name, version: version),
            fileAge: LampModuleReplacementQuestion.age(of: version, beside: edition?.version),
            installedDigest: installedDigest, fileDigest: try LampSyncContentRevision.digest(forFileAt: picked)
        )
    }

    private static func declaredVersion(of kind: LampModuleKind, at url: URL) -> String? {
        let query: String
        switch kind {
        case .dictionary: query = "SELECT version FROM module_metadata LIMIT 1"
        case .book: query = "SELECT version FROM book_modules LIMIT 1"
        // The version in notes and writings is their file format's.
        case .notes, .devotional, .translation, .commentary, .plan, .highlights, .quiz: return nil
        }
        // A value from outside may be NULL or bytes, which GRDB stops the app on.
        let value = try? inspectionQueue(at: url).read { db in
            try DatabaseValue.fetchOne(db, sql: query)
        }
        let version = value.flatMap(String.fromDatabaseValue)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return version?.isEmpty == false ? version : nil
    }
}
