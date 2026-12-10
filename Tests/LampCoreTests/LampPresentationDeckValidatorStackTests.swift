#if canImport(Darwin)
import Darwin
#endif
import Foundation
import Testing
@testable import LampCore

/// The slide the budget is measured on, outside the Debug guard so the plan
/// pin, which runs in Release too, reads the same slide (Codex, round 1 on
/// record 0145).
enum LampPresentationStackSlides {
    /// Two columns of passages and their citations in frames, a chart in a
    /// frame with a backing and a rule, and a picture behind: of the slides
    /// measured, the one that goes deepest, through composition,
    /// attribution, the layout's reading and the reveal. Its picture behind
    /// is a design's still (record 0127), so `plan` reads the design too.
    static var worst: LampPresentationSlide {
        let chart = LampPresentationBlock(
            id: "chart", kind: .chart, text: "Love by book",
            chart: .init(
                source: .init(strongs: "G26", translationID: "BSB"), by: .book,
                values: [.init(label: "John", value: 7), .init(label: "Romans", value: 9)]
            ),
            frame: "chart"
        )
        return LampPresentationSlide(id: "worst", layout: .twoColumn, blocks: [
            .init(id: "m", kind: .subtitle, text: "Matthew", frame: "a"),
            .init(id: "mq", kind: .quotation, text: "Blessed are the poor in spirit", frame: "a"),
            .init(id: "mc", kind: .citation, text: "Matthew 5:3", frame: "a"),
            .init(id: "l", kind: .subtitle, text: "Luke", frame: "b"),
            .init(id: "lq", kind: .quotation, text: "Blessed are you who are poor", frame: "b"),
            .init(id: "lc", kind: .citation, text: "Luke 6:20", frame: "b"),
            chart,
            .init(id: "bg", kind: .image, assetPath: "Assets/b.jpg", altText: "B", placement: .background),
        ], composition: .init(frames: [
            .init(name: "a", x: 0.05, y: 0.1, width: 0.28, height: 0.8),
            .init(name: "b", x: 0.35, y: 0.1, width: 0.28, height: 0.8),
            .init(
                name: "chart", x: 0.65, y: 0.1, width: 0.32, height: 0.8,
                backing: .init(padding: 30), rule: .init(weight: 8)
            ),
        ]), design: .init(
            page: "Assets/columns.html", settings: ["columns": .number(2)], still: "Assets/b.jpg",
            drawn: .init(with: "w", frames: [.init(name: "a", x: 0.05, y: 0.1, width: 0.28, height: 0.8)])
        ))
    }
}

// Debug only, as record 0100 holds it: under -O the painter's own
// recursion is made a loop in one frame, so its check reads 0 bytes (Codex),
// and Release frames are what the budget leaves aside anyway.
#if DEBUG

/// The validator runs on threads with 512 KB of stack: Swift Testing's, a
/// sync thread decoding a deck on the phone, Studio validating off the main
/// thread. In a Debug build it once came within 21 KB of the end of one, and
/// two changes in slide composition's item 8 ran past it (SIGBUS). These
/// hold it to a budget (record 0100).
///
/// The stack under the call is painted with a pattern before it and read
/// after it; the lowest word no longer holding the pattern is how deep it
/// went. Nothing here is timed.
///
/// Measured on the slide below, in Debug, on 2026-11-30:
///
/// - one `validate` holding every check: 502,728 bytes, 21 KB short of
///   the thread's end;
/// - split into `deckIssues`, `slideIssues`, `slideContentIssues` and
///   `blockIssues`, with the composed plan, the reading, the reveal and the
///   attribution asked in `validate`: 331,368 bytes. Of that, 308,616 is
///   the attribution path alone, under `validate`'s own 28 KB.
///
/// On 2026-12-03, 348,952 bytes once slide composition's later items had
/// grown the getters, and then:
///
/// - with the plan getters asked in turn and handed down (record 0145):
///   270,704 bytes once the composed plan, the layout's reading and the
///   reveal take what they need rather than build it again under
///   themselves;
/// - with the validator's checks handed the reading, both plans and the
///   attribution `validate` asks: 234,288 bytes, under half the thread,
///   and 245,736 as a process's first call, which sets something up once.
///   What is left is `validate`'s own frame, about 67 KB, over the
///   composed plan's 169 KB.
///
/// The budget is 1.25 times the latest warmed figure rounded up to a KB:
/// room for the checks to grow, and short of what came before. The first
/// call's figure is well inside it. Release isn't held
/// here: it reached 190,688 bytes before the split, 140,000 after.
struct LampPresentationDeckValidatorStackTests {
    static let budget = 286 * 1024

    static var worstSlide: LampPresentationSlide { LampPresentationStackSlides.worst }

    @Test func theValidatorStaysInsideItsStackBudget() throws {
        let deck = LampPresentationDeck(id: "stack", title: "Stack", slides: [Self.worstSlide])
        let measured = try #require(StackPainter.depth { _ = LampPresentationDeckValidator.validate(deck) })
        #expect(measured.threadStack >= 512 * 1024)
        #expect(measured.bytes > 0)
        #expect(measured.bytes <= Self.budget, "validate reached \(measured.bytes) bytes of stack; its budget is \(Self.budget)")
    }

    /// The painter sees stack it was shown: a chain of frames each writing
    /// 512 bytes reads as at least their sum.
    @Test func thePainterSeesTheStackUsed() throws {
        let measured = try #require(StackPainter.depth { _ = StackPainter.descend(64) })
        #expect(measured.bytes >= 64 * 512, "\(measured.bytes)")
        #expect(measured.bytes < 256 * 1024, "\(measured.bytes)")
    }
}

/// How deep a piece of work goes into a thread's stack.
enum StackPainter {
    static let pattern: UInt64 = 0xA5A5_A5A5_A5A5_A5A5

    /// An address in the caller's frame, near its stack pointer.
    @inline(never) static func here() -> UInt {
        var marker: UInt64 = 0
        return withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
    }

    @inline(never) static func paint(from low: UInt, to high: UInt) {
        memset(UnsafeMutableRawPointer(bitPattern: low)!, 0xA5, Int(high - low))
    }

    @inline(never) static func lowestTouched(from low: UInt, to high: UInt) -> UInt {
        var address = low
        while address < high, UnsafePointer<UInt64>(bitPattern: address)!.pointee == pattern { address += 8 }
        return address
    }

    /// Frames each writing 512 bytes on the stack, `count` deep. (A
    /// temporary allocation this small is on the stack; a large one isn't.)
    @inline(never) static func descend(_ count: Int) -> UInt64 {
        let own = withUnsafeTemporaryAllocation(of: UInt64.self, capacity: 64) { buffer in
            for index in buffer.indices { buffer[index] = UInt64(count &+ index) }
            return buffer.reduce(0, &+)
        }
        return count == 0 ? own : descend(count - 1) &+ own
    }

    #if !canImport(Darwin)
    /// The bounds of the memory mapping that holds `address`, from
    /// `/proc/self/maps`.
    static func mapping(holding address: UInt) -> (low: UInt, high: UInt)? {
        // Read to its end: String(contentsOfFile:) stops at a /proc file's
        // first page.
        guard let file = FileHandle(forReadingAtPath: "/proc/self/maps") else { return nil }
        let maps = String(decoding: file.readDataToEndOfFile(), as: UTF8.self)
        for line in maps.split(separator: "\n") {
            let bounds = line.prefix { $0 != " " }.split(separator: "-")
            guard bounds.count == 2, let low = UInt(bounds[0], radix: 16), let high = UInt(bounds[1], radix: 16)
            else { continue }
            if low <= address && address < high { return (low, high) }
        }
        return nil
    }
    #endif

    /// Runs `work` on a new thread with `size` bytes of stack, and answers
    /// how many bytes of it `work` reached below its caller; nil where it
    /// has not finished in a minute, so work that never ends fails the
    /// test rather than holding the run.
    static func depth(size: Int = 512 * 1024, _ work: @escaping @Sendable () -> Void) -> (bytes: Int, threadStack: Int)? {
        final class Result: @unchecked Sendable { var bytes = 0; var threadStack = 0 }
        let result = Result()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            #if canImport(Darwin)
            let top = UInt(bitPattern: pthread_get_stackaddr_np(pthread_self()))
            let size = pthread_get_stacksize_np(pthread_self())
            #else
            // The mapping the stack is in, below its guard page: glibc's
            // pthread_getattr_np is not visible to Swift.
            let stack = mapping(holding: here())!
            let top = stack.high
            let size = Int(stack.high - stack.low)
            #endif
            // Clear of the guard page at the bottom, and of the frames of
            // `paint` and `memset` at the top.
            let low = top - UInt(size) + 16 * 1024
            let start = here()
            let high = start - 4 * 1024
            paint(from: low, to: high)
            work()
            let touched = lowestTouched(from: low, to: high)
            result.bytes = touched == high ? 0 : Int(start - touched)
            result.threadStack = size
            done.signal()
        }
        thread.stackSize = size
        thread.start()
        guard done.wait(timeout: .now() + 60) == .success else { return nil }
        return (result.bytes, result.threadStack)
    }
}

#endif
