#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#endif

// LampCore's POSIX calls whose spelling differs by platform. LampModuleKit's
// are in `LampPlatformFile`, which LampCore cannot reach.

/// `read(2)`, named apart from a caller's own `read`.
func systemRead(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
    #if canImport(Darwin)
    Darwin.read(descriptor, buffer, count)
    #elseif canImport(Glibc)
    Glibc.read(descriptor, buffer, count)
    #elseif canImport(Musl)
    Musl.read(descriptor, buffer, count)
    #elseif canImport(Android)
    Android.read(descriptor, buffer, count)
    #endif
}

/// `rename(2)`, over whatever is at `to`, of the paths' own bytes: 0, or
/// the `errno`. Never through a `String`, which would put U+FFFD in place
/// of a name's bytes that are not UTF-8.
func systemRename(_ from: UnsafePointer<CChar>, _ to: UnsafePointer<CChar>) -> Int32 {
    #if canImport(Darwin)
    Darwin.rename(from, to) == 0 ? 0 : errno
    #elseif canImport(Glibc)
    Glibc.rename(from, to) == 0 ? 0 : errno
    #elseif canImport(Musl)
    Musl.rename(from, to) == 0 ? 0 : errno
    #elseif canImport(Android)
    Android.rename(from, to) == 0 ? 0 : errno
    #endif
}

/// A `stat`'s modification time, to the nanosecond: `st_mtimespec` on Apple,
/// `st_mtim` elsewhere.
func modificationTime(_ info: stat) -> (seconds: Int, nanoseconds: Int) {
    #if canImport(Darwin)
    (Int(info.st_mtimespec.tv_sec), Int(info.st_mtimespec.tv_nsec))
    #else
    (Int(info.st_mtim.tv_sec), Int(info.st_mtim.tv_nsec))
    #endif
}
