//
//  ManifestFileStore.swift
//  PadReaderCore
//
//  Reads and writes the manifest file of each installed source, and keeps
//  the values it has read or written in memory.
//
//  Why a store. The manifest of a source is asked for many times in a row
//  (once per file the reader resolves, once per row a list draws), and the
//  answer changes only when the app itself writes the file. Reading and
//  decoding the file each time is wasted work, so the last usable value is
//  kept per id and handed back without touching the disk.
//
//  What the store does not know. It has no idea what a manifest contains or
//  how it is written down: the caller supplies one closure that turns a
//  value into bytes and one that turns bytes into a value, and decides, on
//  every load from disk, whether the decoded value may be used at all and
//  in what form (`admitting`). The store has no log and no record of
//  refused ids: `load` reports which of five things happened, and the
//  caller does its own bookkeeping from that.
//
//  The rules, which callers rely on:
//
//  - Only a usable value is ever kept. A missing file, a file that cannot
//    be read or decoded, and a value the caller refused are looked up on
//    disk again by the next `load`. A source whose files are still being
//    put in place is therefore seen as soon as its manifest appears, with
//    no call to `invalidate` in between.
//  - A kept value is never checked against the disk. When something other
//    than this store changes or removes the file, the caller must call
//    `invalidate(id:)`, or `load` keeps returning the old value.
//  - `load` keeps the value as admitted by the caller; `save` keeps the
//    value exactly as passed, not what its bytes would decode to. When
//    encoding loses something (a date written to whole seconds, say), a
//    `load` after a `save` returns more than a `load` after an
//    `invalidate` does.
//  - `save` writes the whole file through a temporary file that is then
//    renamed over the old one, so another process reading the file sees
//    either the old bytes or the new ones, never a part. It creates no
//    folder: saving into a folder that does not exist fails.
//  - Ids are used as given (see `SourceFolderLayout`). A caller that must
//    not write under some ids checks them before calling `save`.
//
//  The store is a value owned by the caller. It has no lock: all calls on
//  one store must come from one isolation domain, and reading or writing a
//  file happens on whatever thread makes the call. Two stores over the same
//  folder do not see each other's kept values.
//

import Foundation

/// What a load of one manifest found.
public enum ManifestLoadOutcome<Manifest> {
    /// The value was already in memory. Nothing was read, decoded or
    /// admitted.
    case cached(Manifest)
    /// There is no item at the manifest's path.
    case missing
    /// There is an item at the path, but reading it or decoding its bytes
    /// threw this error.
    case unreadable(any Error)
    /// The bytes decoded to `decoded`, and the caller's `admitting` closure
    /// returned `nil` for it.
    case rejected(decoded: Manifest)
    /// The bytes decoded to `decoded`, and the caller's `admitting` closure
    /// returned the first value for it. The two differ when admitting
    /// changed something.
    case loaded(Manifest, decoded: Manifest)

    /// The value to use: the one from memory or the admitted one. `nil`
    /// for the three outcomes that yield no usable value.
    public var manifest: Manifest? {
        switch self {
        case .cached(let manifest): return manifest
        case .loaded(let manifest, decoded: _): return manifest
        case .missing, .unreadable, .rejected: return nil
        }
    }
}

extension ManifestLoadOutcome: Sendable where Manifest: Sendable {}

public struct ManifestFileStore<Manifest: Sendable>: Sendable {

    /// Where each source's manifest file is.
    public let layout: SourceFolderLayout

    private let encode: @Sendable (Manifest) throws -> Data
    private let decode: @Sendable (Data) throws -> Manifest
    /// The usable value last loaded or saved for each id.
    private var values: [String: Manifest] = [:]

    /// A store with nothing in memory.
    ///
    /// - Parameters:
    ///   - layout: Where each source's manifest file is.
    ///   - encode: Turns a value into the bytes of its file. Called once by
    ///     every `save`.
    ///   - decode: Turns the bytes of a file into a value. Called once by
    ///     every `load` that finds a readable file, and by no other.
    public init(
        layout: SourceFolderLayout,
        encode: @escaping @Sendable (Manifest) throws -> Data,
        decode: @escaping @Sendable (Data) throws -> Manifest
    ) {
        self.layout = layout
        self.encode = encode
        self.decode = decode
    }

    // MARK: - Reading

    /// Reads one manifest file, using and changing no memory of earlier
    /// reads.
    ///
    /// The steps are always taken in this order, and each one only when
    /// the one before it succeeded:
    ///
    /// 1. `FileManager.default.fileExists(atPath: url.path)`. `false` gives
    ///    `.missing`. A folder at the path counts as existing.
    /// 2. `Data(contentsOf: url)`. An error gives `.unreadable`.
    /// 3. `decode`. An error gives `.unreadable`.
    /// 4. `admitting`. `nil` gives `.rejected`, a value gives `.loaded`.
    ///
    /// - Parameters:
    ///   - url: The file to read.
    ///   - decode: Turns the file's bytes into a value.
    ///   - admitting: Decides whether the decoded value may be used. It
    ///     returns the value to use, which may differ from the one it was
    ///     given, or `nil` to refuse it.
    /// - Returns: `.missing`, `.unreadable`, `.rejected` or `.loaded`;
    ///   never `.cached`.
    public static func read(
        at url: URL,
        decode: (Data) throws -> Manifest,
        admitting: (Manifest) -> Manifest?
    ) -> ManifestLoadOutcome<Manifest> {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .missing
        }
        let decoded: Manifest
        do {
            let data = try Data(contentsOf: url)
            decoded = try decode(data)
        } catch {
            return .unreadable(error)
        }
        guard let admitted = admitting(decoded) else {
            return .rejected(decoded: decoded)
        }
        return .loaded(admitted, decoded: decoded)
    }

    /// Returns the manifest of the source with the given id, from memory
    /// when it is there and from its file otherwise.
    ///
    /// When a value for `id` is in memory the result is `.cached` and
    /// nothing else happens: the disk is not consulted, not even to build
    /// the file's URL, and `admitting` is not called. Otherwise the file at
    /// `layout.manifestFile(for: id)` is read as `read(at:decode:admitting:)`
    /// describes, with this store's `decode`. A `.loaded` result puts the
    /// admitted value in memory; no other result changes what is in memory.
    ///
    /// `admitting` must not use this store. The store is being changed for
    /// as long as this call runs, so a closure that reads or changes the
    /// same store breaks exclusive access, which stops the program. Do any
    /// bookkeeping after `load` returns, from its result.
    ///
    /// - Parameters:
    ///   - id: The source's id, used as given.
    ///   - admitting: Decides whether a value decoded from the file may be
    ///     used. It returns the value to use and keep, or `nil` to refuse.
    public mutating func load(
        id: String,
        admitting: (Manifest) -> Manifest?
    ) -> ManifestLoadOutcome<Manifest> {
        if let cached = values[id] {
            return .cached(cached)
        }
        let outcome = Self.read(at: layout.manifestFile(for: id), decode: decode, admitting: admitting)
        if case .loaded(let admitted, decoded: _) = outcome {
            values[id] = admitted
        }
        return outcome
    }

    /// The value in memory for the given id, if any. Never reads the disk.
    public func cached(id: String) -> Manifest? {
        values[id]
    }

    // MARK: - Writing

    /// Writes `manifest` as the manifest file of the source with the given
    /// id and keeps it in memory.
    ///
    /// The steps, in order: build the URL `layout.manifestFile(for: id)`,
    /// call `encode`, write the bytes with `Data.write(to:options: .atomic)`,
    /// then put `manifest` in memory for `id` exactly as it was passed. When
    /// `encode` or the write throws, the error is passed on, what is in
    /// memory is left as it was, and so is the item at the path.
    ///
    /// Nothing is created besides the file, and `id` is not examined.
    public mutating func save(_ manifest: Manifest, id: String) throws {
        let url = layout.manifestFile(for: id)
        let data = try encode(manifest)
        try data.write(to: url, options: .atomic)
        values[id] = manifest
    }

    /// Forgets the value in memory for the given id, so that the next
    /// `load` reads the file. Touches nothing on disk. Call it whenever
    /// something other than `save` has changed or removed the file.
    public mutating func invalidate(id: String) {
        values.removeValue(forKey: id)
    }
}
