// Copyright (c) 青棠 (Qingtang) / GitHub QuinnTangO. 青棠新写部分适用 ANTI-CLAUDE-LICENSE.md。
import Foundation

extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
