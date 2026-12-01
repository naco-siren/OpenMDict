//
//  ArticleLayoutMode.swift
//  OpenMDict-iOS
//
//  Layout mode titles and icons. The mode itself is `PageLayoutMode` in
//  PadReaderCore.
//

import PadReaderCore
import UIKit

// MARK: - Layout Mode

typealias ArticleLayoutMode = PageLayoutMode

extension PageLayoutMode {
    var title: String {
        switch self {
        case .columns: return "Columns"
        case .grid: return "Grid"
        case .list: return "List"
        }
    }
    
    var icon: UIImage {
        switch self {
        case .columns: return UIImage(systemName: "rectangle.split.3x1")!
        case .grid: return UIImage(systemName: "square.grid.2x2")!
        case .list: return UIImage(systemName: "list.bullet")!
        }
    }
}
