//
//  LibrarySidebarItem.swift
//  OpenMDict-iOS
//
//  The rows of the sidebar, and the outline they form.
//
//  Why one outline: the sidebar lists its rows again only when they differ
//  from the ones it shows, because UIKit resets the disclosure controls of
//  rows it is given again. What is compared and what is listed therefore
//  have to be the same value.
//

import Foundation
import PadReaderCore
import PadReaderUI

/// What one row stands for. It holds ids only: what a row says is read when
/// it is drawn.
nonisolated struct LibrarySidebarItem: Hashable, Sendable {

    nonisolated enum Kind: Sendable {
        /// The heading of a section.
        case header
        case collection
        case source
        case destination
    }

    let kind: Kind
    /// Where the row is. A collection in the sources section is the default
    /// one, and a destination outside the destinations section is offered
    /// below the rows of that section.
    let section: LibrarySidebarSection
    /// The id of the collection, source or destination; empty for a
    /// heading.
    let id: String
    /// The collection a source is listed in.
    let collectionID: String?

    private init(_ kind: Kind, _ section: LibrarySidebarSection, id: String = "", collectionID: String? = nil) {
        self.kind = kind
        self.section = section
        self.id = id
        self.collectionID = collectionID
    }

    static func header(_ section: LibrarySidebarSection) -> LibrarySidebarItem {
        LibrarySidebarItem(.header, section)
    }

    static func collection(_ id: String, in section: LibrarySidebarSection) -> LibrarySidebarItem {
        LibrarySidebarItem(.collection, section, id: id)
    }

    static func source(_ id: String, of collectionID: String, in section: LibrarySidebarSection) -> LibrarySidebarItem {
        LibrarySidebarItem(.source, section, id: id, collectionID: collectionID)
    }

    /// The row of the destination `id` in `section`.
    static func destination(_ id: String, in section: LibrarySidebarSection) -> LibrarySidebarItem {
        LibrarySidebarItem(.destination, section, id: id)
    }

    /// Whether the row is a destination below the rows of another section.
    var isInlineDestination: Bool {
        kind == .destination && section != .destinations
    }
}

/// The rows of every section. Two outlines are equal when they list the
/// same rows; which of them the user has folded is not part of it.
nonisolated struct LibrarySidebarOutline: Equatable {

    nonisolated struct Row: Equatable {
        let item: LibrarySidebarItem
        var children: [Row] = []
    }

    /// The default collection, its sources and the destinations offered
    /// there.
    let sources: Row
    /// The heading of the user's collections; below it each collection with
    /// its sources, and the destinations offered there.
    let collections: Row
    /// The heading of the destinations and the destinations, or nil when
    /// the sidebar has no section for them.
    let destinations: Row?

    /// Nil without a default collection.
    init?(
        collections all: [SourceCollection],
        destinations: [SidebarDestination],
        isEditing: Bool,
        showsDestinations: Bool
    ) {
        guard let defaultCollection = all.first(where: { $0.isDefault }) else { return nil }
        let userCollections = all.filter { !$0.isDefault }

        func row(_ collection: SourceCollection, in section: LibrarySidebarSection) -> Row {
            Row(item: .collection(collection.id, in: section), children: collection.sourceIDs.map {
                Row(item: .source($0, of: collection.id, in: section))
            })
        }
        /// What adds to a section shows where the section ends: while the
        /// sidebar is edited, and when there is nothing else to show.
        func inlineRows(_ section: LibrarySidebarSection, isEmpty: Bool) -> [Row] {
            guard isEditing || isEmpty else { return [] }
            return destinations.filter { $0.inlineSection == section }.map {
                Row(item: .destination($0.id, in: section))
            }
        }

        var sources = row(defaultCollection, in: .sources)
        sources.children += inlineRows(.sources, isEmpty: defaultCollection.sourceIDs.isEmpty)
        self.sources = sources

        collections = Row(
            item: .header(.collections),
            children: userCollections.map { row($0, in: .collections) }
                + inlineRows(.collections, isEmpty: userCollections.isEmpty)
        )

        self.destinations = showsDestinations
            ? Row(item: .header(.destinations), children: destinations.map {
                Row(item: .destination($0.id, in: .destinations))
            })
            : nil
    }

    /// The first row of `section`, which holds all its others.
    func root(of section: LibrarySidebarSection) -> Row? {
        switch section {
        case .sources: sources
        case .collections: collections
        case .destinations: destinations
        }
    }
}
