import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Fixtures

/// A small manifest: the id of the source it belongs to, the name of its
/// main file, the names of its extra files, and a date. The date is there
/// because the JSON form used below writes whole seconds only, so a value
/// and what its bytes decode to can differ.
private struct MFSManifest: Codable, Equatable, Sendable {
    var id: String
    var main: String
    var extras: [String]
    var stamp: Date

    /// The same rule the first app applies to a manifest it reads: the
    /// folder decides the id, extra files with an unusable name are
    /// dropped, and an unusable main file name refuses the whole manifest.
    func confined(toID id: String, isUsableFileName: (String) -> Bool) -> MFSManifest? {
        guard isUsableFileName(main) else { return nil }
        return MFSManifest(id: id, main: main, extras: extras.filter(isUsableFileName), stamp: stamp)
    }
}

/// The JSON form the first app uses for its manifest files.
private func mfsEncodeJSON(_ manifest: MFSManifest) throws -> Data {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(manifest)
}

private func mfsDecodeJSON(_ data: Data) throws -> MFSManifest {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(MFSManifest.self, from: data)
}

/// A date with a fraction of a second, which the JSON form drops.
private let mfsFractionalDate = Date(timeIntervalSince1970: 1_700_000_000.625)
/// The same date as the JSON form reads it back.
private let mfsWholeDate = Date(timeIntervalSince1970: 1_700_000_000)

private func mfsManifest(
    id: String = "abc", main: String = "Book.bin", extras: [String] = ["a.css"],
    stamp: Date = mfsWholeDate
) -> MFSManifest {
    MFSManifest(id: id, main: main, extras: extras, stamp: stamp)
}

/// Counts calls from inside the store's codec closures.
private final class MFSCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func bump() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

private struct MFSCodecFailure: Error, Equatable {}

/// A library folder in a fresh temporary directory.
private struct MFSLibrary {
    let base: URL
    let root: URL
    let layout: SourceFolderLayout

    init(in base: URL, named name: String, manifestFileName: String = "manifest.json") throws {
        self.base = base
        root = base.appendingPathComponent(name, isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        layout = SourceFolderLayout(root: root, manifestFileName: manifestFileName, stagingFolderName: ".staging")
    }

    func makeFolder(_ id: String) {
        try? FileManager.default.createDirectory(at: layout.folder(for: id), withIntermediateDirectories: true)
    }

    /// Puts `data` at the manifest path of `id`, replacing whatever is
    /// there and creating the folder when needed. Not atomic on purpose:
    /// this stands for something other than the store writing the file.
    func plant(_ data: Data, id: String) {
        makeFolder(id)
        let path = layout.folder(for: id).path + "/" + layout.manifestFileName
        try? FileManager.default.removeItem(atPath: path)
        FileManager.default.createFile(atPath: path, contents: data)
    }

    func plantDirectoryAtManifestPath(id: String) {
        makeFolder(id)
        let path = layout.folder(for: id).path + "/" + layout.manifestFileName
        try? FileManager.default.removeItem(atPath: path)
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    func removeManifest(id: String) {
        try? FileManager.default.removeItem(atPath: layout.folder(for: id).path + "/" + layout.manifestFileName)
    }

    func removeFolder(id: String) {
        try? FileManager.default.removeItem(at: layout.folder(for: id))
    }

    /// What is at the manifest path of `id`, and what else is in its folder.
    func disk(id: String) -> String {
        let fm = FileManager.default
        let folder = layout.folder(for: id).path
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder, isDirectory: &isDirectory) else { return "no folder" }
        let path = folder + "/" + layout.manifestFileName
        let item: String
        if !fm.fileExists(atPath: path, isDirectory: &isDirectory) {
            item = "no file"
        } else if isDirectory.boolValue {
            item = "directory"
        } else {
            item = "bytes " + (fm.contents(atPath: path) ?? Data()).base64EncodedString()
        }
        let names = ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted()
        return "\(item) in \(names)"
    }

    func bytes(id: String) -> Data? {
        FileManager.default.contents(atPath: layout.folder(for: id).path + "/" + layout.manifestFileName)
    }
}

/// An outcome reduced to something that can be compared.
private enum MFSOutcomeKind: Equatable {
    case cached(MFSManifest)
    case missing
    case unreadable
    case rejected(decoded: MFSManifest)
    case loaded(MFSManifest, decoded: MFSManifest)
}

private func mfsKind(_ outcome: ManifestLoadOutcome<MFSManifest>) -> MFSOutcomeKind {
    switch outcome {
    case .cached(let m): return .cached(m)
    case .missing: return .missing
    case .unreadable: return .unreadable
    case .rejected(let decoded): return .rejected(decoded: decoded)
    case .loaded(let m, let decoded): return .loaded(m, decoded: decoded)
    }
}

private func mfsJSONStore(_ layout: SourceFolderLayout) -> ManifestFileStore<MFSManifest> {
    ManifestFileStore(layout: layout, encode: mfsEncodeJSON, decode: mfsDecodeJSON)
}

private func mfsAdmitAll(_ manifest: MFSManifest) -> MFSManifest? { manifest }

/// Runs `body` and returns what it threw, so that a call that changes a
/// store is made outside any expectation.
private func mfsThrown(_ body: () throws -> Void) -> (any Error)? {
    do { try body(); return nil } catch { return error }
}

// MARK: - The original, transcribed

private enum MFSServiceError: Error, Equatable {
    case dictManifestNotFound(id: String)
}

/// The manifest members of the first app's storage service as they were
/// before the store existed, copied line for line. Three things differ,
/// none of them in the logic: the manifest type is the test's, `print` and
/// the metadata push append to `events` instead of writing to the console
/// and the database, and the two private properties are readable so that
/// the test can compare them.
private final class MFSReferenceService {
    let layout: SourceFolderLayout
    private(set) var events: [String] = []

    init(layout: SourceFolderLayout) { self.layout = layout }

    private func print(_ line: String) { events.append(line) }
    private func syncDictManifestToMetadata(_ dictManifest: MFSManifest) {
        events.append("sync counts for \(dictManifest.id)")
    }
    private func dictManifestURL(id: String) -> URL { layout.manifestFile(for: id) }

    private(set) var dictManifestCache: [String: MFSManifest] = [:]

    private(set) var refusedManifestIds: Set<String> = []

    func loadDictManifest(id: String) -> MFSManifest? {
        // Check cache first
        if let cached = dictManifestCache[id] {
            return cached
        }

        let url = dictManifestURL(id: id)
        guard FileManager.default.fileExists(atPath: url.path) else {
            // Legacy dictionary without dict manifest - this is OK
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode(MFSManifest.self, from: data)
            guard let dictManifest = decoded.confined(
                toID: id, isUsableFileName: SourcePathRules.isUsableFileName
            ) else {
                print("❌ Dict manifest for \(id.prefix(8))... names an MDX outside its folder")
                refusedManifestIds.insert(id)
                return nil
            }
            refusedManifestIds.remove(id)
            if dictManifest != decoded {
                print("⚠️ Dict manifest for \(id.prefix(8))... had a foreign id or unusable file names — ignored those")
            }
            dictManifestCache[id] = dictManifest
            print("📄 Loaded dict manifest for \(id.prefix(8))...")
            return dictManifest
        } catch {
            print("❌ Failed to load dict manifest for \(id.prefix(8))...: \(error)")
            return nil
        }
    }

    func saveDictManifest(_ dictManifest: MFSManifest, syncCountsToMetadata: Bool = true) throws {
        guard SourcePathRules.isUsableSourceID(dictManifest.id) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let url = dictManifestURL(id: dictManifest.id)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let data = try encoder.encode(dictManifest)
        try data.write(to: url, options: .atomic)

        // Update cache
        dictManifestCache[dictManifest.id] = dictManifest

        // Sync counts to CoreData metadata
        if syncCountsToMetadata {
            syncDictManifestToMetadata(dictManifest)
        }

        print("📄 Saved dict manifest for \(dictManifest.id.prefix(8))...")
    }

    func updateDictManifest(id: String, syncCountsToMetadata: Bool = true,
                            _ mutate: (inout MFSManifest) -> Void) throws {
        guard var dictManifest = loadDictManifest(id: id) else {
            throw MFSServiceError.dictManifestNotFound(id: id)
        }
        mutate(&dictManifest)
        try saveDictManifest(dictManifest, syncCountsToMetadata: syncCountsToMetadata)
    }

    func invalidateDictManifestCache(id: String) {
        dictManifestCache.removeValue(forKey: id)
    }
}

// MARK: - The same members on top of the store

/// The same members written the way the wiring notes for the first app
/// give them: the store holds the cache and does the file work, the
/// service keeps its guard, its refused set, its log lines and the order
/// of all of them.
private final class MFSWiredService {
    let layout: SourceFolderLayout
    private(set) var events: [String] = []

    init(layout: SourceFolderLayout) {
        self.layout = layout
        manifestStore = ManifestFileStore(
            layout: layout,
            encode: { try mfsEncodeJSON($0) },
            decode: { try mfsDecodeJSON($0) }
        )
    }

    private func print(_ line: String) { events.append(line) }
    private func syncDictManifestToMetadata(_ dictManifest: MFSManifest) {
        events.append("sync counts for \(dictManifest.id)")
    }

    private(set) var manifestStore: ManifestFileStore<MFSManifest>

    private(set) var refusedManifestIds: Set<String> = []

    func loadDictManifest(id: String) -> MFSManifest? {
        // The closure must not touch `manifestStore`: the store is being
        // changed while it runs.
        let outcome = manifestStore.load(id: id) { decoded in
            decoded.confined(toID: id, isUsableFileName: SourcePathRules.isUsableFileName)
        }
        switch outcome {
        case .cached(let cached):
            return cached
        case .missing:
            // Legacy dictionary without dict manifest - this is OK
            return nil
        case .unreadable(let error):
            print("❌ Failed to load dict manifest for \(id.prefix(8))...: \(error)")
            return nil
        case .rejected:
            print("❌ Dict manifest for \(id.prefix(8))... names an MDX outside its folder")
            refusedManifestIds.insert(id)
            return nil
        case .loaded(let dictManifest, let decoded):
            refusedManifestIds.remove(id)
            if dictManifest != decoded {
                print("⚠️ Dict manifest for \(id.prefix(8))... had a foreign id or unusable file names — ignored those")
            }
            print("📄 Loaded dict manifest for \(id.prefix(8))...")
            return dictManifest
        }
    }

    func saveDictManifest(_ dictManifest: MFSManifest, syncCountsToMetadata: Bool = true) throws {
        guard SourcePathRules.isUsableSourceID(dictManifest.id) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try manifestStore.save(dictManifest, id: dictManifest.id)

        // Sync counts to CoreData metadata
        if syncCountsToMetadata {
            syncDictManifestToMetadata(dictManifest)
        }

        print("📄 Saved dict manifest for \(dictManifest.id.prefix(8))...")
    }

    func updateDictManifest(id: String, syncCountsToMetadata: Bool = true,
                            _ mutate: (inout MFSManifest) -> Void) throws {
        guard var dictManifest = loadDictManifest(id: id) else {
            throw MFSServiceError.dictManifestNotFound(id: id)
        }
        mutate(&dictManifest)
        try saveDictManifest(dictManifest, syncCountsToMetadata: syncCountsToMetadata)
    }

    func invalidateDictManifestCache(id: String) {
        manifestStore.invalidate(id: id)
    }
}

// MARK: - Random operation sequences

/// SplitMix64: the same seed always gives the same sequence.
private struct MFSRandom {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func pick<T>(_ items: [T]) -> T { items[below(items.count)] }
    mutating func chance(_ percent: Int) -> Bool { below(100) < percent }
}

/// The ids the sequences use. The last two are not usable as source ids:
/// the service refuses to save under them but still loads them. The empty
/// id names the library root itself, so removing "its folder" removes the
/// whole library.
private let mfsIDs = ["alpha", "0123456789abcdef-long", "beta", "", "deep/er"]
private let mfsMainNames = ["Book.bin", "Book.bin", "Other.bin", "../escape.bin", ""]
private let mfsExtraNames = ["a.css", "b.js", "../c.css", "sub/d.ttf"]

private enum MFSMutation: CaseIterable {
    case addExtra, clearExtras, breakMain, moveToOtherID
}

private enum MFSOperation: CustomStringConvertible {
    case load(id: String)
    case save(MFSManifest, sync: Bool)
    case update(id: String, sync: Bool, MFSMutation, otherID: String)
    case invalidate(id: String)
    case plant(id: String, Data, what: String)
    case plantDirectory(id: String)
    case removeFile(id: String)
    case removeFolder(id: String)
    case makeFolder(id: String)

    var description: String {
        switch self {
        case .load(let id): return "load(\(id))"
        case .save(let m, let sync): return "save(\(m.id), main: \(m.main), extras: \(m.extras), sync: \(sync))"
        case .update(let id, let sync, let mutation, let other): return "update(\(id), \(mutation), other: \(other), sync: \(sync))"
        case .invalidate(let id): return "invalidate(\(id))"
        case .plant(let id, _, let what): return "plant(\(id), \(what))"
        case .plantDirectory(let id): return "plantDirectory(\(id))"
        case .removeFile(let id): return "removeFile(\(id))"
        case .removeFolder(let id): return "removeFolder(\(id))"
        case .makeFolder(let id): return "makeFolder(\(id))"
        }
    }
}

private func mfsRandomManifest(_ rng: inout MFSRandom) -> MFSManifest {
    var extras: [String] = []
    for name in mfsExtraNames where rng.chance(40) { extras.append(name) }
    let stamp = Date(timeIntervalSince1970: 1_700_000_000 + Double(rng.below(100_000)) / 8)
    return MFSManifest(id: rng.pick(mfsIDs), main: rng.pick(mfsMainNames), extras: extras, stamp: stamp)
}

private func mfsRandomOperation(_ rng: inout MFSRandom) -> MFSOperation {
    let id = rng.pick(mfsIDs)
    switch rng.below(100) {
    case 0..<34:
        return .load(id: id)
    case 34..<42:
        return .save(mfsRandomManifest(&rng), sync: rng.chance(70))
    case 42..<50:
        return .update(id: id, sync: rng.chance(70), rng.pick(MFSMutation.allCases), otherID: rng.pick(mfsIDs))
    case 50..<62:
        return .invalidate(id: id)
    case 62..<82:
        // Something else writes the file. The manifest inside may carry
        // another id or unusable names.
        let manifest = mfsRandomManifest(&rng)
        let good = (try? mfsEncodeJSON(manifest)) ?? Data()
        switch rng.below(8) {
        case 0, 1, 2, 3:
            return .plant(id: id, good, what: "good, id \(manifest.id), main \(manifest.main), extras \(manifest.extras)")
        case 4:
            return .plant(id: id, Data(), what: "empty")
        case 5:
            return .plant(id: id, good.prefix(good.count / 2), what: "truncated")
        case 6:
            return .plant(id: id, Data(#"{"id":"\#(manifest.id)","extras":[],"stamp":"2023-11-14T22:13:20Z"}"#.utf8),
                          what: "missing key")
        default:
            return .plant(
                id: id,
                Data(#"{"id":"\#(manifest.id)","main":"Book.bin","extras":[],"stamp":"2023-11-14T22:13:20.625Z"}"#.utf8),
                what: "fractional date")
        }
    case 82..<85:
        return .plantDirectory(id: id)
    case 85..<89:
        return .removeFile(id: id)
    case 89..<93:
        // The empty id's folder is the library root; removing it takes
        // every source with it, so do that less often.
        return .removeFolder(id: id.isEmpty && rng.chance(75) ? "alpha" : id)
    default:
        return .makeFolder(id: id)
    }
}

/// An error reduced to something that can be compared.
private func mfsErrorKey(_ error: any Error) -> String {
    if let own = error as? MFSServiceError { return "\(own)" }
    let ns = error as NSError
    return "\(ns.domain) \(ns.code)"
}

// MARK: - Tests

@Suite("Manifest file store")
final class ManifestFileStoreTests {

    private let base: URL

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ManifestFileStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    private func library(_ name: String = "lib", manifestFileName: String = "manifest.json") throws -> MFSLibrary {
        try MFSLibrary(in: base, named: name, manifestFileName: manifestFileName)
    }

    // MARK: read(at:decode:admitting:)

    @Test("Reading a path with nothing at it is .missing, and neither closure runs")
    func readMissing() throws {
        let lib = try library()
        var decodeCalls = 0
        var admitCalls = 0
        let outcome = ManifestFileStore<MFSManifest>.read(
            at: lib.layout.manifestFile(for: "abc"),
            decode: { decodeCalls += 1; return try mfsDecodeJSON($0) },
            admitting: { admitCalls += 1; return $0 }
        )
        #expect(mfsKind(outcome) == .missing)
        #expect(outcome.manifest == nil)
        #expect(decodeCalls == 0)
        #expect(admitCalls == 0)
    }

    @Test("A folder at the path exists but cannot be read: .unreadable, decode not called")
    func readDirectory() throws {
        let lib = try library()
        lib.plantDirectoryAtManifestPath(id: "abc")
        var decodeCalls = 0
        let outcome = ManifestFileStore<MFSManifest>.read(
            at: lib.layout.manifestFile(for: "abc"),
            decode: { decodeCalls += 1; return try mfsDecodeJSON($0) },
            admitting: mfsAdmitAll
        )
        #expect(mfsKind(outcome) == .unreadable)
        #expect(outcome.manifest == nil)
        #expect(decodeCalls == 0)
    }

    @Test("Bytes that do not decode are .unreadable with the decoder's error, and admitting is not called",
          arguments: ["", "{", #"{"id":"abc","extras":[],"stamp":"2023-11-14T22:13:20Z"}"#])
    func readUndecodable(text: String) throws {
        let lib = try library()
        lib.plant(Data(text.utf8), id: "abc")
        var admitCalls = 0
        let outcome = ManifestFileStore<MFSManifest>.read(
            at: lib.layout.manifestFile(for: "abc"),
            decode: mfsDecodeJSON,
            admitting: { admitCalls += 1; return $0 }
        )
        guard case .unreadable(let error) = outcome else {
            Issue.record("expected .unreadable, got \(outcome)")
            return
        }
        #expect(error is DecodingError)
        #expect(admitCalls == 0)
    }

    @Test("The error decode throws is handed back as it is")
    func readPassesTheDecodeErrorOn() throws {
        let lib = try library()
        lib.plant(Data("anything".utf8), id: "abc")
        let outcome = ManifestFileStore<MFSManifest>.read(
            at: lib.layout.manifestFile(for: "abc"),
            decode: { _ in throw MFSCodecFailure() },
            admitting: mfsAdmitAll
        )
        guard case .unreadable(let error) = outcome else {
            Issue.record("expected .unreadable, got \(outcome)")
            return
        }
        #expect(error is MFSCodecFailure)
    }

    @Test("A decoded value the caller refuses is .rejected and carries the decoded value")
    func readRejected() throws {
        let lib = try library()
        let onDisk = mfsManifest(main: "../x")
        lib.plant(try mfsEncodeJSON(onDisk), id: "abc")
        let outcome = ManifestFileStore<MFSManifest>.read(
            at: lib.layout.manifestFile(for: "abc"),
            decode: mfsDecodeJSON,
            admitting: { $0.confined(toID: "abc", isUsableFileName: SourcePathRules.isUsableFileName) }
        )
        #expect(mfsKind(outcome) == .rejected(decoded: onDisk))
        #expect(outcome.manifest == nil)
    }

    @Test("A decoded value the caller admits is .loaded with both the admitted and the decoded value")
    func readLoaded() throws {
        let lib = try library()
        let onDisk = mfsManifest(id: "someone-else", extras: ["a.css", "../b.css"])
        lib.plant(try mfsEncodeJSON(onDisk), id: "abc")
        let outcome = ManifestFileStore<MFSManifest>.read(
            at: lib.layout.manifestFile(for: "abc"),
            decode: mfsDecodeJSON,
            admitting: { $0.confined(toID: "abc", isUsableFileName: SourcePathRules.isUsableFileName) }
        )
        let admitted = mfsManifest(id: "abc", extras: ["a.css"])
        #expect(mfsKind(outcome) == .loaded(admitted, decoded: onDisk))
        #expect(outcome.manifest == admitted)
    }

    @Test("The steps run in order: exists, read, decode, admit")
    func readOrder() throws {
        let lib = try library()
        lib.plant(try mfsEncodeJSON(mfsManifest()), id: "abc")
        var steps: [String] = []
        let outcome = ManifestFileStore<MFSManifest>.read(
            at: lib.layout.manifestFile(for: "abc"),
            decode: { steps.append("decode \($0.count)"); return try mfsDecodeJSON($0) },
            admitting: { steps.append("admit \($0.id)"); return $0 }
        )
        #expect(outcome.manifest == mfsManifest())
        #expect(steps == ["decode \(lib.bytes(id: "abc")?.count ?? -1)", "admit abc"])
    }

    // MARK: load

    @Test("A new store has nothing in memory, and a missing file leaves it so")
    func loadMissingKeepsNothing() throws {
        let lib = try library()
        var store = mfsJSONStore(lib.layout)
        #expect(store.cached(id: "abc") == nil)
        let outcome = store.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(outcome) == .missing)
        #expect(store.cached(id: "abc") == nil)

        // No negative memory: the file is seen as soon as it appears.
        lib.plant(try mfsEncodeJSON(mfsManifest()), id: "abc")
        let second = store.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(second) == .loaded(mfsManifest(), decoded: mfsManifest()))
    }

    @Test("An unreadable file is not remembered: every load reads and decodes again")
    func loadUnreadableKeepsNothing() throws {
        let lib = try library()
        let decodes = MFSCounter()
        var store = ManifestFileStore<MFSManifest>(
            layout: lib.layout, encode: mfsEncodeJSON,
            decode: { decodes.bump(); return try mfsDecodeJSON($0) }
        )
        lib.plant(Data("{".utf8), id: "abc")
        let first = store.load(id: "abc", admitting: mfsAdmitAll)
        let second = store.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(first) == .unreadable)
        #expect(mfsKind(second) == .unreadable)
        #expect(decodes.count == 2)
        #expect(store.cached(id: "abc") == nil)
    }

    @Test("A rejected value is not remembered: every load decodes and asks again")
    func loadRejectedKeepsNothing() throws {
        let lib = try library()
        let decodes = MFSCounter()
        var store = ManifestFileStore<MFSManifest>(
            layout: lib.layout, encode: mfsEncodeJSON,
            decode: { decodes.bump(); return try mfsDecodeJSON($0) }
        )
        lib.plant(try mfsEncodeJSON(mfsManifest()), id: "abc")
        var admitCalls = 0
        let first = store.load(id: "abc") { _ in admitCalls += 1; return nil }
        let second = store.load(id: "abc") { _ in admitCalls += 1; return nil }
        #expect(mfsKind(first) == .rejected(decoded: mfsManifest()))
        #expect(mfsKind(second) == .rejected(decoded: mfsManifest()))
        #expect(decodes.count == 2)
        #expect(admitCalls == 2)
        #expect(store.cached(id: "abc") == nil)

        // The same bytes are usable as soon as the caller admits them.
        let third = store.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(third) == .loaded(mfsManifest(), decoded: mfsManifest()))
    }

    @Test("A loaded value is kept in its admitted form and then served without the disk or the closures")
    func loadKeepsTheAdmittedValue() throws {
        let lib = try library()
        let decodes = MFSCounter()
        var store = ManifestFileStore<MFSManifest>(
            layout: lib.layout, encode: mfsEncodeJSON,
            decode: { decodes.bump(); return try mfsDecodeJSON($0) }
        )
        let onDisk = mfsManifest(id: "foreign", extras: ["a.css", "../b.css"])
        let admitted = mfsManifest(id: "abc", extras: ["a.css"])
        lib.plant(try mfsEncodeJSON(onDisk), id: "abc")

        let first = store.load(id: "abc") {
            $0.confined(toID: "abc", isUsableFileName: SourcePathRules.isUsableFileName)
        }
        #expect(mfsKind(first) == .loaded(admitted, decoded: onDisk))
        #expect(store.cached(id: "abc") == admitted)
        #expect(decodes.count == 1)

        // The file changes, then goes away with its folder: the store does
        // not look.
        lib.plant(Data("{".utf8), id: "abc")
        var admitCalls = 0
        let second = store.load(id: "abc") { _ in admitCalls += 1; return nil }
        lib.removeFolder(id: "abc")
        let third = store.load(id: "abc") { _ in admitCalls += 1; return nil }
        #expect(mfsKind(second) == .cached(admitted))
        #expect(mfsKind(third) == .cached(admitted))
        #expect(second.manifest == admitted)
        #expect(decodes.count == 1)
        #expect(admitCalls == 0)

        // Only invalidate makes it look again.
        store.invalidate(id: "abc")
        #expect(store.cached(id: "abc") == nil)
        let fourth = store.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(fourth) == .missing)
    }

    @Test("Each id has its own entry; invalidating one leaves the others, and an unknown id is no error")
    func idsAreSeparate() throws {
        let lib = try library()
        var store = mfsJSONStore(lib.layout)
        lib.makeFolder("one")
        lib.makeFolder("two")
        try store.save(mfsManifest(id: "one"), id: "one")
        try store.save(mfsManifest(id: "two"), id: "two")
        store.invalidate(id: "one")
        store.invalidate(id: "never-seen")
        #expect(store.cached(id: "one") == nil)
        #expect(store.cached(id: "two") == mfsManifest(id: "two"))
    }

    @Test("A copy of the store has its own memory")
    func copiesAreIndependent() throws {
        let lib = try library()
        var store = mfsJSONStore(lib.layout)
        lib.makeFolder("abc")
        try store.save(mfsManifest(), id: "abc")
        var copy = store
        copy.invalidate(id: "abc")
        #expect(store.cached(id: "abc") == mfsManifest())
        #expect(copy.cached(id: "abc") == nil)
    }

    // MARK: save

    @Test("save encodes once, writes exactly the encoded bytes, and keeps the value")
    func saveWritesAndKeeps() throws {
        let lib = try library()
        let encodes = MFSCounter()
        var store = ManifestFileStore<MFSManifest>(
            layout: lib.layout,
            encode: { encodes.bump(); return try mfsEncodeJSON($0) },
            decode: mfsDecodeJSON
        )
        lib.makeFolder("abc")
        try store.save(mfsManifest(), id: "abc")
        #expect(encodes.count == 1)
        #expect(lib.bytes(id: "abc") == (try mfsEncodeJSON(mfsManifest())))
        #expect(store.cached(id: "abc") == mfsManifest())
        // Nothing but the file is left in the folder.
        #expect(try FileManager.default.contentsOfDirectory(atPath: lib.layout.folder(for: "abc").path) == ["manifest.json"])
    }

    @Test("save replaces the file instead of rewriting it, so a reader holding the old file keeps whole old bytes")
    func saveReplacesTheFile() throws {
        let lib = try library()
        var store = mfsJSONStore(lib.layout)
        lib.makeFolder("abc")
        try store.save(mfsManifest(extras: ["old.css"]), id: "abc")
        let oldBytes = try #require(lib.bytes(id: "abc"))

        // A second name for the old file stands for a reader that opened
        // it before the save.
        let manifestPath = lib.root.path + "/abc/manifest.json"
        let heldPath = lib.root.path + "/held-by-a-reader"
        try FileManager.default.linkItem(atPath: manifestPath, toPath: heldPath)

        try store.save(mfsManifest(extras: ["new.css", "newer.css"]), id: "abc")
        #expect(FileManager.default.contents(atPath: heldPath) == oldBytes)
        #expect(lib.bytes(id: "abc") == (try mfsEncodeJSON(mfsManifest(extras: ["new.css", "newer.css"]))))
    }

    @Test("save creates no folder: into a missing folder it throws and keeps nothing")
    func saveIntoMissingFolder() throws {
        let lib = try library()
        var store = mfsJSONStore(lib.layout)
        let thrown = mfsThrown { try store.save(mfsManifest(), id: "abc") }
        #expect(thrown != nil)
        #expect(store.cached(id: "abc") == nil)
        #expect(!FileManager.default.fileExists(atPath: lib.layout.folder(for: "abc").path))
    }

    @Test("A failed write leaves the value in memory and the bytes on disk as they were")
    func failedWriteChangesNothing() throws {
        let lib = try library()
        var store = mfsJSONStore(lib.layout)
        lib.makeFolder("abc")
        let old = mfsManifest(extras: ["old.css"])
        try store.save(old, id: "abc")
        let oldBytes = lib.bytes(id: "abc")

        // A folder at the manifest path cannot be replaced by a file.
        lib.plantDirectoryAtManifestPath(id: "abc")
        let ontoFolder = mfsThrown { try store.save(mfsManifest(extras: ["new.css"]), id: "abc") }
        #expect(ontoFolder != nil)
        #expect(store.cached(id: "abc") == old)
        #expect(lib.disk(id: "abc").hasPrefix("directory"))

        // And with the old file back in place, a missing folder for
        // another id fails without touching this one.
        lib.plant(oldBytes ?? Data(), id: "abc")
        let intoNothing = mfsThrown { try store.save(mfsManifest(id: "gone"), id: "gone") }
        #expect(intoNothing != nil)
        #expect(store.cached(id: "gone") == nil)
        #expect(store.cached(id: "abc") == old)
        #expect(lib.bytes(id: "abc") == oldBytes)
    }

    @Test("A failed encode throws that error, writes nothing and leaves the value in memory as it was")
    func failedEncodeChangesNothing() throws {
        let lib = try library()
        lib.makeFolder("abc")
        var good = mfsJSONStore(lib.layout)
        let old = mfsManifest(extras: ["old.css"])
        try good.save(old, id: "abc")
        let oldBytes = lib.bytes(id: "abc")

        var failing = ManifestFileStore<MFSManifest>(
            layout: lib.layout, encode: { _ in throw MFSCodecFailure() }, decode: mfsDecodeJSON
        )
        let loaded = failing.load(id: "abc", admitting: mfsAdmitAll)
        #expect(loaded.manifest == old)
        let thrown = mfsThrown { try failing.save(mfsManifest(extras: ["new.css"]), id: "abc") }
        #expect(thrown is MFSCodecFailure)
        #expect(failing.cached(id: "abc") == old)
        #expect(lib.bytes(id: "abc") == oldBytes)
    }

    @Test("save does not examine the id or the value: it writes where the layout says")
    func saveUsesTheIDAsGiven() throws {
        let lib = try library()
        var store = mfsJSONStore(lib.layout)
        // The id is a path of two levels, and the value names another id
        // and a main file outside the folder. None of that is the store's
        // business.
        lib.makeFolder("deep/er")
        let odd = mfsManifest(id: "someone-else", main: "../x")
        try store.save(odd, id: "deep/er")
        #expect(store.cached(id: "deep/er") == odd)
        #expect(FileManager.default.fileExists(atPath: lib.root.path + "/deep/er/manifest.json"))
        #expect(store.cached(id: "someone-else") == nil)
    }

    @Test("After save, load returns the value as passed; after invalidate, what the bytes decode to")
    func saveThenLoadVersusInvalidateThenLoad() throws {
        let lib = try library()
        var store = mfsJSONStore(lib.layout)
        lib.makeFolder("abc")
        // Passed with a fraction of a second, a foreign id and an unusable
        // extra name; the file holds whole seconds.
        let passed = mfsManifest(id: "foreign", extras: ["a.css", "../b.css"], stamp: mfsFractionalDate)
        try store.save(passed, id: "abc")

        var admitCalls = 0
        let admit: (MFSManifest) -> MFSManifest? = {
            admitCalls += 1
            return $0.confined(toID: "abc", isUsableFileName: SourcePathRules.isUsableFileName)
        }

        let afterSave = store.load(id: "abc", admitting: admit)
        #expect(mfsKind(afterSave) == .cached(passed))
        #expect(admitCalls == 0)

        store.invalidate(id: "abc")
        let afterInvalidate = store.load(id: "abc", admitting: admit)
        let decoded = mfsManifest(id: "foreign", extras: ["a.css", "../b.css"], stamp: mfsWholeDate)
        let admitted = mfsManifest(id: "abc", extras: ["a.css"], stamp: mfsWholeDate)
        #expect(mfsKind(afterInvalidate) == .loaded(admitted, decoded: decoded))
        #expect(admitCalls == 1)
        #expect(afterInvalidate.manifest != passed)
        #expect(store.cached(id: "abc") == admitted)
    }

    @Test("Saving and then invalidating ends where planting the same bytes and invalidating ends")
    func saveThenInvalidateEqualsAnExternalWrite() throws {
        let saved = try library("saved")
        let planted = try library("planted")
        var a = mfsJSONStore(saved.layout)
        var b = mfsJSONStore(planted.layout)
        let value = mfsManifest(stamp: mfsFractionalDate)
        saved.makeFolder("abc")

        try a.save(value, id: "abc")
        a.invalidate(id: "abc")
        planted.plant(try mfsEncodeJSON(value), id: "abc")
        b.invalidate(id: "abc")

        #expect(a.cached(id: "abc") == nil)
        #expect(b.cached(id: "abc") == nil)
        #expect(saved.disk(id: "abc") == planted.disk(id: "abc"))
        let fromA = a.load(id: "abc", admitting: mfsAdmitAll)
        let fromB = b.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(fromA) == mfsKind(fromB))
        #expect(fromA.manifest == mfsManifest(stamp: mfsWholeDate))
    }

    // MARK: No format and no single-level assumption

    @Test("The store works unchanged with a codec that is not JSON")
    func propertyListCodec() throws {
        let lib = try library(manifestFileName: "Info.plist")
        var store = ManifestFileStore<MFSManifest>(
            layout: lib.layout,
            encode: {
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                return try encoder.encode($0)
            },
            decode: { try PropertyListDecoder().decode(MFSManifest.self, from: $0) }
        )
        lib.makeFolder("abc")
        let passed = mfsManifest(extras: ["a.css", "../b.css"], stamp: mfsFractionalDate)
        try store.save(passed, id: "abc")

        let bytes = try #require(lib.bytes(id: "abc"))
        #expect(bytes.prefix(6) == Data("bplist".utf8))
        #expect(throws: (any Error).self) { try mfsDecodeJSON(bytes) }

        store.invalidate(id: "abc")
        let outcome = store.load(id: "abc") {
            $0.confined(toID: "abc", isUsableFileName: SourcePathRules.isUsableFileName)
        }
        // A property list keeps the fraction of a second that the JSON
        // form drops, so here only admitting changes the value.
        #expect(mfsKind(outcome) == .loaded(mfsManifest(extras: ["a.css"], stamp: mfsFractionalDate), decoded: passed))

        // JSON bytes in the same place are simply unreadable to this store.
        lib.plant(try mfsEncodeJSON(passed), id: "abc")
        store.invalidate(id: "abc")
        let wrongFormat = store.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(wrongFormat) == .unreadable)
    }

    @Test("The store works unchanged when the manifest file sits in a folder inside the source's folder")
    func manifestFileNameWithSubPath() throws {
        let lib = try library(manifestFileName: "Contents/Meta/info.json")
        var store = mfsJSONStore(lib.layout)
        lib.makeFolder("abc")

        // Nothing is created on the way: without the inner folders the
        // load is .missing and the save fails.
        let before = store.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(before) == .missing)
        let thrown = mfsThrown { try store.save(mfsManifest(), id: "abc") }
        #expect(thrown != nil)
        #expect(store.cached(id: "abc") == nil)

        try FileManager.default.createDirectory(
            atPath: lib.root.path + "/abc/Contents/Meta", withIntermediateDirectories: true)
        try store.save(mfsManifest(), id: "abc")
        #expect(FileManager.default.contents(atPath: lib.root.path + "/abc/Contents/Meta/info.json")
                == (try mfsEncodeJSON(mfsManifest())))

        var fresh = mfsJSONStore(lib.layout)
        let outcome = fresh.load(id: "abc", admitting: mfsAdmitAll)
        #expect(mfsKind(outcome) == .loaded(mfsManifest(), decoded: mfsManifest()))
    }

    // MARK: The original against the store

    /// Runs one operation on both services and their libraries and returns
    /// what each of them answered.
    private func apply(
        _ operation: MFSOperation,
        reference: MFSReferenceService, _ referenceLib: MFSLibrary,
        wired: MFSWiredService, _ wiredLib: MFSLibrary
    ) -> (reference: String, wired: String) {
        func attempt(_ body: () throws -> Void) -> String {
            do { try body(); return "ok" } catch { return "threw \(mfsErrorKey(error))" }
        }
        func mutate(_ mutation: MFSMutation, otherID: String) -> (inout MFSManifest) -> Void {
            { manifest in
                switch mutation {
                case .addExtra: manifest.extras.append("added.css")
                case .clearExtras: manifest.extras = []
                case .breakMain: manifest.main = "../broken.bin"
                case .moveToOtherID: manifest = MFSManifest(id: otherID, main: manifest.main,
                                                            extras: manifest.extras, stamp: manifest.stamp)
                }
            }
        }
        switch operation {
        case .load(let id):
            let a = reference.loadDictManifest(id: id)
            let b = wired.loadDictManifest(id: id)
            return ("\(String(describing: a))", "\(String(describing: b))")
        case .save(let manifest, let sync):
            let a = attempt { try reference.saveDictManifest(manifest, syncCountsToMetadata: sync) }
            let b = attempt { try wired.saveDictManifest(manifest, syncCountsToMetadata: sync) }
            return (a, b)
        case .update(let id, let sync, let mutation, let otherID):
            let a = attempt {
                try reference.updateDictManifest(id: id, syncCountsToMetadata: sync, mutate(mutation, otherID: otherID))
            }
            let b = attempt {
                try wired.updateDictManifest(id: id, syncCountsToMetadata: sync, mutate(mutation, otherID: otherID))
            }
            return (a, b)
        case .invalidate(let id):
            reference.invalidateDictManifestCache(id: id)
            wired.invalidateDictManifestCache(id: id)
        case .plant(let id, let data, _):
            referenceLib.plant(data, id: id)
            wiredLib.plant(data, id: id)
        case .plantDirectory(let id):
            referenceLib.plantDirectoryAtManifestPath(id: id)
            wiredLib.plantDirectoryAtManifestPath(id: id)
        case .removeFile(let id):
            referenceLib.removeManifest(id: id)
            wiredLib.removeManifest(id: id)
        case .removeFolder(let id):
            referenceLib.removeFolder(id: id)
            wiredLib.removeFolder(id: id)
        case .makeFolder(let id):
            referenceLib.makeFolder(id)
            wiredLib.makeFolder(id)
        }
        return ("done", "done")
    }

    /// Some error texts in the log lines carry the path of the file, and
    /// the two libraries sit in differently named folders; some carry the
    /// memory address of an underlying error object.
    private func neutral(_ events: [String], side: String) -> [String] {
        events.map {
            $0.replacingOccurrences(of: "/\(side)/Library", with: "/<side>/Library")
                .replacingOccurrences(of: #"0x[0-9a-f]+"#, with: "<address>", options: .regularExpression)
        }
    }

    @Test("Random sequences of loads, saves, updates, invalidations and outside changes: the store-backed service matches the original after every step",
          arguments: [1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233] as [UInt64])
    func differential(seed: UInt64) throws {
        let referenceLib = try library("reference-\(seed)")
        let wiredLib = try library("wired-\(seed)")
        let reference = MFSReferenceService(layout: referenceLib.layout)
        let wired = MFSWiredService(layout: wiredLib.layout)
        var rng = MFSRandom(state: seed)
        var seen: [String: Int] = [:]

        for step in 0..<600 {
            let operation = mfsRandomOperation(&rng)
            let eventsBefore = reference.events.count
            let answers = apply(operation, reference: reference, referenceLib, wired: wired, wiredLib)
            let context = "seed \(seed) step \(step) \(operation)"

            let sameAnswer = answers.reference == answers.wired
            #expect(sameAnswer, "\(context): \(answers.reference) vs \(answers.wired)")

            var sameCache = true
            var sameDisk = true
            for id in mfsIDs {
                let kept = wired.manifestStore.cached(id: id)
                if kept != reference.dictManifestCache[id] { sameCache = false }
                if referenceLib.disk(id: id) != wiredLib.disk(id: id) { sameDisk = false }
            }
            #expect(sameCache, "\(context): cache differs")
            #expect(sameDisk, "\(context): disk differs")

            let sameRefused = reference.refusedManifestIds == wired.refusedManifestIds
            #expect(sameRefused, "\(context): refused \(reference.refusedManifestIds) vs \(wired.refusedManifestIds)")

            let referenceEvents = neutral(reference.events, side: "reference-\(seed)")
            let wiredEvents = neutral(wired.events, side: "wired-\(seed)")
            let sameEvents = referenceEvents == wiredEvents
            #expect(sameEvents, "\(context): \(referenceEvents.suffix(3)) vs \(wiredEvents.suffix(3))")

            guard sameAnswer, sameCache, sameDisk, sameRefused, sameEvents else { return }

            // Tally what the sequence actually exercised.
            for line in reference.events[eventsBefore...] {
                let key = String(line.prefix(while: { $0 != "." && $0 != ":" }))
                    .replacingOccurrences(of: #" for .*$"#, with: "", options: .regularExpression)
                seen[key, default: 0] += 1
            }
            if answers.reference.hasPrefix("threw") {
                seen[answers.reference, default: 0] += 1
            }
        }

        // The sequence is only evidence if it reached every branch.
        let expected = [
            "📄 Loaded dict manifest", "📄 Saved dict manifest", "❌ Failed to load dict manifest",
            "❌ Dict manifest", "⚠️ Dict manifest", "sync counts",
            "threw NSCocoaErrorDomain \(CocoaError.fileWriteInvalidFileName.rawValue)",
            "threw dictManifestNotFound(id",
        ]
        for key in expected {
            #expect(seen.keys.contains { $0.hasPrefix(key) }, "seed \(seed) never reached: \(key); saw \(seen)")
        }
        #expect(seen.keys.contains { $0.hasPrefix("threw NSCocoaErrorDomain") && !$0.hasSuffix(" \(CocoaError.fileWriteInvalidFileName.rawValue)") },
                "seed \(seed): no failed write; saw \(seen)")
    }

    @Test("Fixed walk through every branch of the original, compared line by line")
    func fixedWalk() throws {
        let referenceLib = try library("reference-fixed")
        let wiredLib = try library("wired-fixed")
        let reference = MFSReferenceService(layout: referenceLib.layout)
        let wired = MFSWiredService(layout: wiredLib.layout)
        let id = "0123456789abcdef"
        let good = try mfsEncodeJSON(mfsManifest(id: id))
        let foreign = try mfsEncodeJSON(mfsManifest(id: "someone-else", extras: ["a.css", "../b.css"]))
        let refused = try mfsEncodeJSON(mfsManifest(id: id, main: "../x"))

        let walk: [MFSOperation] = [
            .load(id: id),                                              // missing: silent
            .save(mfsManifest(id: id), sync: true),                     // folder missing: throws
            .makeFolder(id: id),
            .plant(id: id, refused, what: "refused"),
            .load(id: id),                                              // refused: logged and recorded
            .load(id: id),                                              // refused again: not remembered
            .save(mfsManifest(id: id, stamp: mfsFractionalDate), sync: true), // refused id stays recorded
            .load(id: id),                                              // from memory, as passed
            .invalidate(id: id),
            .load(id: id),                                              // from disk: recorded id cleared
            .plant(id: id, foreign, what: "foreign"),
            .load(id: id),                                              // still from memory
            .invalidate(id: id),
            .load(id: id),                                              // warning, then loaded
            .plant(id: id, Data(), what: "empty"),
            .invalidate(id: id),
            .load(id: id),                                              // failed
            .plant(id: id, good.prefix(10), what: "truncated"),
            .load(id: id),                                              // failed
            .plantDirectory(id: id),
            .load(id: id),                                              // failed: a folder
            .save(mfsManifest(id: id), sync: false),                    // cannot replace a folder
            .update(id: id, sync: true, .addExtra, otherID: id),        // not found
            .plant(id: id, good, what: "good"),
            .update(id: id, sync: false, .addExtra, otherID: id),       // loads, saves, no sync
            .update(id: id, sync: true, .moveToOtherID, otherID: "beta"), // saves under another id: no folder
            .makeFolder(id: "beta"),
            .update(id: id, sync: true, .moveToOtherID, otherID: "beta"),
            .update(id: id, sync: true, .moveToOtherID, otherID: ""),   // unusable id: guard
            .save(mfsManifest(id: "deep/er"), sync: true),              // unusable id: guard
            .removeFolder(id: id),
            .load(id: id),                                              // stale, from memory
            .invalidate(id: id),
            .load(id: id),                                              // missing
            .load(id: "beta"),
        ]
        for (step, operation) in walk.enumerated() {
            let answers = apply(operation, reference: reference, referenceLib, wired: wired, wiredLib)
            #expect(answers.reference == answers.wired, "step \(step) \(operation)")
            for check in [id, "beta", "", "deep/er"] {
                let kept = wired.manifestStore.cached(id: check)
                #expect(kept == reference.dictManifestCache[check], "step \(step) \(operation): cache of \(check)")
                #expect(referenceLib.disk(id: check) == wiredLib.disk(id: check), "step \(step) \(operation): disk of \(check)")
            }
            #expect(reference.refusedManifestIds == wired.refusedManifestIds, "step \(step) \(operation)")
            #expect(neutral(reference.events, side: "reference-fixed") == neutral(wired.events, side: "wired-fixed"),
                    "step \(step) \(operation)")
        }

        // What the original itself did on this walk, so that the comparison
        // above is known to have compared something.
        let lines = reference.events.map { line -> String in
            line.hasPrefix("❌ Failed to load") ? "❌ Failed to load dict manifest for 01234567...: <error>" : line
        }
        #expect(lines == [
            "❌ Dict manifest for 01234567... names an MDX outside its folder",
            "❌ Dict manifest for 01234567... names an MDX outside its folder",
            "sync counts for 0123456789abcdef",
            "📄 Saved dict manifest for 01234567...",
            "📄 Loaded dict manifest for 01234567...",
            "⚠️ Dict manifest for 01234567... had a foreign id or unusable file names — ignored those",
            "📄 Loaded dict manifest for 01234567...",
            "❌ Failed to load dict manifest for 01234567...: <error>",
            "❌ Failed to load dict manifest for 01234567...: <error>",
            "❌ Failed to load dict manifest for 01234567...: <error>",
            "❌ Failed to load dict manifest for 01234567...: <error>",
            "📄 Loaded dict manifest for 01234567...",
            "📄 Saved dict manifest for 01234567...",
            "sync counts for beta",
            "📄 Saved dict manifest for beta...",
        ])
        #expect(reference.refusedManifestIds.isEmpty)
    }
}
