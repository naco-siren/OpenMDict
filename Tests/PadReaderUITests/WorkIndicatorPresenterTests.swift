#if os(iOS)
import Testing
import UIKit
@testable import PadReaderUI

/// Pins when what waits for the work indicator goes on.
@MainActor
@Suite
struct WorkIndicatorPresenterTests {

    /// Keeps what it is asked to present, or refuses it as UIKit does when
    /// another screen is up.
    private final class Desk: UIViewController {
        var refuses = false
        private(set) var shown: [UIViewController] = []
        private(set) var animated: [Bool] = []
        override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
            guard !refuses else { return }
            shown.append(controller)
            self.animated.append(animated)
        }
    }

    @Test("It covers the presenter with the message")
    func shown() throws {
        let desk = Desk()
        WorkIndicatorPresenter().show("Carrying the box", over: desk)
        let cover = try #require(desk.shown.first as? WorkIndicatorViewController)
        #expect(PageInspection.texts(cover.view) == ["Carrying the box"])
        #expect(desk.animated == [true])
    }

    @Test("Without an indicator nothing waits and nothing happens")
    func nothingUp() {
        let presenter = WorkIndicatorPresenter()
        var calls = 0
        presenter.hide { calls += 1 }
        let desk = Desk()
        desk.refuses = true
        // UIKit can hold what it made until the pool is drained.
        autoreleasepool { presenter.show("Carrying the box", over: desk) }
        presenter.hide { calls += 1 }
        #expect(calls == 0)
    }
}
#endif
