/// A time for a test to pin Lamp's clock at (`LampLibrary.fixedMilliseconds`).
///
/// The pin doesn't reach everything a library holds: the system dates the
/// files a pass writes, and some rows take the real clock's date. A test whose
/// deletion is to be later than what it deletes needs a pin the real clock
/// won't pass.
enum LampPinnedClock {
    /// In the year 2096.
    static let afterAnyRealDate: Int64 = 4_000_000_000_000
    /// The same time in seconds.
    static let secondsAfterAnyRealDate = Int(afterAnyRealDate / 1_000)
}
