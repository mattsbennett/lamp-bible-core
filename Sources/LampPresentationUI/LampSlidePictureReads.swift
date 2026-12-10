#if canImport(SwiftUI)
import Foundation
import SwiftUI

/// Where small slides' pictures are read off the main thread
/// (`lampSlidePicturesOffMain`): a few at a time, so a fast scroll doesn't
/// start a read for every slide it passes, and a slide scrolled past before
/// its turn is never read.
enum LampSlidePictureReads {
    /// At most three at once: enough for a list bringing a row of slides
    /// on screen at a time, without a fast scroll taking every core.
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "Lamp slide pictures"
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Runs `read` on the queue and waits for it, or for it to be dropped
    /// unstarted when the task asking is cancelled, as a slide scrolled
    /// past cancels its own. Begun, `read` is told whether it has since
    /// been cancelled, to stop between one picture and the next.
    ///
    /// A slide not yet on screen, as a list lays out a little ahead, waits
    /// behind those that are (`visible`); one whose row comes on screen or
    /// goes off while it waits moves up or down the line (`following`;
    /// Codex, round 4).
    static func read(
        visible: Bool = true,
        following priority: Priority? = nil,
        _ read: @escaping @Sendable (_ cancelled: @escaping @Sendable () -> Bool) -> Void
    ) async {
        let operation = Read(read)
        if let priority { priority.add(operation) } else { operation.queuePriority = visible ? .high : .normal }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
                operation.completionBlock = {
                    priority?.remove(operation)
                    finished.resume()
                }
                queue.addOperation(operation)
            }
        } onCancel: {
            operation.cancel()
        }
    }

    /// Whether the reads a row waits for are for a row on screen: changed
    /// as it scrolls on or off, it moves those not yet begun up or down.
    final class Priority: @unchecked Sendable {
        private let lock = NSLock()
        private var visible = false
        private var reads: [ObjectIdentifier: Operation] = [:]
        private var addedHook: (@Sendable () -> Void)?

        /// Run as a read joins the line: for a test to wait on.
        var added: (@Sendable () -> Void)? {
            get { lock.lock(); defer { lock.unlock() }; return addedHook }
            set { lock.lock(); addedHook = newValue; lock.unlock() }
        }

        var isVisible: Bool {
            get { lock.lock(); defer { lock.unlock() }; return visible }
            set {
                lock.lock()
                visible = newValue
                for read in reads.values { read.queuePriority = newValue ? .high : .normal }
                lock.unlock()
            }
        }

        /// Where each read waiting or under way stands in the line: for tests.
        var queued: [Operation.QueuePriority] {
            lock.lock(); defer { lock.unlock() }
            return reads.values.map(\.queuePriority)
        }

        fileprivate func add(_ read: Operation) {
            lock.lock()
            read.queuePriority = visible ? .high : .normal
            reads[ObjectIdentifier(read)] = read
            let added = addedHook
            lock.unlock()
            added?()
        }

        fileprivate func remove(_ read: Operation) {
            lock.lock()
            reads[ObjectIdentifier(read)] = nil
            lock.unlock()
        }
    }
}

extension LampSlidePictureReads {
    /// Runs `read` once no other slide is reading the file at `url`: slides
    /// sharing a photo, coming on screen together, read it once between
    /// them, and the others find it read, rather than taking every worker
    /// to read it again (Codex, rounds 1 and 2).
    static func inTurn(at url: URL?, _ read: () -> Void) {
        guard let url else { return read() }
        let path = url.standardizedFileURL.path
        turnsLock.lock()
        let turn = turns[path] ?? Turn()
        turn.waiting += 1
        turns[path] = turn
        turnsLock.unlock()

        turn.lock.lock()
        read()
        turn.lock.unlock()

        turnsLock.lock()
        turn.waiting -= 1
        if turn.waiting == 0 { turns[path] = nil }
        turnsLock.unlock()
    }

    /// A file's turn, and how many slides wait for it or hold it: let go
    /// when none do, so the table keeps no file no slide is reading.
    private final class Turn {
        let lock = NSLock()
        var waiting = 0
    }

    private static let turnsLock = NSLock()
    nonisolated(unsafe) private static var turns: [String: Turn] = [:]
}

/// One slide's read, told as it goes whether it has been cancelled.
private final class Read: Operation, @unchecked Sendable {
    private let read: @Sendable (_ cancelled: @escaping @Sendable () -> Bool) -> Void

    init(_ read: @escaping @Sendable (_ cancelled: @escaping @Sendable () -> Bool) -> Void) {
        self.read = read
    }

    override func main() {
        read { self.isCancelled }
    }
}

extension EnvironmentValues {
    /// Whether a small slide reads its pictures off the main thread: where
    /// they aren't read yet, it draws its ground alone and reads them, then
    /// draws itself whole. For a list of slides, which brings many on
    /// screen at once; a slide shown alone reads them as it draws, so it
    /// is never drawn without them.
    public var lampSlidePicturesOffMain: Bool {
        get { self[LampSlidePicturesOffMainKey.self] }
        set { self[LampSlidePicturesOffMainKey.self] = newValue }
    }
}

private struct LampSlidePicturesOffMainKey: EnvironmentKey {
    static let defaultValue = false
}
#endif
