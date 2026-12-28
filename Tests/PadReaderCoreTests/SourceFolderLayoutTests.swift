import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Oracle

/// The app's resource folder names (Constants.swift, lines 42-49).
private enum LayoutReferenceResourceDirectory {
    static let mdd = "mdd"
    static let css = "css"
    static let js = "js"
    static let fonts = "fonts"
    static let all = [mdd, css, js, fonts]
}

/// Faithful transcription of every URL-building function of the app's
/// storage service (DictionaryStorageService.swift), over a root that the
/// test supplies instead of the App Group container. Function names, URL
/// calls and arguments are the originals'; the line numbers are the
/// originals' too.
private struct LayoutReferenceStorage {
    typealias AppIdentifiers = LayoutReferenceNamespace

    let rootDirectoryURL: URL

    /// Stands for `loadDictManifest(id:)?.mdx.fileName` (line 306).
    var manifestMainFileName: (String) -> String? = { _ in nil }

    /// Lines 275-284: the root is the container URL plus this component.
    static func rootDirectoryURL(groupURL: URL) -> URL {
        groupURL.appendingPathComponent("Library/Dictionaries", isDirectory: true)       // 281
    }

    func dictionaryDirectoryURL(id: String) -> URL {                                     // 294
        rootDirectoryURL.appendingPathComponent(id, isDirectory: true)                   // 295
    }

    func dictManifestURL(id: String) -> URL {                                            // 299
        dictionaryDirectoryURL(id: id).appendingPathComponent("manifest.json")           // 300
    }

    func mdxURL(id: String) -> URL? {                                                    // 304
        if let fileName = manifestMainFileName(id) {                                     // 306
            return dictionaryDirectoryURL(id: id).appendingPathComponent(fileName)       // 307
        } else {
            return nil                                                                   // 309
        }
    }

    func mdxURL(id: String, fileName: String) -> URL {                                   // 314
        dictionaryDirectoryURL(id: id).appendingPathComponent(fileName)                  // 315
    }

    func mddDirectoryURL(id: String) -> URL {                                            // 319
        dictionaryDirectoryURL(id: id).appendingPathComponent(AppIdentifiers.ResourceDirectory.mdd, isDirectory: true)
    }

    func cssDirectoryURL(id: String) -> URL {                                            // 324
        dictionaryDirectoryURL(id: id).appendingPathComponent(AppIdentifiers.ResourceDirectory.css, isDirectory: true)
    }

    func jsDirectoryURL(id: String) -> URL {                                             // 329
        dictionaryDirectoryURL(id: id).appendingPathComponent(AppIdentifiers.ResourceDirectory.js, isDirectory: true)
    }

    func fontsDirectoryURL(id: String) -> URL {                                          // 334
        dictionaryDirectoryURL(id: id).appendingPathComponent(AppIdentifiers.ResourceDirectory.fonts, isDirectory: true)
    }

    func downloadStagingDirectoryURL(id: String) -> URL {                                // 634
        rootDirectoryURL.appendingPathComponent(".downloading", isDirectory: true)       // 635
            .appendingPathComponent(id, isDirectory: true)                               // 636
    }

    /// The URL that `sweepDownloadStaging()` builds and removes (line 641).
    func sweepDownloadStagingURL() -> URL {
        rootDirectoryURL.appendingPathComponent(".downloading", isDirectory: true)       // 641
    }
}

/// Lets the transcription keep the original spelling
/// `AppIdentifiers.ResourceDirectory.css`.
private enum LayoutReferenceNamespace {
    typealias ResourceDirectory = LayoutReferenceResourceDirectory
}

// MARK: - Fixtures

/// What the app can observe about a URL it was handed.
private struct LayoutSnapshot: Equatable, CustomStringConvertible {
    let absoluteString: String
    let path: String
    let hasDirectoryPath: Bool

    init(_ url: URL) {
        absoluteString = url.absoluteString
        path = url.path
        hasDirectoryPath = url.hasDirectoryPath
    }

    var description: String { "\(absoluteString) | \(path) | dir=\(hasDirectoryPath)" }
}

/// One URL-building function, as the original and as the framework spell it.
private enum LayoutKind: CaseIterable {
    case folder, manifest, mainFile
    case resourceMdd, resourceCss, resourceJs, resourceFonts
    case stagingRoot, stagingFolder

    func reference(_ storage: LayoutReferenceStorage, id: String, fileName: String) -> URL {
        switch self {
        case .folder: return storage.dictionaryDirectoryURL(id: id)
        case .manifest: return storage.dictManifestURL(id: id)
        case .mainFile: return storage.mdxURL(id: id, fileName: fileName)
        case .resourceMdd: return storage.mddDirectoryURL(id: id)
        case .resourceCss: return storage.cssDirectoryURL(id: id)
        case .resourceJs: return storage.jsDirectoryURL(id: id)
        case .resourceFonts: return storage.fontsDirectoryURL(id: id)
        case .stagingRoot: return storage.sweepDownloadStagingURL()
        case .stagingFolder: return storage.downloadStagingDirectoryURL(id: id)
        }
    }

    func framework(_ layout: SourceFolderLayout, id: String, fileName: String) -> URL {
        switch self {
        case .folder: return layout.folder(for: id)
        case .manifest: return layout.manifestFile(for: id)
        case .mainFile: return layout.mainFile(for: id, fileName: fileName)
        case .resourceMdd: return layout.resourceFolder(for: id, named: LayoutReferenceResourceDirectory.mdd)
        case .resourceCss: return layout.resourceFolder(for: id, named: LayoutReferenceResourceDirectory.css)
        case .resourceJs: return layout.resourceFolder(for: id, named: LayoutReferenceResourceDirectory.js)
        case .resourceFonts: return layout.resourceFolder(for: id, named: LayoutReferenceResourceDirectory.fonts)
        case .stagingRoot: return layout.stagingRoot
        case .stagingFolder: return layout.stagingFolder(for: id)
        }
    }
}

/// What is on disk at the path of the URL under comparison.
private enum LayoutDiskState: CaseIterable {
    case nothing, directory, file
}

/// A private folder under the temporary directory, removed by `remove()`.
/// The root sits two levels down so that an id such as `../..` still points
/// inside the sandbox.
private struct LayoutSandbox {
    let base: URL
    let root: URL

    init() {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SourceFolderLayoutTests-\(UUID().uuidString)", isDirectory: true)
        root = LayoutReferenceStorage.rootDirectoryURL(groupURL: base)
    }

    var reference: LayoutReferenceStorage { LayoutReferenceStorage(rootDirectoryURL: root) }

    var layout: SourceFolderLayout {
        SourceFolderLayout(root: root, manifestFileName: "manifest.json", stagingFolderName: ".downloading")
    }

    /// Puts `state` at `path`. Returns `false` when the disk could not be
    /// brought into that state (e.g. a file where a folder already is).
    func establish(_ state: LayoutDiskState, atPath path: String) -> Bool {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        switch state {
        case .nothing:
            return !fm.fileExists(atPath: path)
        case .directory:
            try? fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            return fm.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        case .file:
            let parent = (path as NSString).deletingLastPathComponent
            try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
            guard !fm.fileExists(atPath: path) else { return false }
            guard fm.createFile(atPath: path, contents: Data([0x2A])) else { return false }
            return fm.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: base)
    }
}

/// Small deterministic generator (64-bit linear congruential, constant seed).
private struct LayoutLCG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[Int(next() % UInt64(values.count))]
    }

    /// A name of 0-6 pieces drawn from `LayoutNames.pieces`.
    mutating func name() -> String {
        let count = Int(next() % 7)
        var result = ""
        for _ in 0..<count { result += pick(LayoutNames.pieces) }
        return result
    }
}

private enum LayoutNames {

    /// Ids as the app uses them (64 hex digits) and ids it never should see.
    static let ids = [
        "0f3a9c1e5b7d2468ace013579bdf02468ace13579bdf0123456789abcdef0123",
        "abc",
        "with space", " leading", "trailing ", "two  spaces",
        "é", "e\u{301}", "字典", "🙂", "Ελληνικά", "한국어",
        ".hidden", "trailing.", ".both.", "...", "a.b.c",
        "a/b", "a/", "/a", "a//b", "//", "/",
        "50%", "%20", "%2F", "%", "100%25", "a%zz",
        "a#b", "a?b", "a:b", "a;b=c", "a&b", "~", "a\\b", "[x]",
        "", ".", "..", "../x", "../..", "./x",
        ".downloading", "manifest.json",
    ]

    /// File names as a manifest may record them.
    static let fileNames = [
        "Main.dat",
        "My Source (2nd ed.).dat",
        "Ελληνικά–English.dat", "e\u{301}cole.dat", "字典.dat",
        ".dotfile", "trailing.", "no-extension",
        "sub/inner.dat", "inner/", "/rooted.dat",
        "100%.dat", "a%20b.dat", "a#b?.dat",
        "", ".", "..",
        "manifest.json",
    ]

    /// Building blocks for random names.
    static let pieces = [
        "a", "B", "7", "-", "_", " ", ".", "..", "/", "//",
        "%", "%20", "%2F", "%25", "#", "?", ":", "~", "+", "&",
        "é", "e\u{301}", "字", "🙂", "ß", "İ",
        ".dat", ".json", "manifest", "css",
    ]
}

// MARK: - Tests

@Suite
struct SourceFolderLayoutTests {

    /// Compares one function with its original, with `state` on disk at the
    /// path of the URL the original builds. Returns whether the disk state
    /// could be established.
    private static func compare(
        _ kind: LayoutKind, id: String, fileName: String, state: LayoutDiskState
    ) -> Bool {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }

        // Where the URL points, computed before anything is on disk.
        let target = kind.reference(sandbox.reference, id: id, fileName: fileName).path
        let established = sandbox.establish(state, atPath: target)

        let expected = LayoutSnapshot(kind.reference(sandbox.reference, id: id, fileName: fileName))
        let actual = LayoutSnapshot(kind.framework(sandbox.layout, id: id, fileName: fileName))
        #expect(actual == expected,
                "\(kind) id=[\(id)] fileName=[\(fileName)] state=\(state) established=\(established)")
        return established
    }

    // MARK: fixed cases

    @Test("An ordinary id gives the documented layout")
    func ordinaryLayout() {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        let layout = sandbox.layout
        let rootString = sandbox.root.absoluteString
        let rootPath = sandbox.root.path
        #expect(rootString.hasSuffix("/Library/Dictionaries/"))

        #expect(layout.folder(for: "abc").absoluteString == rootString + "abc/")
        #expect(layout.folder(for: "abc").path == rootPath + "/abc")
        #expect(layout.manifestFile(for: "abc").absoluteString == rootString + "abc/manifest.json")
        #expect(layout.mainFile(for: "abc", fileName: "Main.dat").absoluteString == rootString + "abc/Main.dat")
        #expect(layout.resourceFolder(for: "abc", named: "css").absoluteString == rootString + "abc/css/")
        #expect(layout.stagingRoot.absoluteString == rootString + ".downloading/")
        #expect(layout.stagingFolder(for: "abc").absoluteString == rootString + ".downloading/abc/")
        #expect(layout.stagingFolder(for: "abc").path == rootPath + "/.downloading/abc")
    }

    @Test("Folder URLs end in a slash whatever is on disk; file URLs do not while nothing is there")
    func directoryFlags() {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        let layout = sandbox.layout

        #expect(layout.folder(for: "abc").hasDirectoryPath)
        #expect(layout.resourceFolder(for: "abc", named: "fonts").hasDirectoryPath)
        #expect(layout.stagingRoot.hasDirectoryPath)
        #expect(layout.stagingFolder(for: "abc").hasDirectoryPath)
        #expect(!layout.manifestFile(for: "abc").hasDirectoryPath)
        #expect(!layout.mainFile(for: "abc", fileName: "Main.dat").hasDirectoryPath)

        // A real file where a file is expected changes nothing.
        let created = sandbox.establish(.file, atPath: layout.manifestFile(for: "abc").path)
        #expect(created)
        #expect(!layout.manifestFile(for: "abc").hasDirectoryPath)
        #expect(layout.folder(for: "abc").hasDirectoryPath)

        // A regular file where a folder is expected does not change the
        // folder URL either: the flag decides, not the disk.
        let blocked = sandbox.establish(.file, atPath: layout.folder(for: "plain").path)
        #expect(blocked)
        #expect(layout.folder(for: "plain").hasDirectoryPath)
        #expect(layout.folder(for: "plain").absoluteString.hasSuffix("/plain/"))
    }

    @Test("A file URL's path does not depend on what is on disk")
    func filePathIsStable() {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        let layout = sandbox.layout

        let before = layout.mainFile(for: "abc", fileName: "Main.dat").path
        let made = sandbox.establish(.directory, atPath: before)
        #expect(made)
        let after = layout.mainFile(for: "abc", fileName: "Main.dat")
        #expect(after.path == before)
        // Whether the string form gains a slash here is Foundation's
        // decision; the framework must only agree with the original.
        let original = sandbox.reference.mdxURL(id: "abc", fileName: "Main.dat")
        #expect(after.absoluteString == original.absoluteString)
        #expect(after.hasDirectoryPath == original.hasDirectoryPath)
    }

    @Test("Spaces, percent signs and non-ASCII letters are escaped in the string form and kept in the path")
    func escaping() {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        let layout = sandbox.layout
        let rootString = sandbox.root.absoluteString
        let rootPath = sandbox.root.path

        #expect(layout.folder(for: "a b").absoluteString == rootString + "a%20b/")
        #expect(layout.folder(for: "a b").path == rootPath + "/a b")
        #expect(layout.folder(for: "50%").absoluteString == rootString + "50%25/")
        #expect(layout.folder(for: "50%").path == rootPath + "/50%")
        #expect(layout.folder(for: "%20").absoluteString == rootString + "%2520/")
        #expect(layout.folder(for: "%20").path == rootPath + "/%20")
        #expect(layout.folder(for: "a#b").absoluteString == rootString + "a%23b/")
        #expect(layout.mainFile(for: "abc", fileName: "a b%.dat").absoluteString == rootString + "abc/a%20b%25.dat")
        #expect(layout.mainFile(for: "abc", fileName: "字.dat").path == rootPath + "/abc/字.dat")
    }

    @Test("A slash in an id or name adds path levels; dot names are kept as written")
    func slashesAndDots() {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        let layout = sandbox.layout
        let rootString = sandbox.root.absoluteString

        #expect(layout.folder(for: "a/b").absoluteString == rootString + "a/b/")
        #expect(layout.manifestFile(for: "a/b").absoluteString == rootString + "a/b/manifest.json")
        #expect(layout.mainFile(for: "abc", fileName: "sub/inner.dat").absoluteString
                == rootString + "abc/sub/inner.dat")
        #expect(layout.folder(for: ".hidden").absoluteString == rootString + ".hidden/")
        #expect(layout.folder(for: "trailing.").absoluteString == rootString + "trailing./")
        #expect(layout.folder(for: "..").absoluteString == rootString + "../")
        #expect(layout.stagingFolder(for: "a/b").absoluteString == rootString + ".downloading/a/b/")
    }

    @Test("The manifest and staging names are the ones given at init")
    func configuredNames() {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        let root = sandbox.root

        for (manifestName, stagingName) in [
            ("manifest.json", ".downloading"), ("contents.plist", ".incoming"),
            ("a b.json", "50% done"), ("字.json", ".é"), ("deep/manifest.json", "x/y"),
        ] {
            let layout = SourceFolderLayout(
                root: root, manifestFileName: manifestName, stagingFolderName: stagingName
            )
            #expect(layout.root == root)
            #expect(layout.manifestFileName == manifestName)
            #expect(layout.stagingFolderName == stagingName)
            for id in ["abc", "a b", "a/b", "é"] {
                let manifest = root.appendingPathComponent(id, isDirectory: true)
                    .appendingPathComponent(manifestName)
                let stagingRoot = root.appendingPathComponent(stagingName, isDirectory: true)
                let staging = stagingRoot.appendingPathComponent(id, isDirectory: true)
                #expect(LayoutSnapshot(layout.manifestFile(for: id)) == LayoutSnapshot(manifest))
                #expect(LayoutSnapshot(layout.stagingRoot) == LayoutSnapshot(stagingRoot))
                #expect(LayoutSnapshot(layout.stagingFolder(for: id)) == LayoutSnapshot(staging))
            }
        }
    }

    @Test("The root is used as given, with or without a trailing slash")
    func rootAsGiven() {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        let withSlash = sandbox.root
        let withoutSlash = URL(fileURLWithPath: sandbox.root.path, isDirectory: false)
        #expect(withSlash.hasDirectoryPath)
        #expect(!withoutSlash.hasDirectoryPath)

        for root in [withSlash, withoutSlash] {
            let reference = LayoutReferenceStorage(rootDirectoryURL: root)
            let layout = SourceFolderLayout(
                root: root, manifestFileName: "manifest.json", stagingFolderName: ".downloading"
            )
            for kind in LayoutKind.allCases {
                let expected = LayoutSnapshot(kind.reference(reference, id: "abc", fileName: "Main.dat"))
                let actual = LayoutSnapshot(kind.framework(layout, id: "abc", fileName: "Main.dat"))
                #expect(actual == expected, "\(kind) root=\(root.absoluteString)")
            }
        }
    }

    @Test("The original's manifest-driven main file is the main file for the recorded name")
    func manifestDrivenMainFile() {
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        var reference = sandbox.reference
        #expect(reference.mdxURL(id: "abc") == nil)

        for fileName in LayoutNames.fileNames {
            reference.manifestMainFileName = { _ in fileName }
            let original = reference.mdxURL(id: "abc")
            let actual = sandbox.layout.mainFile(for: "abc", fileName: fileName)
            #expect(original.map(LayoutSnapshot.init) == LayoutSnapshot(actual), "fileName=[\(fileName)]")
        }
    }

    // MARK: differential

    @Test("Differential: every function, every listed id, nothing / a folder / a file on disk")
    func differentialIds() {
        var checked = 0
        var established: [LayoutDiskState: Int] = [:]
        for id in LayoutNames.ids {
            for kind in LayoutKind.allCases {
                for state in LayoutDiskState.allCases {
                    let ok = Self.compare(kind, id: id, fileName: "Main.dat", state: state)
                    checked += 1
                    if ok { established[state, default: 0] += 1 }
                }
            }
        }
        let perState = LayoutNames.ids.count * LayoutKind.allCases.count
        #expect(checked == perState * LayoutDiskState.allCases.count)
        // Nothing is ever there beforehand, and a folder can always be made.
        #expect(established[.nothing] == perState)
        #expect(established[.directory] == perState)
        // A file cannot be made where the path is the root or above it.
        #expect((established[.file] ?? 0) > perState * 3 / 4)
    }

    @Test("Differential: the main file for every listed file name, in ordinary and awkward folders")
    func differentialFileNames() {
        var established: [LayoutDiskState: Int] = [:]
        let ids = ["abc", "with space", "é", "a/b", ".both.", "50%"]
        for id in ids {
            for fileName in LayoutNames.fileNames {
                for state in LayoutDiskState.allCases {
                    let ok = Self.compare(.mainFile, id: id, fileName: fileName, state: state)
                    if ok { established[state, default: 0] += 1 }
                }
            }
        }
        let perState = ids.count * LayoutNames.fileNames.count
        #expect(established[.nothing] == perState)
        #expect(established[.directory] == perState)
        #expect((established[.file] ?? 0) > perState * 3 / 4)
    }

    @Test("Differential: seeded random ids and file names")
    func differentialRandom() {
        var rng = LayoutLCG(state: 0x50AD_F01D_E21A_7007)
        var established: [LayoutDiskState: Int] = [:]
        var checked = 0
        for _ in 0..<400 {
            let id = rng.name()
            let fileName = rng.name()
            let kind = rng.pick(LayoutKind.allCases)
            for state in LayoutDiskState.allCases {
                let ok = Self.compare(kind, id: id, fileName: fileName, state: state)
                checked += 1
                if ok { established[state, default: 0] += 1 }
            }
        }
        #expect(checked == 1200)
        #expect(established[.nothing] == 400)
        #expect(established[.directory] == 400)
        #expect((established[.file] ?? 0) > 200)
    }

    @Test("Differential: the comparison would notice a missing or an extra folder flag")
    func differentialIsSensitive() {
        // The two URL forms differ observably, so a function that used the
        // wrong one could not pass the comparisons above.
        let sandbox = LayoutSandbox()
        defer { sandbox.remove() }
        let flagged = LayoutSnapshot(sandbox.root.appendingPathComponent("abc", isDirectory: true))
        let unflagged = LayoutSnapshot(sandbox.root.appendingPathComponent("abc"))
        #expect(flagged != unflagged)
        #expect(flagged.path == unflagged.path)

        // And the flag-less form really is answered from the disk, which is
        // why every comparison is made in more than one disk state.
        let made = sandbox.establish(.directory, atPath: unflagged.path)
        #expect(made)
        let onDisk = LayoutSnapshot(sandbox.root.appendingPathComponent("abc"))
        #expect(onDisk.path == unflagged.path)
        #expect(onDisk != unflagged)
        #expect(onDisk == flagged)
    }
}
