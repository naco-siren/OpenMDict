//
//  OpenMDictScope.swift
//  OpenMDict-iOS
//
//  A group or a dictionary as what a window searches in. The value holds
//  the object itself, so a window keeps searching a group that was deleted
//  or a dictionary that was imported again until the user picks another.
//

import OpenMDictKit
import PadReaderCore
import PadReaderUI

enum OpenMDictScope: ScopeSelection {
    case group(MDicts)
    case dictionary(MDict)

    var scope: LookupScope {
        switch self {
        case .group(let group): .collection(group.id)
        case .dictionary(let dict): .source(dict.id)
        }
    }

    /// The same as the lookup sessions take it.
    var context: SearchContext {
        switch self {
        case .group(let group): .group(group)
        case .dictionary(let dict): .dictionary(dict)
        }
    }
}
