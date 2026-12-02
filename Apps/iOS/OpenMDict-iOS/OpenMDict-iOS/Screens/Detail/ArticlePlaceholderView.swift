//
//  ArticlePlaceholderView.swift
//  OpenMDict-iOS
//
//  The app's wording for PadReaderUI's `PagePlaceholderView`, which draws
//  the detail area's empty state and the page view's overlays.
//

import PadReaderUI
import UIKit

typealias ArticlePlaceholderView = PagePlaceholderView

extension PagePlaceholderView {
    /// The detail area's empty state: a closed book over the prompt to pick an entry.
    static func empty() -> PagePlaceholderView {
        .empty(symbol: "book.closed", message: L10n.Articles.selectWord)
    }

    /// The page view's pending overlay for `word` while `dictName` loads.
    static func loading(word: String, dictName: String) -> PagePlaceholderView {
        .loading(title: L10n.Articles.loadingWord(word), message: L10n.Articles.loadingMessage(dictName: dictName))
    }
}
