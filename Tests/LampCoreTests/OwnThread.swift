import Foundation

/// Runs its tasks on a thread of its own, so a test can wait for one
/// without needing a second thread from the pool every test shares.
final class OwnThread: TaskExecutor {
    private let queue = DispatchQueue(label: "OwnThread")

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
