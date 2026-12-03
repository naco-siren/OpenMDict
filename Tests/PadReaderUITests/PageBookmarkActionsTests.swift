#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins what a page's bookmark controls do: the header button shows the
/// bookmark at once and counts only a bookmark its toggle adds, the context
/// menu counts every add it offered, a bookmarked page asks before removing
/// only when there is a presenter, a confirmed removal counts nothing, and
/// the confirmation names the page by its title or key, with the app's
/// wording.
@MainActor
@Suite
struct PageBookmarkActionsTests {

    // MARK: - Helpers

    private static let box = FakeReferenceDomain.letters
    private static let paper = FakeReferenceDomain.letters.papers[2]

    private func makePage(resolvedFrom: String? = nil) -> PageItem {
        FakeReferenceDomain.page(Self.paper, in: Self.box, content: .loaded(html: "Dear sir", css: nil),
                                 resolvedFrom: resolvedFrom)
    }

    private func makePageView() -> PageView {
        PageView(configuration: FakeReferenceDomain.pageViewConfiguration(features: [.bookmark], routing: nil))
    }

    private func actions(_ alert: UIAlertController) -> [ActionShape] {
        alert.actions.map { ActionShape(title: $0.title, style: $0.style) }
    }

    private struct ActionShape: Equatable {
        let title: String?
        let style: UIAlertAction.Style
    }

    /// The one confirmation `presenter` was asked to show, checked as the
    /// removal confirmation for `page`.
    private func confirmation(_ presenter: RecordingPresenter, for page: PageItem) throws -> UIAlertController {
        #expect(presenter.presented.count == 1)
        let alert = try #require(presenter.presented.first as? UIAlertController)
        let expected = PageBookmarkActions.removalAlert(for: page, strings: FakeReferenceDomain.collectionStrings) {}
        #expect(alert.title == expected.title)
        #expect(alert.message == expected.message)
        #expect(actions(alert) == actions(expected))
        return alert
    }

    /// Runs the handler of the alert's destructive action, as a tap on it
    /// would. UIAlertAction offers no public way to run its handler; it
    /// keeps it under the key `handler`.
    private func confirm(_ alert: UIAlertController) throws {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let delete = try #require(alert.actions.first { $0.style == .destructive })
        let handler = try #require(delete.value(forKey: "handler") as AnyObject?)
        unsafeBitCast(handler, to: Handler.self)(delete)
    }

    // MARK: - Header button

    @Test("A tap on a page that is not bookmarked shows the bookmark and counts the one the toggle adds")
    func headerAdds() {
        let annotations = FakePageAnnotations()
        let pageView = makePageView()
        let page = makePage()

        PageBookmarkActions.headerButtonTapped(
            isCurrentlyBookmarked: false, page: page, pageView: pageView, presenter: nil,
            strings: FakeReferenceDomain.collectionStrings, annotations: annotations)

        #expect(pageView.isBookmarked)
        #expect(annotations.writes == [.toggleBookmark(page.entry), .didBookmark(page.entry)])
    }

    @Test("A tap whose toggle removes a bookmark the store already had counts nothing")
    func headerToggleRemoves() {
        let annotations = FakePageAnnotations()
        let pageView = makePageView()
        let page = makePage()
        annotations.bookmarked.insert(page.entry)

        PageBookmarkActions.headerButtonTapped(
            isCurrentlyBookmarked: false, page: page, pageView: pageView, presenter: nil,
            strings: FakeReferenceDomain.collectionStrings, annotations: annotations)

        #expect(annotations.writes == [.toggleBookmark(page.entry)])
        #expect(pageView.isBookmarked)
    }

    @Test("A tap on a bookmarked page without a presenter changes nothing")
    func headerBookmarkedWithoutPresenter() {
        let annotations = FakePageAnnotations()
        let pageView = makePageView()
        let page = makePage()
        annotations.bookmarked.insert(page.entry)

        PageBookmarkActions.headerButtonTapped(
            isCurrentlyBookmarked: true, page: page, pageView: pageView, presenter: nil,
            strings: FakeReferenceDomain.collectionStrings, annotations: annotations)

        #expect(annotations.writes.isEmpty)
        #expect(annotations.bookmarked.contains(page.entry))
    }

    @Test("A tap on a bookmarked page asks its presenter to confirm, and only the confirmation removes the bookmark, uncounted")
    func headerBookmarkedAsks() throws {
        let annotations = FakePageAnnotations()
        let pageView = makePageView()
        let page = makePage()
        let presenter = RecordingPresenter()
        annotations.bookmarked.insert(page.entry)

        PageBookmarkActions.headerButtonTapped(
            isCurrentlyBookmarked: true, page: page, pageView: pageView, presenter: presenter,
            strings: FakeReferenceDomain.collectionStrings, annotations: annotations)

        let alert = try confirmation(presenter, for: page)
        #expect(annotations.writes.isEmpty)
        try confirm(alert)
        #expect(annotations.writes == [.toggleBookmark(page.entry)])
        #expect(!annotations.bookmarked.contains(page.entry))
    }

    // MARK: - Context menu

    @Test("The menu's add toggles and counts, even when the store already had the bookmark")
    func menuAdds() {
        let annotations = FakePageAnnotations()
        let page = makePage()

        PageBookmarkActions.menuItemChosen(
            offeredRemoval: false, page: page, presenter: nil,
            strings: FakeReferenceDomain.collectionStrings, annotations: annotations)
        #expect(annotations.writes == [.toggleBookmark(page.entry), .didBookmark(page.entry)])
        #expect(annotations.bookmarked.contains(page.entry))

        annotations.resetWrites()
        PageBookmarkActions.menuItemChosen(
            offeredRemoval: false, page: page, presenter: nil,
            strings: FakeReferenceDomain.collectionStrings, annotations: annotations)
        #expect(annotations.writes == [.toggleBookmark(page.entry), .didBookmark(page.entry)])
    }

    @Test("The menu's removal asks its presenter to confirm, and does nothing without one")
    func menuRemovalAsks() throws {
        let annotations = FakePageAnnotations()
        let page = makePage()
        let presenter = RecordingPresenter()
        annotations.bookmarked.insert(page.entry)

        PageBookmarkActions.menuItemChosen(
            offeredRemoval: true, page: page, presenter: nil,
            strings: FakeReferenceDomain.collectionStrings, annotations: annotations)
        #expect(annotations.writes.isEmpty)

        PageBookmarkActions.menuItemChosen(
            offeredRemoval: true, page: page, presenter: presenter,
            strings: FakeReferenceDomain.collectionStrings, annotations: annotations)
        let alert = try confirmation(presenter, for: page)
        #expect(annotations.writes.isEmpty)
        try confirm(alert)
        #expect(annotations.writes == [.toggleBookmark(page.entry)])
        #expect(!annotations.bookmarked.contains(page.entry))
    }

    // MARK: - Confirmation

    @Test("A confirmed removal toggles the bookmark off and counts nothing")
    func removeBookmark() {
        let annotations = FakePageAnnotations()
        let page = makePage()
        annotations.bookmarked.insert(page.entry)

        PageBookmarkActions.removeBookmark(on: page, annotations: annotations)

        #expect(annotations.writes == [.toggleBookmark(page.entry)])
        #expect(!annotations.bookmarked.contains(page.entry))
    }

    @Test("The confirmation uses the app's wording and names the page by its title, without what was asked for")
    func removalAlertWording() {
        let alert = PageBookmarkActions.removalAlert(
            for: makePage(resolvedFrom: "reply"), strings: FakeReferenceDomain.collectionStrings) {}

        #expect(alert.title == "Unflag?")
        #expect(alert.message == "A Reply in Winter in Letters, 1920\u{2013}1931 loses its flag")
        #expect(alert.preferredStyle == .alert)
        #expect(actions(alert) == [ActionShape(title: "Keep flag", style: .cancel),
                                   ActionShape(title: "Unflag", style: .destructive)])
    }

    @Test("The confirmation names a page without a title by its key")
    func removalAlertKey() {
        let page = PageItem(
            entry: EntryReference(sourceID: Self.box.id, key: Self.paper.key),
            sourceTitle: Self.box.title,
            title: nil,
            content: .loaded(html: "Dear sir", css: nil)
        )
        let alert = PageBookmarkActions.removalAlert(for: page, strings: FakeReferenceDomain.collectionStrings) {}

        #expect(alert.message == "1931/01/02-reply.txt in Letters, 1920\u{2013}1931 loses its flag")
    }

    @Test("The English confirmation")
    func removalAlertEnglish() {
        let alert = PageBookmarkActions.removalAlert(for: makePage(), strings: .english) {}

        #expect(alert.title == "Remove Bookmark")
        #expect(alert.message
            == "\u{201C}A Reply in Winter\u{201D}\nfrom Letters, 1920\u{2013}1931\nwill be removed from your bookmarks.")
        #expect(actions(alert) == [ActionShape(title: "Cancel", style: .cancel),
                                   ActionShape(title: "Delete", style: .destructive)])
    }
}

/// A presenter that notes what it is asked to present and presents nothing.
@MainActor
private final class RecordingPresenter: UIViewController {
    private(set) var presented: [UIViewController] = []

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool,
                          completion: (() -> Void)? = nil) {
        presented.append(viewControllerToPresent)
    }
}
#endif
