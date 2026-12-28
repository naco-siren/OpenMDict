import Foundation

/// The first non-nil result of `value`, asked for every 10 ms, or nil after a
/// minute. For what a background queue does: that takes milliseconds, but may
/// start late, or take many times as long, on a busy machine.
func poll<Value>(isolation: isolated (any Actor)? = #isolation,
                 _ value: () throws -> Value?) async throws -> Value? {
    let deadline = Date(timeIntervalSinceNow: 60)
    while true {
        if let found = try value() { return found }
        guard Date() < deadline else { return nil }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

/// Whether a file is at `url`, now or within the time `poll` allows.
func fileAppears(at url: URL) async throws -> Bool {
    try await poll { FileManager.default.fileExists(atPath: url.path) ? true : nil } ?? false
}
