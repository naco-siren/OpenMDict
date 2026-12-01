import Testing
import Foundation
@testable import PadReaderCore

private typealias Readiness = PendingPageSource.Readiness
private typealias Action = PendingPageSource.Action

/// One input pair and the action it must give.
private struct Row: CustomStringConvertible {
    let source: Readiness?
    let expected: Bool
    let action: Action

    var description: String {
        "(\(source.map { "\($0)" } ?? "nil"), \(expected)) -> \(action)"
    }
}

/// Every `(Readiness?, Bool)` pair, written out by hand so that the table
/// does not depend on how the inputs are enumerated.
private let table: [Row] = [
    Row(source: .opening, expected: false, action: .keepWaiting),
    Row(source: .opening, expected: true, action: .keepWaiting),
    Row(source: .ready, expected: false, action: .resolve),
    Row(source: .ready, expected: true, action: .resolve),
    Row(source: .failed, expected: false, action: .giveUp),
    Row(source: .failed, expected: true, action: .giveUp),
    Row(source: nil, expected: false, action: .sourceGone),
    Row(source: nil, expected: true, action: .keepWaiting),
]

@Suite("PendingPageSource")
struct PendingPageSourceTests {

    @Test("every input pair gives the action in the table", arguments: table)
    fileprivate func decides(_ row: Row) {
        #expect(PendingPageSource.decide(source: row.source, expected: row.expected) == row.action)
    }

    @Test("the table holds all eight input pairs, each once")
    func tableIsExhaustive() {
        let readinesses: [Readiness?] = [.opening, .ready, .failed, nil]
        var all: Set<String> = []
        for source in readinesses {
            for expected in [false, true] {
                all.insert("\(String(describing: source))|\(expected)")
            }
        }
        let listed = table.map { "\(String(describing: $0.source))|\($0.expected)" }
        #expect(listed.count == 8)
        #expect(Set(listed).count == 8)
        #expect(Set(listed) == all)
    }
}
