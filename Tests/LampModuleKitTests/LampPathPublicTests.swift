import LampModuleKit
import Testing

public struct LampPathPublicTests {
    // An inlinable caller cannot rely on package-only helpers, just like the apps.
    @Test @inlinable public func aModuleNameCanShareGraphemesWithBothDelimiters() {
        let name = "\u{301}x\u{600}.lamp"
        #expect(LampPath.removingPrefix("Books/", from: "Books/" + name) == name)
        #expect(LampPath.hasSuffix(".lamp", in: name))
        #expect(!LampPath.hasSuffix(".lamp", in: name + ".tmp"))
    }
}
