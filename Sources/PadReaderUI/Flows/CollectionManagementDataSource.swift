//
//  CollectionManagementDataSource.swift
//  PadReaderUI
//
//  What the collection info screen and the members editor read and change
//  of the library, and the bundle an app hands to both screens.
//
//  Why values by id: a screen keeps showing a collection while the library
//  replaces its objects, so it holds ids and asks again each time it draws.
//
//  A collection that is being created is not in the library yet. Its
//  members are a draft the library keeps until the collection is saved or
//  the draft is discarded.
//

#if os(iOS)
import Combine
import Foundation
import PadReaderCore

/// A number the info screen shows about a collection, such as how often it
/// was opened.
public struct CollectionCount: Hashable, Sendable {
    /// The row's label.
    public let title: String
    /// The row's SF Symbol.
    public let symbol: String
    /// The number, shown with the locale's grouping.
    public let value: Int

    public init(title: String, symbol: String, value: Int) {
        self.title = title
        self.symbol = symbol
        self.value = value
    }
}

/// The library as the collection screens show and edit it. Answers are
/// read synchronously while rows are drawn, so they should be cheap.
///
/// The screens list what they read as rows keyed by value, so ids are
/// unique: in `collections`, in `sourceIDs` and in a collection's
/// `sourceIDs`. Counts may repeat; each is drawn as its own row.
@MainActor
public protocol CollectionManagementDataSource: AnyObject {

    // MARK: Reading

    /// Every collection, the default one included. The info screen reads
    /// only their ids, names and whether they are the default, to find a
    /// name that is taken, so a list whose members are filtered serves.
    var collections: [SourceCollection] { get }

    /// The collection with the identifier `id`, or nil when there is none.
    /// Its `sourceIDs` are the members as stored, in order, including any
    /// the library does not hold now. It must not leave those out: the
    /// members editor writes back exactly the members it shows.
    func collection(_ id: String) -> SourceCollection?

    /// Every source in the library, in the library's order. The members
    /// editor offers those that are not members.
    var sourceIDs: [String] { get }

    /// The source with the identifier `id`, or nil when the library holds
    /// none.
    func source(_ id: String) -> SourceSummary?

    /// Emits after each change of the members of the collection `id`, on
    /// the main actor and once the change can be read. Never on
    /// subscription. Nil when there is no such collection.
    func memberChanges(ofCollection id: String) -> AnyPublisher<Void, Never>?

    /// The numbers shown about the collection `id`, in order; none hides
    /// them.
    func counts(ofCollection id: String) -> [CollectionCount]

    // MARK: The collection being created

    /// The members of the collection being created, in order. The info
    /// screen and the members editor are separate screens over the same
    /// draft, so every data source a domain hands to them shares one.
    var draftMemberIDs: [String] { get set }

    /// Emits the new members after each change of the draft, on the main
    /// actor and once the change can be read. Never on subscription.
    var draftMemberChanges: AnyPublisher<[String], Never> { get }

    /// Forgets the draft.
    func discardDraft()

    // MARK: Edits

    /// Adds a collection the user made, named `name` or a free variant of
    /// it, and returns its identifier.
    func createCollection(named name: String) -> String

    /// Renames a collection the user made. The info screen offers only a
    /// trimmed, non-empty name that no other collection the user made has
    /// exactly (the rule of `CollectionRules.validatedName`; the default
    /// collection's name is free), so a library should refuse no other.
    /// Throws when the name was taken meanwhile; the screen then logs the
    /// error, keeps the old name and still reports the collection changed.
    func renameCollection(_ id: String, to name: String) throws

    /// Deletes a collection the user made. Its sources stay.
    func deleteCollection(_ id: String)

    /// Makes `memberIDs`, in this order, the members of the collection `id`.
    func setMembers(_ memberIDs: [String], ofCollection id: String)

    /// Adds the source `sourceID` at the end of the collection `id`.
    func addMember(_ sourceID: String, toCollection id: String)

    /// Removes the source `sourceID` from the collection `id`.
    func removeMember(_ sourceID: String, fromCollection id: String)
}

/// What the collection screens show and edit, and in which words. An app
/// that returns one from `ReaderFlows.collectionManagement` gets both
/// screens for the collection roles it does not build itself.
@MainActor
public struct CollectionManagement {
    /// Receives a diagnostic with the file and line that wrote it.
    public typealias Log = @MainActor (_ message: String, _ file: String, _ line: Int) -> Void

    /// The library the screens show and edit.
    public var dataSource: any CollectionManagementDataSource
    /// The screens' text.
    public var strings: CollectionManagementStrings
    /// The screens' symbols.
    public var symbols: CollectionManagementSymbols
    /// Receives the screens' diagnostics; nil drops them unbuilt.
    public var log: Log?

    public init(
        dataSource: any CollectionManagementDataSource,
        strings: CollectionManagementStrings = CollectionManagementStrings(),
        symbols: CollectionManagementSymbols,
        log: Log? = nil
    ) {
        self.dataSource = dataSource
        self.strings = strings
        self.symbols = symbols
        self.log = log
    }
}
#endif
