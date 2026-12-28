//
//  PageBookmarkActions.swift
//  PadReaderUI
//
//  What a page's bookmark controls do, for the page grid and the pager:
//  the header's bookmark button, the context menu's bookmark item, and the
//  confirmation before a bookmark is removed.
//

#if os(iOS)
import PadReaderCore
import UIKit

@MainActor
enum PageBookmarkActions {

    /// The header's bookmark button. A bookmarked page asks before its
    /// bookmark goes, which needs a presenter. Any other page shows as
    /// bookmarked at once, before the store answers, and a bookmark the
    /// toggle adds is counted.
    static func headerButtonTapped(isCurrentlyBookmarked: Bool, page: PageItem, pageView: PageView?,
                                   presenter: UIViewController?, strings: PageCollectionStrings,
                                   annotations: any PageAnnotations) {
        if isCurrentlyBookmarked {
            guard let presenter else { return }
            confirmRemoval(of: page, presenter: presenter, strings: strings, annotations: annotations)
        } else {
            pageView?.setBookmarked(true)
            if annotations.toggleBookmark(page.entry) {
                annotations.didBookmark(page.entry)
            }
        }
    }

    /// The context menu's bookmark item. A menu that offered removal asks
    /// before the bookmark goes, which needs a presenter. Any other menu
    /// offered to add the bookmark, so the add is counted whatever the
    /// toggle answers.
    static func menuItemChosen(offeredRemoval: Bool, page: PageItem, presenter: UIViewController?,
                               strings: PageCollectionStrings, annotations: any PageAnnotations) {
        if offeredRemoval {
            guard let presenter else { return }
            confirmRemoval(of: page, presenter: presenter, strings: strings, annotations: annotations)
        } else {
            annotations.toggleBookmark(page.entry)
            annotations.didBookmark(page.entry)
        }
    }

    /// Asks before the bookmark on `page` goes, and removes it on
    /// confirmation.
    static func confirmRemoval(of page: PageItem, presenter: UIViewController,
                               strings: PageCollectionStrings, annotations: any PageAnnotations) {
        let alert = removalAlert(for: page, strings: strings) {
            removeBookmark(on: page, annotations: annotations)
        }
        presenter.present(alert, animated: true)
    }

    /// What a confirmed removal does: the toggle removes the bookmark, and
    /// nothing is counted.
    static func removeBookmark(on page: PageItem, annotations: any PageAnnotations) {
        annotations.toggleBookmark(page.entry)
    }

    /// The confirmation. It names the page by its title, or its key when it
    /// has none, without the header's "asked → " prefix: the bookmark
    /// belongs to the entry shown, not to what was asked for.
    static func removalAlert(for page: PageItem, strings: PageCollectionStrings,
                             onConfirm: @escaping @MainActor () -> Void) -> UIAlertController {
        let alert = UIAlertController(
            title: strings.removeBookmarkTitle,
            message: strings.removeBookmarkMessage(page.title ?? page.entry.key, page.sourceTitle),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: strings.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: strings.delete, style: .destructive) { _ in onConfirm() })
        return alert
    }
}
#endif
