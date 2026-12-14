import Foundation
import LampCore

extension LampLibrary {
    @discardableResult
    func receive(exportAt url: URL) throws -> PortableBackupImport {
        try restorePortableBackup(from: url)
    }
}
