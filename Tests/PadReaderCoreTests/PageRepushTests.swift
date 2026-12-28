import Testing
import Foundation
@testable import PadReaderCore

@Suite("PageRepush")
struct PageRepushTests {

    private typealias Phase = PageRepush.Phase
    private static let phases: [PageRepush.Phase] = [.waiting, .shown, .missing]

    // MARK: - Every cell of the table

    @Test("A waiting newcomer keeps a waiting page and asks for a resolver")
    func waitingOverWaiting() {
        #expect(PageRepush.decide(open: .waiting, new: .waiting)
                == .init(choice: .keepOpen, needsResolver: true))
    }

    @Test("A waiting newcomer never replaces shown content")
    func waitingOverShown() {
        #expect(PageRepush.decide(open: .shown, new: .waiting)
                == .init(choice: .keepOpen, needsResolver: false))
    }

    @Test("A waiting newcomer replaces a missing page and asks for a resolver")
    func waitingOverMissing() {
        #expect(PageRepush.decide(open: .missing, new: .waiting)
                == .init(choice: .takeNew, needsResolver: true))
    }

    @Test("A newcomer that is not waiting always takes the place", arguments: phases)
    func settledNewcomerWins(open: PageRepush.Phase) {
        for new in [Phase.shown, .missing] {
            #expect(PageRepush.decide(open: open, new: new)
                    == .init(choice: .takeNew, needsResolver: false))
        }
    }

    // MARK: - Properties over the whole table

    /// The page that stays, by phase.
    private func kept(open: Phase, new: Phase) -> Phase {
        PageRepush.decide(open: open, new: new).choice == .keepOpen ? open : new
    }

    @Test("Shown content is only ever replaced by a page that is not waiting")
    func shownContentSurvives() {
        for new in Self.phases {
            let result = kept(open: .shown, new: new)
            #expect(result != .waiting)
        }
    }

    @Test("A resolver is asked for exactly when the page that stays is waiting")
    func resolverMatchesWaiting() {
        for open in Self.phases {
            for new in Self.phases {
                let decision = PageRepush.decide(open: open, new: new)
                #expect(decision.needsResolver == (kept(open: open, new: new) == .waiting),
                        "open \(open), new \(new)")
            }
        }
    }

    @Test("The same request twice gives the same page as once")
    func repeatingIsStable() {
        for open in Self.phases {
            for new in Self.phases {
                let once = kept(open: open, new: new)
                let twice = kept(open: once, new: new)
                #expect(once == twice, "open \(open), new \(new)")
            }
        }
    }
}
