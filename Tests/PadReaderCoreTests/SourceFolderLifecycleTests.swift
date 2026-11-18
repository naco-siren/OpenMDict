import Testing
import Foundation
@testable import PadReaderCore

// Plays a library folder through its life on a real temporary directory,
// asking SourceFolderLayout, SourceFolderState, ResourceAddDecision and
// RemoteAddGate the questions an app's storage service asks them, in the
// same order: where a source lives, whether its folder is complete, whether
// an incomplete folder is abandoned, what a remote-change pass does with
// it, and whether a picked file may be added as a resource.

// MARK: - Fixtures

/// What a source's manifest file holds in these tests.
private struct LifecycleManifest: Codable, Equatable {
    struct Resource: Codable, Equatable {
        var fileName: String
        var hash: String
    }
    var mainFileName: String
    var styles: [Resource] = []
}

/// Why a resource was not added.
private enum LifecycleAddError: Error, Equatable {
    case noManifest
    case duplicateContent(fileName: String)
    case nameConflict(fileName: String, existingHash: String, newHash: String)
}

/// A library on a real directory, wired the way an app's storage service
/// wires the framework types.
private struct LifecycleLibrary {
    static let abandonedAfter: TimeInterval = 600
    static let styleFolderName = "css"

    let base: URL
    let layout: SourceFolderLayout
    private var fm: FileManager { FileManager.default }

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SourceFolderLifecycle-\(UUID().uuidString)", isDirectory: true)
        let root = base
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        layout = SourceFolderLayout(
            root: root,
            manifestFileName: "manifest.json",
            stagingFolderName: ".downloading"
        )
    }

    func destroy() {
        try? fm.removeItem(at: base)
    }

    // MARK: Reading

    func exists(_ url: URL) -> Bool {
        fm.fileExists(atPath: url.path)
    }

    func loadManifest(_ id: String) -> LifecycleManifest? {
        guard let data = try? Data(contentsOf: layout.manifestFile(for: id)) else { return nil }
        return try? JSONDecoder().decode(LifecycleManifest.self, from: data)
    }

    /// The folder holds a manifest and the main file it names.
    func isComplete(_ id: String) -> Bool {
        guard let manifest = loadManifest(id) else { return false }
        return exists(layout.mainFile(for: id, fileName: manifest.mainFileName))
    }

    func isAbandoned(_ id: String, now: Date) -> Bool {
        let dir = layout.folder(for: id)
        return SourceFolderState.isAbandoned(
            isComplete: isComplete(id),
            lastModified: (try? fm.attributesOfItem(atPath: dir.path))?[.modificationDate] as? Date,
            now: now,
            threshold: Self.abandonedAfter
        )
    }

    var rootEntries: [String] {
        ((try? fm.contentsOfDirectory(atPath: layout.root.path)) ?? []).sorted()
    }

    var hasAnySource: Bool {
        SourceFolderState.hasAnySource(
            folderNames: (try? fm.contentsOfDirectory(atPath: layout.root.path)) ?? [],
            hasManifest: { name in exists(layout.manifestFile(for: name)) }
        )
    }

    /// Step 1 of a remote-change pass for a source that is announced but
    /// not loaded.
    func localDecision(_ id: String, now: Date) -> RemoteAddGate.LocalDecision {
        RemoteAddGate.local(
            folderExists: exists(layout.folder(for: id)),
            isComplete: isComplete(id),
            isAbandoned: isAbandoned(id, now: now)
        )
    }

    /// A path relative to the temporary base, with `..` resolved, for
    /// assertions that must not depend on where the base is.
    func relative(_ url: URL) -> String {
        let basePath = base.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(basePath) else { return "OUTSIDE:" + path }
        return String(path.dropFirst(basePath.count))
    }

    // MARK: Writing

    func write(_ text: String, to url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func saveManifest(_ manifest: LifecycleManifest, id: String) throws {
        try JSONEncoder().encode(manifest).write(to: layout.manifestFile(for: id), options: .atomic)
    }

    func setModified(_ date: Date, of url: URL) throws {
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    func modified(_ url: URL) throws -> Date {
        try #require(try fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
    }

    /// A local import: main file first, manifest last.
    func importSource(_ id: String, mainFileName: String = "main.bin", stopBeforeManifest: Bool = false) throws {
        try fm.createDirectory(at: layout.folder(for: id), withIntermediateDirectories: true)
        try write("main-\(id)", to: layout.mainFile(for: id, fileName: mainFileName))
        if stopBeforeManifest { return }
        try saveManifest(LifecycleManifest(mainFileName: mainFileName), id: id)
    }

    /// The first half of a fetch: files assembled under the staging folder,
    /// manifest written last.
    func stageFetch(_ id: String, mainFileName: String = "main.bin", stopBeforeManifest: Bool = false) throws {
        let staging = layout.stagingFolder(for: id)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try fm.createDirectory(
            at: staging.appendingPathComponent(Self.styleFolderName, isDirectory: true),
            withIntermediateDirectories: true
        )
        try write("main-\(id)", to: staging.appendingPathComponent(mainFileName))
        if stopBeforeManifest { return }
        try JSONEncoder().encode(LifecycleManifest(mainFileName: mainFileName))
            .write(to: staging.appendingPathComponent(layout.manifestFileName), options: .atomic)
    }

    /// The second half of a fetch: one rename into place.
    func publishFetch(_ id: String) throws {
        try fm.moveItem(at: layout.stagingFolder(for: id), to: layout.folder(for: id))
    }

    func remove(_ url: URL) throws {
        try fm.removeItem(at: url)
    }

    /// Removes every staged fetch, as done once at launch.
    func sweepStaging() {
        let staging = layout.stagingRoot
        guard exists(staging) else { return }
        try? fm.removeItem(at: staging)
    }

    /// A stand-in for a content digest (FNV-1a over the bytes).
    static func digest(_ text: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x100000001b3
        }
        return String(h, radix: 16)
    }

    /// Adds a style sheet the way a storage service adds a resource: digest,
    /// decision, copy, manifest.
    func addStyle(_ id: String, fileName: String, content: String) throws {
        guard var manifest = loadManifest(id) else { throw LifecycleAddError.noManifest }
        let hash = Self.digest(content)
        switch ResourceAddDecision.decide(
            existing: manifest.styles.map { (fileName: $0.fileName, hash: $0.hash) },
            incomingName: fileName,
            incomingHash: hash
        ) {
        case .accept:
            break
        case .duplicateContent:
            throw LifecycleAddError.duplicateContent(fileName: fileName)
        case .nameConflict(let existingHash):
            throw LifecycleAddError.nameConflict(fileName: fileName, existingHash: existingHash, newHash: hash)
        }
        try write(
            content,
            to: layout.resourceFolder(for: id, named: Self.styleFolderName).appendingPathComponent(fileName)
        )
        manifest.styles.append(.init(fileName: fileName, hash: hash))
        try saveManifest(manifest, id: id)
    }

    func addStyleOutcome(_ id: String, fileName: String, content: String) -> LifecycleAddError? {
        do {
            try addStyle(id, fileName: fileName, content: content)
            return nil
        } catch let error as LifecycleAddError {
            return error
        } catch {
            Issue.record("unexpected error: \(error)")
            return nil
        }
    }

    func styleFiles(_ id: String) -> [String] {
        let dir = layout.resourceFolder(for: id, named: Self.styleFolderName)
        return ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }

    func text(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) }
    }
}

// MARK: - Tests

@Suite("Source folder lifecycle on a real directory")
final class SourceFolderLifecycleTests {

    private let lib: LifecycleLibrary
    /// A fixed "now" in the past: folder dates are set relative to it, so
    /// every date a test sets is older than anything the real clock stamps.
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    init() throws {
        lib = try LifecycleLibrary()
    }

    deinit {
        lib.destroy()
    }

    // MARK: Paths on disk

    @Test("The layout puts each item where the library has always kept it")
    func pathsOnDisk() {
        let l = lib.layout
        #expect(lib.relative(l.root) == "/Library/Sources")
        #expect(lib.relative(l.folder(for: "abc")) == "/Library/Sources/abc")
        #expect(lib.relative(l.manifestFile(for: "abc")) == "/Library/Sources/abc/manifest.json")
        #expect(lib.relative(l.mainFile(for: "abc", fileName: "Book.bin")) == "/Library/Sources/abc/Book.bin")
        #expect(lib.relative(l.resourceFolder(for: "abc", named: "css")) == "/Library/Sources/abc/css")
        #expect(lib.relative(l.stagingRoot) == "/Library/Sources/.downloading")
        #expect(lib.relative(l.stagingFolder(for: "abc")) == "/Library/Sources/.downloading/abc")

        // Folder URLs end in a slash whether or not anything is on disk.
        #expect(l.folder(for: "abc").absoluteString.hasSuffix("/abc/"))
        #expect(l.stagingRoot.absoluteString.hasSuffix("/.downloading/"))
        #expect(l.stagingFolder(for: "abc").absoluteString.hasSuffix("/.downloading/abc/"))
        #expect(l.resourceFolder(for: "abc", named: "css").absoluteString.hasSuffix("/abc/css/"))
        // File URLs do not, as long as no folder sits at that path.
        #expect(l.manifestFile(for: "abc").absoluteString.hasSuffix("/abc/manifest.json"))
        #expect(l.mainFile(for: "abc", fileName: "Book.bin").absoluteString.hasSuffix("/abc/Book.bin"))
    }

    @Test("A file URL gains a trailing slash once a folder exists at that path")
    func fileURLFollowsTheDisk() throws {
        let before = lib.layout.mainFile(for: "abc", fileName: "css")
        #expect(before.absoluteString.hasSuffix("/abc/css"))

        try FileManager.default.createDirectory(
            at: lib.layout.resourceFolder(for: "abc", named: "css"),
            withIntermediateDirectories: true
        )
        let after = lib.layout.mainFile(for: "abc", fileName: "css")
        #expect(after.absoluteString.hasSuffix("/abc/css/"))
        #expect(after.path == before.path)
    }

    // MARK: A fetch

    @Test("A fetched source is invisible while staged and complete once moved into place")
    func fetchThroughStaging() throws {
        let id = "fetched"
        #expect(lib.localDecision(id, now: now) == .considerFetch)
        #expect(RemoteAddGate.fetch(isRecoverableFromCloud: true, transferInFlight: false, backingOff: false) == .fetch)

        // Half-way through the fetch: main file staged, no manifest yet.
        try lib.stageFetch(id, stopBeforeManifest: true)
        #expect(lib.rootEntries == [".downloading"])
        #expect(!lib.exists(lib.layout.folder(for: id)))
        #expect(!lib.hasAnySource)
        #expect(!lib.isComplete(id))
        // Nothing is at the source's own folder, so the pass would still
        // consider a fetch; only the in-flight guard holds it back.
        #expect(lib.localDecision(id, now: now) == .considerFetch)
        #expect(RemoteAddGate.fetch(isRecoverableFromCloud: true, transferInFlight: true, backingOff: false) == .transferInFlight)
        // No folder, no date: never abandoned, however far "now" moves on.
        #expect(!lib.isAbandoned(id, now: now.addingTimeInterval(10_000_000)))

        // Fully staged, manifest and all: still not a source.
        try lib.stageFetch(id)
        #expect(lib.exists(lib.layout.stagingFolder(for: id).appendingPathComponent("manifest.json")))
        #expect(!lib.hasAnySource)
        #expect(lib.localDecision(id, now: now) == .considerFetch)

        // One rename publishes it.
        try lib.publishFetch(id)
        #expect(!lib.exists(lib.layout.stagingFolder(for: id)))
        #expect(lib.exists(lib.layout.stagingRoot))
        #expect(lib.rootEntries == [".downloading", id])
        #expect(lib.exists(lib.layout.manifestFile(for: id)))
        #expect(lib.text(lib.layout.mainFile(for: id, fileName: "main.bin")) == "main-fetched")
        #expect(lib.exists(lib.layout.resourceFolder(for: id, named: "css")))
        #expect(lib.isComplete(id))
        #expect(lib.hasAnySource)
        #expect(lib.localDecision(id, now: now) == .loadLocal)
        #expect(!lib.localDecision(id, now: now).considersFetch)
    }

    @Test("Sweeping the staging folder removes staged fetches and no installed source")
    func sweepStaging() throws {
        try lib.importSource("kept")
        try lib.stageFetch("half", stopBeforeManifest: true)
        try lib.stageFetch("whole")
        #expect(lib.rootEntries == [".downloading", "kept"])

        lib.sweepStaging()
        #expect(lib.rootEntries == ["kept"])
        #expect(!lib.exists(lib.layout.stagingRoot))
        #expect(lib.isComplete("kept"))

        // Sweeping when nothing is staged changes nothing.
        lib.sweepStaging()
        #expect(lib.rootEntries == ["kept"])
    }

    @Test("A source with the staging folder's own name as its id shares that folder")
    func idEqualToStagingFolderName() throws {
        #expect(lib.layout.folder(for: ".downloading") == lib.layout.stagingRoot)
        try lib.importSource(".downloading")
        #expect(lib.isComplete(".downloading"))
        // It is hidden from the scan, and the sweep removes it.
        #expect(!lib.hasAnySource)
        lib.sweepStaging()
        #expect(!lib.exists(lib.layout.folder(for: ".downloading")))
    }

    // MARK: An import killed half way

    @Test("An empty folder is in progress up to the threshold and abandoned after it")
    func emptyFolderAges() throws {
        let id = "killed-empty"
        let dir = lib.layout.folder(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        try lib.setModified(now, of: dir)
        #expect(!lib.isAbandoned(id, now: now))
        #expect(lib.localDecision(id, now: now) == .skip)

        try lib.setModified(now.addingTimeInterval(-599), of: dir)
        #expect(!lib.isAbandoned(id, now: now))
        #expect(lib.localDecision(id, now: now) == .skip)

        // Exactly at the threshold: still in progress.
        try lib.setModified(now.addingTimeInterval(-600), of: dir)
        #expect(try lib.modified(dir) == now.addingTimeInterval(-600))
        #expect(!lib.isAbandoned(id, now: now))
        #expect(lib.localDecision(id, now: now) == .skip)

        try lib.setModified(now.addingTimeInterval(-601), of: dir)
        #expect(lib.isAbandoned(id, now: now))
        #expect(lib.localDecision(id, now: now) == .clearLeftoversThenConsiderFetch)
        #expect(lib.localDecision(id, now: now).considersFetch)

        // A folder dated in the future is not abandoned.
        try lib.setModified(now.addingTimeInterval(86_400), of: dir)
        #expect(!lib.isAbandoned(id, now: now))
        #expect(lib.localDecision(id, now: now) == .skip)

        // An incomplete folder never counts as a source.
        #expect(!lib.hasAnySource)
    }

    @Test("A folder with a main file but no manifest is cleared once abandoned, then fetched")
    func killedBeforeManifest() throws {
        let id = "killed"
        let dir = lib.layout.folder(for: id)
        try lib.importSource(id, stopBeforeManifest: true)
        #expect(lib.exists(lib.layout.mainFile(for: id, fileName: "main.bin")))
        #expect(!lib.exists(lib.layout.manifestFile(for: id)))
        #expect(!lib.isComplete(id))
        #expect(!lib.hasAnySource)

        // Just written (the real clock): in progress for a pass happening now.
        #expect(lib.localDecision(id, now: Date()) == .skip)

        // Nothing touched it for longer than the threshold.
        try lib.setModified(now.addingTimeInterval(-3_600), of: dir)
        #expect(lib.localDecision(id, now: now) == .clearLeftoversThenConsiderFetch)

        // The pass clears the leftovers whether or not a fetch can start.
        try lib.remove(dir)
        #expect(!lib.exists(dir))
        #expect(lib.localDecision(id, now: now) == .considerFetch)
        #expect(RemoteAddGate.fetch(isRecoverableFromCloud: false, transferInFlight: false, backingOff: false) == .notUploadedYet)

        // Later the cloud has it: fetched through staging, loads locally.
        try lib.stageFetch(id)
        try lib.publishFetch(id)
        #expect(lib.localDecision(id, now: now) == .loadLocal)
        #expect(lib.hasAnySource)
    }

    @Test("A manifest whose main file is missing, or that cannot be read, leaves the folder incomplete")
    func otherIncompleteShapes() throws {
        // Manifest present, main file gone.
        try lib.importSource("no-main")
        try lib.remove(lib.layout.mainFile(for: "no-main", fileName: "main.bin"))
        try lib.setModified(now.addingTimeInterval(-601), of: lib.layout.folder(for: "no-main"))
        #expect(!lib.isComplete("no-main"))
        #expect(lib.localDecision("no-main", now: now) == .clearLeftoversThenConsiderFetch)
        // ...yet the scan for "any source" only asks for a manifest.
        #expect(lib.hasAnySource)

        // Main file present, manifest unreadable: also cleared once old,
        // main file and all.
        try lib.importSource("bad-manifest")
        try lib.write("{ not json", to: lib.layout.manifestFile(for: "bad-manifest"))
        try lib.setModified(now.addingTimeInterval(-601), of: lib.layout.folder(for: "bad-manifest"))
        #expect(lib.exists(lib.layout.mainFile(for: "bad-manifest", fileName: "main.bin")))
        #expect(!lib.isComplete("bad-manifest"))
        #expect(lib.localDecision("bad-manifest", now: now) == .clearLeftoversThenConsiderFetch)
    }

    @Test("Only a change to the folder's own entries counts as a touch")
    func whatCountsAsTouching() throws {
        let id = "slow-import"
        let dir = lib.layout.folder(for: id)
        let main = lib.layout.mainFile(for: id, fileName: "main.bin")
        try lib.importSource(id, stopBeforeManifest: true)
        let styles = lib.layout.resourceFolder(for: id, named: "css")
        try FileManager.default.createDirectory(at: styles, withIntermediateDirectories: true)

        let old = now.addingTimeInterval(-3_600)
        try lib.setModified(old, of: dir)
        #expect(lib.isAbandoned(id, now: now))

        // An import still appending to its main file does not touch the folder.
        let handle = try FileHandle(forWritingTo: main)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("more bytes".utf8))
        try handle.close()
        #expect(try lib.modified(dir) == old)
        #expect(lib.isAbandoned(id, now: now))
        #expect(lib.localDecision(id, now: now) == .clearLeftoversThenConsiderFetch)

        // Nor does one writing a new file into a resource folder.
        try lib.write("body{}", to: styles.appendingPathComponent("a.css"))
        #expect(try lib.modified(dir) == old)
        #expect(lib.isAbandoned(id, now: now))

        // A new entry directly in the folder does: judged against the real
        // clock it is in progress again.
        try lib.write("x", to: dir.appendingPathComponent("second.bin"))
        #expect(try lib.modified(dir) > old)
        #expect(!lib.isAbandoned(id, now: Date()))
        #expect(lib.localDecision(id, now: Date()) == .skip)
    }

    // MARK: A complete folder

    @Test("A complete folder is never abandoned, however old")
    func completeIsNeverAbandoned() throws {
        let id = "complete"
        try lib.importSource(id)
        let dir = lib.layout.folder(for: id)

        for date in [now, now.addingTimeInterval(-601), Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 86_400)] {
            try lib.setModified(date, of: dir)
            #expect(try lib.modified(dir) == date)
            #expect(lib.isComplete(id))
            #expect(!lib.isAbandoned(id, now: now))
            #expect(!lib.isAbandoned(id, now: .distantFuture))
            #expect(lib.localDecision(id, now: now) == .loadLocal)
        }
        #expect(lib.exists(lib.layout.mainFile(for: id, fileName: "main.bin")))
    }

    // MARK: Any source on disk

    @Test("hasAnySource ignores the staging folder, hidden entries and folders without a manifest")
    func anySourceOnDisk() throws {
        #expect(lib.rootEntries.isEmpty)
        #expect(!lib.hasAnySource)

        // A fully staged fetch.
        try lib.stageFetch("staged")
        #expect(!lib.hasAnySource)

        // The staging folder itself holding a manifest.
        try lib.write("{}", to: lib.layout.stagingRoot.appendingPathComponent("manifest.json"))
        #expect(!lib.hasAnySource)

        // A hidden folder that is a complete source in every other respect.
        try lib.importSource(".hidden")
        #expect(lib.isComplete(".hidden"))
        #expect(!lib.hasAnySource)

        // Hidden and plain files, a manifest lying loose in the root.
        try lib.write("x", to: lib.layout.root.appendingPathComponent(".DS_Store"))
        try lib.write("x", to: lib.layout.root.appendingPathComponent("notes.txt"))
        try lib.write("{}", to: lib.layout.root.appendingPathComponent("manifest.json"))
        #expect(!lib.hasAnySource)

        // A folder with a main file and no manifest; an empty folder.
        try lib.importSource("killed", stopBeforeManifest: true)
        try FileManager.default.createDirectory(at: lib.layout.folder(for: "empty"), withIntermediateDirectories: true)
        #expect(!lib.hasAnySource)

        #expect(lib.rootEntries == [
            ".DS_Store", ".downloading", ".hidden", "empty", "killed", "manifest.json", "notes.txt",
        ])

        // A folder whose "manifest" is itself a folder counts: only
        // existence is asked about.
        try FileManager.default.createDirectory(
            at: lib.layout.folder(for: "odd").appendingPathComponent("manifest.json", isDirectory: true),
            withIntermediateDirectories: true
        )
        #expect(lib.hasAnySource)
        try lib.remove(lib.layout.folder(for: "odd"))
        #expect(!lib.hasAnySource)

        // One real source is enough.
        try lib.importSource("real")
        #expect(lib.hasAnySource)

        // A root that cannot be listed holds no source.
        try lib.remove(lib.layout.root)
        #expect(!lib.hasAnySource)
    }

    // MARK: Resources

    @Test("Resources are added, refused as duplicate content, refused as a taken name")
    func resourceAdds() throws {
        let id = "styled"
        try lib.importSource(id)
        let red = "body{color:red}"
        let blue = "body{color:blue}"
        let redHash = LifecycleLibrary.digest(red)
        let blueHash = LifecycleLibrary.digest(blue)
        #expect(redHash != blueHash)

        // Nothing can be added to a folder that has no manifest.
        try lib.importSource("killed", stopBeforeManifest: true)
        #expect(lib.addStyleOutcome("killed", fileName: "a.css", content: red) == .noManifest)

        // 1. Accepted.
        #expect(lib.addStyleOutcome(id, fileName: "a.css", content: red) == nil)
        #expect(lib.styleFiles(id) == ["a.css"])
        #expect(lib.loadManifest(id)?.styles == [.init(fileName: "a.css", hash: redHash)])

        // 2. The same bytes again under the same name: duplicate, not a
        //    name conflict.
        #expect(lib.addStyleOutcome(id, fileName: "a.css", content: red) == .duplicateContent(fileName: "a.css"))
        // 3. The same bytes under another name: duplicate.
        #expect(lib.addStyleOutcome(id, fileName: "copy.css", content: red) == .duplicateContent(fileName: "copy.css"))
        // 4. New bytes under the taken name: refused, naming what is in the way.
        #expect(
            lib.addStyleOutcome(id, fileName: "a.css", content: blue)
                == .nameConflict(fileName: "a.css", existingHash: redHash, newHash: blueHash)
        )
        // Nothing on disk or in the manifest changed through the refusals.
        #expect(lib.styleFiles(id) == ["a.css"])
        #expect(lib.text(lib.layout.resourceFolder(for: id, named: "css").appendingPathComponent("a.css")) == red)
        #expect(lib.loadManifest(id)?.styles == [.init(fileName: "a.css", hash: redHash)])

        // 5. New bytes under a name that differs only in case: accepted by
        //    the decision (names are compared exactly).
        #expect(
            ResourceAddDecision.decide(
                existing: [(fileName: "a.css", hash: redHash)],
                incomingName: "A.css",
                incomingHash: blueHash
            ) == .accept
        )

        // 6. New bytes, new name: accepted and listed after the first.
        #expect(lib.addStyleOutcome(id, fileName: "b.css", content: blue) == nil)
        #expect(lib.styleFiles(id) == ["a.css", "b.css"])
        #expect(lib.loadManifest(id)?.styles == [
            .init(fileName: "a.css", hash: redHash),
            .init(fileName: "b.css", hash: blueHash),
        ])

        // 7. Content of one listed resource under the name of the other:
        //    duplicate wins.
        #expect(lib.addStyleOutcome(id, fileName: "b.css", content: red) == .duplicateContent(fileName: "b.css"))

        // 8. The same bytes are a duplicate only within one kind and one
        //    source: another source takes them.
        try lib.importSource("other")
        #expect(lib.addStyleOutcome("other", fileName: "a.css", content: red) == nil)

        // Adding resources leaves the source complete and loadable.
        #expect(lib.isComplete(id))
        #expect(lib.localDecision(id, now: now) == .loadLocal)
    }

    // MARK: Ids that leave the root

    @Test("An empty id names the root itself")
    func emptyId() throws {
        let l = lib.layout
        // The URL's text is not pinned: it differs from the root's by a
        // slash. The item it names is the root.
        #expect(l.folder(for: "").standardizedFileURL.path == l.root.standardizedFileURL.path)
        #expect(lib.exists(l.folder(for: "")))
        #expect(lib.relative(l.folder(for: "")) == "/Library/Sources")
        #expect(lib.relative(l.manifestFile(for: "")) == "/Library/Sources/manifest.json")
        #expect(lib.relative(l.mainFile(for: "", fileName: "main.bin")) == "/Library/Sources/main.bin")
        #expect(lib.relative(l.resourceFolder(for: "", named: "css")) == "/Library/Sources/css")
        #expect(lib.relative(l.stagingFolder(for: "")) == "/Library/Sources/.downloading")

        // The root exists and holds no manifest, so to the remote-add pass
        // an empty id looks like an incomplete folder: in progress while
        // the root was touched recently, leftovers to clear once it was not.
        try lib.importSource("real")
        try lib.setModified(now, of: l.root)
        #expect(lib.localDecision("", now: now) == .skip)
        try lib.setModified(now.addingTimeInterval(-601), of: l.root)
        #expect(lib.isAbandoned("", now: now))
        #expect(lib.localDecision("", now: now) == .clearLeftoversThenConsiderFetch)
        // (Not acted on here: clearing would remove every source.)
        #expect(lib.isComplete("real"))
    }

    @Test("An id of '..' names the folder above the root")
    func parentId() throws {
        let l = lib.layout
        #expect(l.folder(for: "..").absoluteString.hasSuffix("/Library/Sources/../"))
        #expect(l.folder(for: "..").path.hasSuffix("/Library/Sources/.."))
        #expect(lib.relative(l.folder(for: "..")) == "/Library")
        #expect(lib.relative(l.manifestFile(for: "..")) == "/Library/manifest.json")
        #expect(lib.relative(l.mainFile(for: "..", fileName: "main.bin")) == "/Library/main.bin")
        #expect(lib.relative(l.resourceFolder(for: "..", named: "css")) == "/Library/css")
        // Staged, it is the root again.
        #expect(lib.relative(l.stagingFolder(for: "..")) == "/Library/Sources")
        #expect(lib.relative(l.folder(for: "../..")) == "")
        #expect(lib.relative(l.folder(for: "../../elsewhere")) == "/elsewhere")

        // The folder above exists without a manifest: once old, the
        // remote-add pass would call it leftovers.
        let above = l.folder(for: "..")
        #expect(lib.exists(above))
        try lib.setModified(now.addingTimeInterval(-601), of: above)
        #expect(lib.localDecision("..", now: now) == .clearLeftoversThenConsiderFetch)

        // A manifest and main file placed above the root make ".." complete.
        try lib.write("main", to: l.mainFile(for: "..", fileName: "main.bin"))
        try lib.saveManifest(LifecycleManifest(mainFileName: "main.bin"), id: "..")
        #expect(lib.exists(lib.base.appendingPathComponent("Library/manifest.json")))
        #expect(lib.isComplete(".."))
        #expect(lib.localDecision("..", now: now) == .loadLocal)
        // It is not a source to the scan: the root's listing never has "..".
        #expect(!lib.hasAnySource)
    }

    @Test("An id with a slash names a folder two levels down")
    func nestedId() throws {
        let l = lib.layout
        #expect(lib.relative(l.folder(for: "a/b")) == "/Library/Sources/a/b")
        #expect(l.folder(for: "a/b").absoluteString.hasSuffix("/Library/Sources/a/b/"))
        #expect(lib.relative(l.manifestFile(for: "a/b")) == "/Library/Sources/a/b/manifest.json")
        #expect(lib.relative(l.stagingFolder(for: "a/b")) == "/Library/Sources/.downloading/a/b")
        // A leading slash does not make the id absolute.
        #expect(lib.relative(l.folder(for: "/abs")) == "/Library/Sources/abs")

        try lib.importSource("a/b")
        #expect(lib.isComplete("a/b"))
        #expect(lib.localDecision("a/b", now: now) == .loadLocal)
        // The scan lists "a", which has no manifest of its own.
        #expect(lib.rootEntries == ["a"])
        #expect(!lib.hasAnySource)

        // A fetch of such an id cannot be published with one rename unless
        // the folder for the first level exists.
        try lib.stageFetch("x/y")
        #expect(throws: (any Error).self) {
            try self.lib.publishFetch("x/y")
        }
        #expect(lib.exists(l.stagingFolder(for: "x/y")))
        #expect(!lib.exists(l.folder(for: "x")))
    }
}
