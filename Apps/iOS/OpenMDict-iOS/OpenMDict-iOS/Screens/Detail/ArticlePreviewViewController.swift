//
//  ArticlePreviewViewController.swift
//  OpenMDict-iOS
//
//  The app's icon for PadReaderUI's `PagePreviewViewController`, the
//  context menu's compact preview of an article.
//

import PadReaderCore
import PadReaderUI
import UIKit

typealias ArticlePreviewViewController = PagePreviewViewController

extension PagePreviewViewController {
    convenience init(article: ArticleDisplayItem) {
        let symbol: String = if #available(iOS 17.0, *) { "book.pages" } else { "menucard" }
        self.init(page: article, symbol: symbol)
    }
}
