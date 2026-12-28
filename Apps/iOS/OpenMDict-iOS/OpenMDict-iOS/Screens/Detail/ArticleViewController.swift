//
//  ArticleViewController.swift
//  OpenMDict-iOS
//
//  OpenMDict's name for PadReaderUI's pager, which shows the open
//  articles one at a time in compact width, and the pager built with
//  OpenMDict's wording and symbols.
//

import PadReaderUI

typealias ArticleViewController = PagePagerViewController

extension PagePagerViewController {
    /// The pager with OpenMDict's wording and symbols.
    convenience init(pageEnvironment: any PageEnvironment) {
        self.init(environment: pageEnvironment, strings: .openMDict, symbols: .openMDict)
    }
}
