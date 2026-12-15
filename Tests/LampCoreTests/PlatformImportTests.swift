import Foundation
import Testing

/// Core builds where Apple's frameworks are missing, so a module only some
/// platforms have is imported inside an `#if canImport(...)`. A whole-package
/// Linux build cannot say so on its own: the first module that fails to
/// compile hides every import after it. This reads them all instead.
///
/// It reads with a small lexer, not Swift's parser. Comments, strings and
/// regex literals are blanked first. It refuses any import line it can't
/// read whole, and credits only a plain `&&` chain of `canImport` terms. A
/// form it misreads would need a Swift construct core doesn't use. The Linux
/// build is the real check, and catches what this misses once it compiles
/// past LampModuleKit. Going further would need swift-syntax, which isn't
/// worth a test dependency.
struct PlatformImportTests {
    /// Apple's frameworks, and the C libraries Apple's platforms have.
    static let appleModules: Set<String> = [
        "AppKit", "AVFoundation", "Combine", "Compression", "CoreFoundation", "CoreGraphics",
        "CoreImage", "CoreText", "CryptoKit", "Darwin", "FoundationModels", "ImageIO", "Network",
        "OSLog", "os", "QuartzCore", "Security", "SQLite3", "SwiftUI", "UIKit",
        "UniformTypeIdentifiers", "WebKit",
    ]

    /// Modules only Apple has, so a branch that needs one is on Apple, where
    /// every one of `appleModules` is there too, apart from `perPlatform`.
    static let appleOnlyGuards: Set<String> = ["AppKit", "SwiftUI", "UIKit"]

    /// Apple's modules that only some of Apple's platforms have: AppKit
    /// only on the Mac, UIKit only on the iPhone.
    static let perPlatform: Set<String> = ["AppKit", "UIKit"]

    /// Modules every platform core builds on has: the toolchain's, the
    /// package's own targets and its dependencies. Any other module, Apple's
    /// or not, is imported under its own `canImport`, so a new one is
    /// decided, not assumed portable.
    static let portableModules: Set<String> = [
        "CLampZlib", "Dispatch", "Foundation", "GRDB", "LampCore", "LampDeflate", "LampIntelligence",
        "LampModuleKit", "LampPresentationUI", "LampTestSupport", "Markdown", "Observation", "Testing", "XCTest",
    ]

    @Test func everyPlatformModuleIsImportedUnderCanImport() throws {
        let root = SyncModel.packageRoot
        var unguarded: [String] = []
        var files = 0
        for directory in ["Sources", "Tests"] {
            let base = root.appendingPathComponent(directory)
            let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                files += 1
                let relative = String(url.path.dropFirst(root.path.count + 1))
                let source = try String(contentsOf: url, encoding: .utf8)
                unguarded += Self.unguardedImports(in: source).map { "\(relative):\($0.line): import \($0.module)" }
            }
        }
        #expect(files > 500)
        #expect(unguarded.isEmpty, "Imported without #if canImport: \(unguarded)")
    }

    /// The reader itself, on the forms core uses and the ones it must refuse.
    @Test func anImportIsGuardedOnlyWhereItsBranchSaysTheModuleIsThere() {
        // Quoted, so this file's own scan does not read them as imports.
        let lines = [
            "import CryptoKit",                    // 1: refused
            "import Foundation",
            "#if canImport(CryptoKit)",
            "import CryptoKit",
            "#else",
            "import Crypto",                       // swift-crypto is linked wherever CryptoKit is not
            "#endif",
            "#if DEBUG",
            "import Darwin",                       // 9: refused
            "#endif",
            "@preconcurrency import SwiftUI",      // 11: refused
            "#if canImport(Darwin)",
            "#else",
            "import Darwin",                       // 14: refused, where Darwin is missing
            "#endif",
            "#if canImport(Darwin)",
            "import Darwin",
            "#elseif canImport(Glibc)",
            "import Glibc",
            "#else",
            "import Glibc",                        // 21: refused, Windows comes here too
            "#endif",
            "#if !canImport(Darwin)",
            "import Darwin",                       // 24: refused
            "#endif",
            "#if canImport(SwiftUI)",
            "import CoreGraphics",
            "import AppKit",                       // 28: refused, an iPhone has SwiftUI and no AppKit
            "#if canImport(FoundationXML)",
            "import FoundationXML",
            "#endif",
            "import FoundationXML",                // 32: refused, Apple has none
            "import Crypto",                       // 33: refused, Apple has CryptoKit
            "#endif",
            "#if canImport(CoreFoundation)",
            "import CryptoKit",                    // 36: refused, CoreFoundation is not only Apple's
            "#endif",
            "#if DEBUG || canImport(CryptoKit)",
            "import CryptoKit",                    // 39: refused, DEBUG alone comes here
            "#endif",
            "import struct CoreGraphics.CGRect",   // 41: refused
            "#if canImport(CryptoKit) && DEBUG",
            "import CryptoKit",
            "#else",
            "import Crypto",                       // 45: refused, CryptoKit can be here
            "#endif",
            "internal import Darwin",              // 47: refused
            "import\tDarwin",                      // 48: refused
            "#if !(canImport(Darwin))",
            "import Darwin",                       // 50: refused
            "#endif",
            "#if os(Linux) // canImport(Darwin)",
            "import Darwin",                       // 53: refused
            "#endif",
            "#if (canImport(UIKit)) && os(iOS)",
            "@preconcurrency public import UIKit",
            "#endif",
            "#if !(DEBUG && canImport(Darwin) && TRACE)",
            "import Darwin",                       // 59: refused
            "#endif",
            "/*",
            "#if canImport(Darwin)",
            "*/",
            "import Darwin",                       // 64: refused, the #if was a comment
            "/* #if canImport(Darwin) */",
            "import Darwin",                       // 66: refused
            "#if canImport(CryptoKit) // Apple",
            "import CryptoKit",
            "#else",
            "import Crypto",
            "#endif",
            "#if DEBUG /* && canImport(Darwin) */",
            "import Darwin",                       // 73: refused
            "#endif",
            "import Darwin;",                      // 75: refused, not read whole
            "import Foundation; import Darwin",    // 76: refused, not read whole
            "import Foundation // the rest",
        ]
        #expect(Self.unguardedImports(in: lines.joined(separator: "\n")).map(\.line)
            == [1, 9, 11, 14, 21, 24, 28, 32, 33, 36, 39, 41, 45, 47, 48, 50, 53, 59, 64, 66, 73, 75, 76])
    }

    /// Comments and literals are read as Swift reads them: an import or a
    /// directive in one is not code, and code after one on a line is.
    @Test func commentsAndLiteralsAreNotCode() {
        let source = [
            "/* POSIX helpers */ import Darwin",          // 1: refused
            "/* outer /* inner */ still the comment",
            "#if canImport(Darwin)",
            "*/",
            "import Darwin",                              // 5: refused, the #if was a comment
            "let text = \"import Darwin\"",
            "let block = \"\"\"",
            "import Darwin",
            "#if canImport(Darwin)",
            "\"\"\"",
            "let raw = #\"\\\"import Darwin\"#",
            "let mixed = \"a \\(f(\")\")) b\" ; let pattern = #/\\(/#",
            "#if canImport(CryptoKit) /* Apple */",
            "import CryptoKit",
            "#else",
            "import Crypto",
            "#endif",
            "import Darwin // a comment, then",           // 18: refused
            "let found = #/foo\\/#bar\"\"\"baz/#",
            "import Darwin",                              // 20: refused, after the regex
            "let version = 1; import Darwin",             // 21: refused, not read
            "let version = 1; import Foundation",         // 22: refused, not read
            "import ObjectiveC",                          // 23: refused, not known to be portable
            "#if canImport(ObjectiveC)",
            "import ObjectiveC",
            "#endif",
            "import Observation",
        ].joined(separator: "\n")
        #expect(Self.unguardedImports(in: source).map(\.line) == [1, 5, 18, 20, 21, 22, 23])
        let crlf = source.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(Self.unguardedImports(in: crlf).map(\.line) == [1, 5, 18, 20, 21, 22, 23])
    }

    /// `source` with every comment, string literal and regex literal blanked
    /// to spaces, line breaks kept, so whatever is left on a line is code.
    /// Block comments nest, as Swift's do; an interpolation in a string is
    /// code again until its parenthesis closes.
    static func code(_ source: String) -> String {
        let text = Array(source.unicodeScalars)
        var out = String.UnicodeScalarView()
        enum Context { case code(parentheses: Int), string(hashes: Int, multiline: Bool) }
        var stack: [Context] = [.code(parentheses: 0)]
        var blockDepth = 0
        var i = 0
        func at(_ k: Int) -> Unicode.Scalar? { k < text.count ? text[k] : nil }
        func blank(_ range: Range<Int>) {
            for k in range where k < text.count { out.append(text[k] == "\n" || text[k] == "\r" ? text[k] : " ") }
        }
        while i < text.count {
            let c = text[i]
            if blockDepth > 0 {
                if c == "/", at(i + 1) == "*" { blockDepth += 1; blank(i..<i + 2); i += 2; continue }
                if c == "*", at(i + 1) == "/" { blockDepth -= 1; blank(i..<i + 2); i += 2; continue }
                blank(i..<i + 1); i += 1; continue
            }
            switch stack[stack.count - 1] {
            case .code(let parentheses):
                if c == "/", at(i + 1) == "/" {
                    var end = i
                    while end < text.count, text[end] != "\n", text[end] != "\r" { end += 1 }
                    blank(i..<end); i = end; continue
                }
                if c == "/", at(i + 1) == "*" { blockDepth = 1; blank(i..<i + 2); i += 2; continue }
                var j = i
                while at(j) == "#" { j += 1 }
                let hashes = j - i
                if at(j) == "\"" {
                    let multiline = at(j + 1) == "\"" && at(j + 2) == "\""
                    let opening = hashes + (multiline ? 3 : 1)
                    blank(i..<i + opening); i += opening
                    stack.append(.string(hashes: hashes, multiline: multiline))
                    continue
                }
                if hashes > 0, at(j) == "/" {
                    // An extended regex literal, `#/.../#`, to its closing `/#`s.
                    var end = j + 1
                    while end < text.count, !(text[end] == "/" && (0..<hashes).allSatisfy({ at(end + 1 + $0) == "#" })) {
                        end += text[end] == "\\" ? 2 : 1
                    }
                    blank(i..<end + 1 + hashes); i = end + 1 + hashes; continue
                }
                if c == "(" { stack[stack.count - 1] = .code(parentheses: parentheses + 1) }
                if c == ")" {
                    if parentheses == 0, stack.count > 1 {
                        stack.removeLast(); blank(i..<i + 1); i += 1; continue
                    }
                    stack[stack.count - 1] = .code(parentheses: parentheses - 1)
                }
                out.append(c); i += 1
            case .string(let hashes, let multiline):
                if c == "\\", (0..<hashes).allSatisfy({ at(i + 1 + $0) == "#" }) {
                    let escaped = i + 1 + hashes
                    if at(escaped) == "(" {
                        blank(i..<escaped + 1); i = escaped + 1
                        stack.append(.code(parentheses: 0))
                    } else {
                        blank(i..<escaped + 1); i = escaped + 1
                    }
                    continue
                }
                let quotes = multiline ? 3 : 1
                if (0..<quotes).allSatisfy({ at(i + $0) == "\"" }),
                   (0..<hashes).allSatisfy({ at(i + quotes + $0) == "#" }) {
                    blank(i..<i + quotes + hashes); i += quotes + hashes
                    stack.removeLast(); continue
                }
                if !multiline, c == "\n" { stack.removeLast() }
                blank(i..<i + 1); i += 1
            }
        }
        return String(out)
    }

    /// The platform modules `source` imports where its branch does not say
    /// the module is there.
    static func unguardedImports(in source: String) -> [(line: Int, module: String)] {
        // A CRLF is one Character, so lines are split at any line break.
        let lines = code(source).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // For each open `#if`, its conditions so far, and the one of the
        // branch now being read (nil in an `#else`).
        var open: [(conditions: [String], branch: String?)] = []
        var found: [(line: Int, module: String)] = []
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("#if") {
                let condition = Self.condition(line.dropFirst(3))
                open.append(([condition], condition))
            } else if line.hasPrefix("#elseif"), !open.isEmpty {
                let condition = Self.condition(line.dropFirst(7))
                open[open.count - 1].conditions.append(condition)
                open[open.count - 1].branch = condition
            } else if line.hasPrefix("#else"), !open.isEmpty {
                open[open.count - 1].branch = nil
            } else if line.hasPrefix("#endif") {
                _ = open.popLast()
            } else if let read = importedModule(line) {
                // An import this reader cannot read whole is refused, not
                // guessed at: write it as `import M`.
                guard let module = read else {
                    found.append((index + 1, "unreadable: \(line)"))
                    continue
                }
                guard !portableModules.contains(module) else { continue }
                let guarded = open.contains { frame in
                    guard let branch = frame.branch else {
                        // swift-crypto is linked wherever CryptoKit is not.
                        return module == "Crypto" && frame.conditions == ["canImport(CryptoKit)"]
                    }
                    let required = requiredImports(branch)
                    return required.contains(module)
                        || (appleModules.subtracting(perPlatform).contains(module)
                            && !required.isDisjoint(with: appleOnlyGuards))
                }
                if !guarded { found.append((index + 1, module)) }
            }
        }
        return found
    }

    /// For a line that is an import, the module it names, or nil inside if
    /// the line is not in a form read here: `import M`, `import M.Sub` or
    /// `import struct M.Name`, after any attributes and access level, its
    /// comments already blanked. Nil for a line that is not an import.
    static func importedModule(_ line: String) -> String?? {
        var words = line.split(whereSeparator: \.isWhitespace).drop { $0.hasPrefix("@") }
        let access: Set<Substring> = ["fileprivate", "internal", "package", "private", "public"]
        if let first = words.first, access.contains(first) { words = words.dropFirst() }
        guard let first = words.first, first == "import" || first.hasPrefix("import;") else {
            // An import after another statement on its line is not read.
            let statements = line.split(separator: ";").dropFirst()
            return statements.contains { importedModule(String($0).trimmingCharacters(in: .whitespaces)) != nil }
                ? .some(nil) : nil
        }
        let declaration = words.joined(separator: " ")
        let identifier = "[A-Za-z_][A-Za-z0-9_]*"
        let form = try! Regex(
            "^import (?:(?:class|enum|func|let|protocol|struct|typealias|var) )?(\(identifier))(?:\\.\(identifier))*$"
        )
        guard let match = declaration.wholeMatch(of: form), let module = match.output[1].substring else {
            return .some(nil)
        }
        return String(module)
    }

    /// A directive's condition, its comments already blanked.
    static func condition(_ text: Substring) -> String {
        text.trimmingCharacters(in: .whitespaces)
    }

    /// The modules a branch condition requires: each `canImport(M)` that is
    /// a whole term of a plain `&&` chain. A condition with an `||` or a
    /// `!` anywhere requires none, as reading what it requires would mean
    /// parsing it; write such a guard as its own `#if canImport`.
    static func requiredImports(_ condition: String) -> Set<String> {
        let code = condition
        guard !code.contains("||"), !code.contains("!") else { return [] }
        var modules: Set<String> = []
        for term in code.components(separatedBy: "&&") {
            var term = Substring(term.trimmingCharacters(in: .whitespaces))
            while term.hasPrefix("("), term.hasSuffix(")") {
                term = Substring(term.dropFirst().dropLast().trimmingCharacters(in: .whitespaces))
            }
            guard term.hasPrefix("canImport("), term.hasSuffix(")") else { continue }
            let module = term.dropFirst("canImport(".count).dropLast().trimmingCharacters(in: .whitespaces)
            if module.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) { modules.insert(module) }
        }
        return modules
    }
}
