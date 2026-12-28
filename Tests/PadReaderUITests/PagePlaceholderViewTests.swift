#if os(iOS)
import Testing
import UIKit
@testable import PadReaderUI

/// Pins the layout of each `PagePlaceholderView` factory: its symbol and
/// symbol size, its copy and fonts, the spinner, and how wide its column
/// may grow.
@MainActor
@Suite
struct PagePlaceholderViewTests {

    // MARK: - Helpers

    /// Every view below `view`, depth first, in subview order.
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func imageViews(_ view: UIView) -> [UIImageView] {
        descendants(of: view).compactMap { $0 as? UIImageView }
    }

    private func labels(_ view: UIView) -> [UILabel] {
        descendants(of: view).compactMap { $0 as? UILabel }
    }

    private func spinners(_ view: UIView) -> [UIActivityIndicatorView] {
        descendants(of: view).compactMap { $0 as? UIActivityIndicatorView }
    }

    /// The column every factory centres in the view.
    private func column(_ view: UIView) throws -> UIStackView {
        #expect(view.subviews.count == 1)
        return try #require(view.subviews.first as? UIStackView)
    }

    /// The constant of the column's `width <= constant` constraint, if any.
    /// UIKit installs a constraint on a single item on that item, not on
    /// the view that activates it.
    private func widthLimit(_ view: UIView) throws -> CGFloat? {
        let stack = try column(view)
        return stack.constraints.first {
            $0.firstItem === stack && $0.firstAttribute == .width
                && $0.relation == .lessThanOrEqual && $0.secondItem == nil
        }?.constant
    }

    // MARK: - empty

    @Test("empty: 64 pt tertiary symbol over a centred secondary message")
    func emptyLayout() throws {
        let view = PagePlaceholderView.empty(symbol: "tray", message: "Pick a paper")
        let stack = try column(view)
        #expect(stack.axis == .vertical)
        #expect(stack.alignment == .center)
        #expect(stack.spacing == 16)

        let images = imageViews(view)
        #expect(images.count == 1)
        let image = try #require(images.first)
        #expect(image.image?.description.contains("tray") == true)
        #expect(image.preferredSymbolConfiguration == .init(pointSize: 64))
        #expect(image.tintColor == .tertiaryLabel)

        let texts = labels(view)
        #expect(texts.map(\.text) == ["Pick a paper"])
        let label = try #require(texts.first)
        #expect(label.font == UILabel().font)
        #expect(label.textColor == .secondaryLabel)
        #expect(label.textAlignment == .center)

        #expect(spinners(view).isEmpty)
    }

    @Test("empty: at least 32 pt from each side and no width limit")
    func emptyInsets() throws {
        let view = PagePlaceholderView.empty(symbol: "tray", message: "Pick a paper")
        let stack = try column(view)
        let leading = view.constraints.first {
            $0.firstItem === stack && $0.firstAttribute == .leading && $0.secondItem === view
        }
        let trailing = view.constraints.first {
            $0.firstItem === stack && $0.firstAttribute == .trailing && $0.secondItem === view
        }
        #expect(leading?.relation == .greaterThanOrEqual)
        #expect(leading?.constant == 32)
        #expect(trailing?.relation == .lessThanOrEqual)
        #expect(trailing?.constant == -32)
        #expect(try widthLimit(view) == nil)
    }

    // MARK: - loading

    @Test("loading: cup symbol, spinner and title in a row, message below, at most 200 pt wide")
    func loadingLayout() throws {
        let view = PagePlaceholderView.loading(title: "Opening the reply", message: "It appears once the box is read.")
        let stack = try column(view)
        #expect(stack.axis == .vertical)
        #expect(stack.alignment == .center)
        #expect(stack.spacing == 12)
        #expect(stack.arrangedSubviews.count == 3)

        let image = try #require(stack.arrangedSubviews.first as? UIImageView)
        #expect(image.image?.description.contains("cup.and.saucer") == true)
        #expect(image.preferredSymbolConfiguration == .init(pointSize: 36))
        #expect(image.tintColor == .tertiaryLabel)

        let row = try #require(stack.arrangedSubviews[1] as? UIStackView)
        #expect(row.axis == .horizontal)
        #expect(row.spacing == 8)
        let spinner = try #require(row.arrangedSubviews.first as? UIActivityIndicatorView)
        #expect(spinner.style == .medium)
        #expect(spinner.isAnimating)
        #expect(spinners(view).count == 1)

        let title = try #require(row.arrangedSubviews.last as? UILabel)
        #expect(title.text == "Opening the reply")
        #expect(title.font == .systemFont(ofSize: 15, weight: .semibold))
        #expect(title.textColor == .label)
        #expect(title.numberOfLines == 0)

        let message = try #require(stack.arrangedSubviews[2] as? UILabel)
        #expect(message.text == "It appears once the box is read.")
        #expect(message.font == .systemFont(ofSize: 13))
        #expect(message.textColor == .secondaryLabel)
        #expect(message.textAlignment == .center)
        #expect(message.numberOfLines == 0)

        #expect(try widthLimit(view) == 200)
    }

    @Test("loading: shows the text it is given unchanged")
    func loadingFormatsNothing() {
        let box = FakeReferenceDomain.letters
        let view = PagePlaceholderView.loading(title: box.papers[2].key, message: box.title)
        #expect(labels(view).map(\.text) == [box.papers[2].key, box.title])
    }

    // MARK: - status

    @Test("status: given symbol at 36 pt, title and message, no spinner, at most 240 pt wide")
    func statusLayout() throws {
        let view = PagePlaceholderView.status(symbol: "questionmark.folder", title: "Not in this box", message: "Try another shelf.")
        let stack = try column(view)
        #expect(stack.axis == .vertical)
        #expect(stack.alignment == .center)
        #expect(stack.spacing == 12)
        #expect(stack.arrangedSubviews.count == 3)

        let image = try #require(stack.arrangedSubviews.first as? UIImageView)
        #expect(image.image?.description.contains("questionmark.folder") == true)
        #expect(image.preferredSymbolConfiguration == .init(pointSize: 36))
        #expect(image.tintColor == .tertiaryLabel)

        let title = try #require(stack.arrangedSubviews[1] as? UILabel)
        #expect(title.text == "Not in this box")
        #expect(title.font == .systemFont(ofSize: 15, weight: .semibold))
        #expect(title.textColor == .label)
        #expect(title.textAlignment == .center)
        #expect(title.numberOfLines == 0)

        let message = try #require(stack.arrangedSubviews[2] as? UILabel)
        #expect(message.text == "Try another shelf.")
        #expect(message.font == .systemFont(ofSize: 13))
        #expect(message.textColor == .secondaryLabel)
        #expect(message.textAlignment == .center)
        #expect(message.numberOfLines == 0)

        #expect(spinners(view).isEmpty)
        #expect(try widthLimit(view) == 240)
    }

    @Test("every factory leaves the background clear")
    func transparentBackground() {
        let views = [
            PagePlaceholderView.empty(symbol: "tray", message: "m"),
            PagePlaceholderView.loading(title: "t", message: "m"),
            PagePlaceholderView.status(symbol: "tray", title: "t", message: "m"),
        ]
        for view in views {
            #expect(view.backgroundColor == nil)
        }
    }
}
#endif
