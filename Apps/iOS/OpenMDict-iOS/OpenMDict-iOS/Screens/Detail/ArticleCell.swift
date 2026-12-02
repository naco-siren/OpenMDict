//
//  ArticleCell.swift
//  OpenMDict-iOS
//
//  OpenMDict's name for PadReaderUI's `PageCell`, the page cell of the
//  regular-width columns, grid and list, and the delegate
//  ArticlesViewController hands a cell's entry links to.
//

import PadReaderUI

typealias ArticleCell = PageCell

// MARK: - Delegate

protocol ArticleCellDelegate: AnyObject {
    /// `fragment` is the `#anchor` part of an `entry://word#anchor` cross-reference
    /// (nil when the URL had no fragment).  The handler is expected to scroll the
    /// target article to that DOM id after it loads.
    func articleCell(_ cell: ArticleCell, didTapEntryLink word: String, fragment: String?, inDict dictId: String)
}
