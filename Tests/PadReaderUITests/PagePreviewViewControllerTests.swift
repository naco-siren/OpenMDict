#if os(iOS)
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the context-menu preview: what it shows for a page whose title
/// differs from its key, and the size it asks for.
@MainActor
@Suite
struct PagePreviewViewControllerTests {

    private static let box = FakeReferenceDomain.letters
    private static let paper = FakeReferenceDomain.letters.papers[2]

    /// A paper whose title differs from its key, so a preview that shows
    /// the key instead of the title is caught.
    private static let page = PageItem(
        entry: EntryReference(sourceID: box.id, key: paper.key),
        sourceTitle: box.title,
        title: paper.title
    )

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func labels(_ vc: UIViewController) -> [UILabel] {
        descendants(of: vc.view).compactMap { $0 as? UILabel }
    }

    @Test("shows the page's display title and its source's title, not the key")
    func showsTitles() throws {
        #expect(Self.page.displayTitle != Self.paper.key)
        let vc = PagePreviewViewController(page: Self.page, symbol: "doc.text")
        let texts = labels(vc)
        #expect(texts.count == 2)
        let title = try #require(texts.first)
        let subtitle = try #require(texts.last)
        #expect(title.text == Self.page.displayTitle)
        #expect(title.text == "A Reply in Winter")
        #expect(title.font == .systemFont(ofSize: 17, weight: .semibold))
        #expect(subtitle.text == Self.box.title)
        #expect(subtitle.font == .systemFont(ofSize: 13))
        #expect(subtitle.textColor == .secondaryLabel)
        #expect(!texts.contains { $0.text == Self.paper.key })
    }

    @Test("shows a resolved page as asked → title")
    func showsResolvedTitle() throws {
        let page = PageItem(
            entry: EntryReference(sourceID: Self.box.id, key: Self.paper.key),
            sourceTitle: Self.box.title,
            title: Self.paper.title,
            resolvedFrom: "reply"
        )
        let vc = PagePreviewViewController(page: page, symbol: "doc.text")
        #expect(labels(vc).first?.text == "reply → A Reply in Winter")
    }

    @Test("leading icon is the given symbol at 16 pt, 24 pt square")
    func icon() throws {
        let vc = PagePreviewViewController(page: Self.page, symbol: "doc.text")
        let icons = descendants(of: vc.view).compactMap { $0 as? UIImageView }
        #expect(icons.count == 1)
        let icon = try #require(icons.first)
        #expect(icon.image?.description.contains("doc.text") == true)
        #expect(icon.preferredSymbolConfiguration == .init(pointSize: 16, weight: .regular))
        #expect(icon.tintColor == .secondaryLabel)
        let own = icon.constraints.filter { $0.firstItem === icon && $0.secondItem == nil }
        #expect(own.first { $0.firstAttribute == .width }?.constant == 24)
        #expect(own.first { $0.firstAttribute == .height }?.constant == 24)
        #expect(vc.view.backgroundColor == .systemFill)
    }

    /// The width the preview asks for: icon 24, spacing 10, the wider
    /// line, and 16 on each side; never more than 400.
    private func expectedWidth(title: String, subtitle: String) -> CGFloat {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        let subtitleLabel = UILabel()
        subtitleLabel.text = subtitle
        subtitleLabel.font = .systemFont(ofSize: 13)
        let widest = max(titleLabel.intrinsicContentSize.width, subtitleLabel.intrinsicContentSize.width)
        return min(400, 24 + 10 + widest + 32)
    }

    @Test("asks for the formula's width and a height of 72")
    func preferredSize() {
        let vc = PagePreviewViewController(page: Self.page, symbol: "doc.text")
        let width = expectedWidth(title: Self.page.displayTitle, subtitle: Self.page.sourceTitle)
        #expect(width < 400)
        #expect(vc.preferredContentSize == CGSize(width: width, height: 72))
    }

    @Test("caps the width at 400 for a long title")
    func preferredSizeCap() {
        let long = String(repeating: "A Reply in Winter ", count: 10)
        let page = PageItem(
            entry: EntryReference(sourceID: Self.box.id, key: Self.paper.key),
            sourceTitle: Self.box.title,
            title: long
        )
        let vc = PagePreviewViewController(page: page, symbol: "doc.text")
        #expect(expectedWidth(title: long, subtitle: Self.box.title) == 400)
        #expect(vc.preferredContentSize == CGSize(width: 400, height: 72))
    }
}
#endif
