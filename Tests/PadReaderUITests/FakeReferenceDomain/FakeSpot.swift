import PadReaderCore
import PadReaderUI

/// Where the archive is searched: a shelf or a box, as the object the
/// archive had when the reader walked up to it. Two spots can have one id,
/// so a test sees by identity which of them a screen was given.
@MainActor
final class FakeSpot: ScopeSelection {
    let scope: LookupScope

    init(_ scope: LookupScope) {
        self.scope = scope
    }
}
