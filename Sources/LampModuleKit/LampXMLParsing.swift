import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

extension XMLParser {
    /// Parses the document, and answers whether all of it was well-formed.
    /// Linux's Foundation answers `true` from `parse()` after reporting an
    /// error to the delegate, where Apple's answers `false`, so the error
    /// is asked as well.
    func parsedWhole() -> Bool {
        parse() && parserError == nil
    }
}
