#if Shaping
#if canImport(Darwin)
import Foundation

/// A value that one thread at a time can use: what `Mutex` is, without needing the newest operating systems.
final class Locked<Value>: @unchecked Sendable {

    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) { self.value = value }

    /// Runs `body` with exclusive access to the value.
    func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
#else
import Synchronization

/// A value that one thread at a time can use.
final class Locked<Value>: @unchecked Sendable {

    private var value: Value
    private let lock = Mutex(())

    init(_ value: Value) { self.value = value }

    /// Runs `body` with exclusive access to the value.
    func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        try lock.withLock { _ in try body(&value) }
    }
}
#endif
#endif
