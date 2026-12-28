#if os(iOS)
import Testing
import UIKit
import PadReaderUI

/// Pins the cover a shell puts over its window while work goes on.
@MainActor
@Suite(.serialized)
struct WorkIndicatorViewControllerTests {

    @Test("It covers the screen, dims it, and turns above the message")
    func looks() throws {
        let indicator = WorkIndicatorViewController(message: "Sorting the letters")
        #expect(indicator.modalPresentationStyle == .overFullScreen)
        #expect(indicator.modalTransitionStyle == .crossDissolve)

        let window = PageInspection.hostController(indicator)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        #expect(PageInspection.texts(indicator.view) == ["Sorting the letters"])
        #expect(indicator.view.backgroundColor == UIColor.black.withAlphaComponent(0.4))
        let spinner = try #require(PageInspection.descendants(of: indicator.view)
            .compactMap { $0 as? UIActivityIndicatorView }.first)
        #expect(spinner.isAnimating)
    }

    @Test("A long message wraps on a card of at most four fifths of the width")
    func longMessage() throws {
        let indicator = WorkIndicatorViewController(
            message: String(repeating: "Sorting the letters of the harbour master by year. ", count: 8))
        let window = PageInspection.hostController(indicator, size: CGSize(width: 400, height: 800))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let card = try #require(indicator.view.subviews.first)
        #expect(card.frame.width <= 320.5)
        #expect(abs(card.frame.midX - indicator.view.bounds.midX) < 1)
        let label = try #require(PageInspection.descendants(of: card).compactMap { $0 as? UILabel }.first)
        #expect(label.frame.height > label.font.lineHeight * 2)
        #expect(card.bounds.contains(label.frame))
    }
}
#endif
