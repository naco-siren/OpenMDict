//
//  SidebarItem.swift
//  OpenMDict-iOS
//
//  Sidebar cell identifier for DiffableDataSource.
//  Stores only IDs (not actual objects) to satisfy Sendable requirement.
//

import PadReaderUI

/// Sidebar item identifier
/// Only stores IDs - actual objects retrieved from DictionaryService when needed
nonisolated enum SidebarItem: Hashable, Sendable {
    case header(String, isBold: Bool)
    case group(id: String, isDefault: Bool)
    case dictionary(id: String, groupId: String)
    /// A row of the management section, or an action below the rows of
    /// another section.
    case destination(id: String, section: LibrarySidebarSection)

    var itemId: String {
        switch self {
        case .header(let t, _): return "header:\(t)"
        case .group(let id, _): return "group:\(id)"
        case .dictionary(let id, let gid): return "dict:\(gid):\(id)"
        case .destination(let id, let section): return "destination:\(section):\(id)"
        }
    }
    
    func hash(into hasher: inout Hasher) { hasher.combine(itemId) }
    static func == (lhs: SidebarItem, rhs: SidebarItem) -> Bool { lhs.itemId == rhs.itemId }
}
