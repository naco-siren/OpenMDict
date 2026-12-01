import Foundation

/// A second, made-up domain that consumes the framework's seams the way an
/// app does, so tests catch assumptions that only hold for one domain.
///
/// It models paper sources: boxes of papers in an archive, grouped onto
/// shelves. Its data is shaped to break the easy assumptions:
/// - an entry's key is a path, never a word someone types
/// - an entry's title always differs from its key
/// - a fragment is kept apart from the key and is never part of it
///
/// The namespace is Foundation only, so macOS tests can use it as well.
enum FakeReferenceDomain {

    /// One paper in a box. `key` is the paper's path inside the box.
    struct Paper: Hashable, Sendable {
        let key: String
        let title: String
        let fragment: String?
    }

    /// A box of papers; the domain's content source.
    struct Box: Hashable, Sendable {
        let id: String
        let title: String
        let papers: [Paper]
    }

    /// A named shelf holding boxes in order; the domain's collection.
    struct Shelf: Hashable, Sendable {
        let id: String
        let name: String
        let boxIDs: [String]
    }

    static let letters = Box(
        id: "box-letters",
        title: "Letters, 1920–1931",
        papers: [
            Paper(key: "1923/07/12-harbour.txt", title: "From the Harbour Office", fragment: nil),
            Paper(key: "1923/07/12-harbour.txt", title: "From the Harbour Office, postscript", fragment: "ps"),
            Paper(key: "1931/01/02-reply.txt", title: "A Reply in Winter", fragment: "p2"),
        ]
    )

    static let ledgers = Box(
        id: "box-ledgers",
        title: "Shop Ledgers",
        papers: [
            Paper(key: "ledger-a/folio-003.txt", title: "Accounts for March", fragment: nil),
            Paper(key: "ledger-b/folio-117.txt", title: "Stock Taken at Midsummer", fragment: "totals"),
        ]
    )

    static let boxes = [letters, ledgers]

    /// The shelf every box starts on.
    static let everything = Shelf(id: "shelf-all", name: "Everything", boxIDs: boxes.map(\.id))

    /// A shelf the user makes.
    static let correspondence = Shelf(id: "shelf-correspondence", name: "Correspondence", boxIDs: [letters.id])

    static let shelves = [everything, correspondence]
}
