//
//  ArticlesViewController.swift
//  OpenMDict-iOS
//
//  OpenMDict's names for PadReaderUI's page grid, which shows the open
//  articles in regular width, and the grid built with OpenMDict's wording
//  and symbols.
//

import PadReaderUI

typealias ArticlesViewController = PageGridViewController
typealias ArticlesViewControllerDelegate = PageGridViewControllerDelegate

extension PageGridViewController {
    /// The grid with OpenMDict's wording and symbols. Under VERBOSE_LOGGING
    /// its layout diagnostics go to debugLog, marked 📐 like the detail
    /// screens' other layout lines.
    convenience init(pageEnvironment: any PageEnvironment) {
        self.init(environment: pageEnvironment, strings: .openMDict, symbols: .openMDict)
        #if VERBOSE_LOGGING
        log = { message, file, line in debugLog("📐 \(message)", file: file, line: line) }
        #endif
    }
}
