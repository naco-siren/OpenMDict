import Testing
import Foundation
@testable import PadReaderCore

// MARK: - The original, transcribed

/// The members of the first app's storage service that replace a main file
/// in place, copied line for line. Two things differ, neither in the logic:
/// the statics are not `private nonisolated` (the test target has no
/// default isolation to opt out of), and the recovery loop takes the
/// library root, the layout and its log as parameters instead of reading
/// them from the service.
private enum FileRepReference {

    static func stagedURL(for mdxURL: URL) -> URL {
        mdxURL.deletingLastPathComponent().appendingPathComponent(".\(mdxURL.lastPathComponent).updating")
    }

    static func previousURL(for mdxURL: URL) -> URL {
        mdxURL.deletingLastPathComponent().appendingPathComponent(".\(mdxURL.lastPathComponent).previous")
    }

    /// Copy `source` next to `mdxURL` under a temporary name.
    static func stageReplacement(for mdxURL: URL, from source: URL) async throws -> URL {
        let staged = stagedURL(for: mdxURL)
        try await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: staged)
            do {
                try FileManager.default.copyItem(at: source, to: staged)
            } catch {
                // e.g. disk full: do not leave a partial copy behind
                try? FileManager.default.removeItem(at: staged)
                throw error
            }
        }.value
        return staged
    }

    /// Swap the staged file in; the old one is kept as ".previous".
    static func swapInReplacement(_ staged: URL, for mdxURL: URL) async throws {
        let previous = previousURL(for: mdxURL)
        try await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: previous)
            guard rename(mdxURL.path, previous.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard rename(staged.path, mdxURL.path) == 0 else {
                let code = POSIXErrorCode(rawValue: errno) ?? .EIO
                _ = rename(previous.path, mdxURL.path)
                throw POSIXError(code)
            }
        }.value
    }

    /// Put the ".previous" file back (the replacement did not open).
    static func restoreReplaced(_ mdxURL: URL) async {
        let previous = previousURL(for: mdxURL)
        await Task.detached(priority: .userInitiated) {
            if FileManager.default.fileExists(atPath: previous.path) {
                _ = rename(previous.path, mdxURL.path)
            }
        }.value
    }

    /// Remove the ".previous" file (the replacement opened).
    static func discardReplaced(_ mdxURL: URL) async {
        let previous = previousURL(for: mdxURL)
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: previous)
        }.value
    }

    static func recoverInterruptedMDXReplacements(
        rootDirectoryURL: URL, layout: SourceFolderLayout, debugLog: (String) -> Void
    ) {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: rootDirectoryURL.path) else { return }
        for folder in folders where !folder.hasPrefix(".") {
            let dir = layout.folder(for: folder)
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            for name in names where name.hasPrefix(".") {
                let url = dir.appendingPathComponent(name)
                if name.hasSuffix(".updating") {
                    try? fm.removeItem(at: url)
                    debugLog("🧹 Removed an interrupted preset update's staged file in \(folder.prefix(16))")
                } else if name.hasSuffix(".previous") {
                    let original = String(name.dropFirst().dropLast(".previous".count))
                    let mdx = dir.appendingPathComponent(original)
                    if fm.fileExists(atPath: mdx.path) {
                        try? fm.removeItem(at: url)
                    } else {
                        _ = rename(url.path, mdx.path)
                        debugLog("🧹 Restored \(original) after an interrupted preset update in \(folder.prefix(16))")
                    }
                }
            }
        }
    }

    /// What the loop above decides for one name, with the file-system calls
    /// taken out: the same `where` clause, the same two tests in the same
    /// order, the same cut.
    static func classify(_ name: String) -> String {
        for name in [name] where name.hasPrefix(".") {
            if name.hasSuffix(".updating") {
                return "staged"
            } else if name.hasSuffix(".previous") {
                let original = String(name.dropFirst().dropLast(".previous".count))
                return "previous of <\(original)>"
            }
        }
        return "nothing"
    }
}

// MARK: - The same loop on top of the framework

/// The recovery loop written the way the wiring notes for the first app
/// give it: the walk and every file-system call stay where they were, only
/// the reading of the name is asked of `FileReplacement`.
private func fileRepWiredRecover(
    rootDirectoryURL: URL, layout: SourceFolderLayout, debugLog: (String) -> Void
) {
    let fm = FileManager.default
    guard let folders = try? fm.contentsOfDirectory(atPath: rootDirectoryURL.path) else { return }
    for folder in folders where !folder.hasPrefix(".") {
        let dir = layout.folder(for: folder)
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
        for name in names where name.hasPrefix(".") {
            let url = dir.appendingPathComponent(name)
            switch FileReplacement.leftover(named: name) {
            case .notALeftover:
                break
            case .staged:
                try? fm.removeItem(at: url)
                debugLog("🧹 Removed an interrupted preset update's staged file in \(folder.prefix(16))")
            case .previous(let original):
                let mdx = dir.appendingPathComponent(original)
                if fm.fileExists(atPath: mdx.path) {
                    try? fm.removeItem(at: url)
                } else {
                    _ = rename(url.path, mdx.path)
                    debugLog("🧹 Restored \(original) after an interrupted preset update in \(folder.prefix(16))")
                }
            }
        }
    }
}

// MARK: - Fixtures

private func fileRepDescribe(_ leftover: FileReplacement.Leftover) -> String {
    switch leftover {
    case .notALeftover: return "nothing"
    case .staged: return "staged"
    case .previous(let originalName): return "previous of <\(originalName)>"
    }
}

/// An error reduced to something that can be compared across two folders.
private func fileRepErrorKey(_ error: any Error) -> String {
    let ns = error as NSError
    return "\(ns.domain) \(ns.code)"
}

private func fileRepPlant(_ text: String, at url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: url)
    let created = FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8))
    #expect(created, "could not plant \(url.path)")
}

private func fileRepPlantFolder(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
}

/// Everything under `root`, by relative path: folders end in "/", files
/// carry their bytes.
private func fileRepTree(_ root: URL) -> [String] {
    let fm = FileManager.default
    guard let paths = try? fm.subpathsOfDirectory(atPath: root.path) else { return ["<no folder>"] }
    return paths.sorted().map { path in
        let full = root.path + "/" + path
        var isDirectory: ObjCBool = false
        _ = fm.fileExists(atPath: full, isDirectory: &isDirectory)
        if isDirectory.boolValue { return path + "/" }
        return path + " = " + (fm.contents(atPath: full).map { String(decoding: $0, as: UTF8.self) } ?? "<unreadable>")
    }
}

/// SplitMix64: the same seed always gives the same sequence.
private struct FileRepRandom {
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
}

/// One call of the replacement, made on the file `Book.bin` of a folder.
private enum FileRepStep: CustomStringConvertible {
    /// Stage `incoming/<name>` of the same folder.
    case stage(String)
    case swap
    case restore
    case discard

    var description: String {
        switch self {
        case .stage(let name): return "stage(\(name))"
        case .swap: return "swap"
        case .restore: return "restore"
        case .discard: return "discard"
        }
    }
}

/// Makes the call with the original (`reference`) or with the framework
/// and says what came back. A returned URL is given relative to `folder`.
private func fileRepRun(_ step: FileRepStep, in folder: URL, reference: Bool, fileName: String = "Book.bin") async -> String {
    let file = folder.appendingPathComponent(fileName)
    do {
        switch step {
        case .stage(let name):
            let source = folder.appendingPathComponent("incoming").appendingPathComponent(name)
            let staged = reference
                ? try await FileRepReference.stageReplacement(for: file, from: source)
                : try await FileReplacement.stage(source, for: file)
            return "staged at " + staged.path.replacingOccurrences(of: folder.path + "/", with: "")
        case .swap:
            if reference {
                try await FileRepReference.swapInReplacement(FileRepReference.stagedURL(for: file), for: file)
            } else {
                try await FileReplacement.swapIn(FileReplacement.stagedURL(for: file), for: file)
            }
        case .restore:
            if reference {
                await FileRepReference.restoreReplaced(file)
            } else {
                await FileReplacement.restore(file)
            }
        case .discard:
            if reference {
                await FileRepReference.discardReplaced(file)
            } else {
                await FileReplacement.discardPrevious(for: file)
            }
        }
        return "ok"
    } catch {
        return "threw " + fileRepErrorKey(error)
    }
}

// MARK: - Tests

@Suite("File replacement")
final class FileReplacementTests {

    private let base: URL

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileReplacementTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    /// Two folders with the same content, one for the original and one for
    /// the framework.
    private func sides(_ name: String, plant: (URL) throws -> Void) throws -> (reference: URL, framework: URL) {
        let reference = base.appendingPathComponent(name).appendingPathComponent("reference", isDirectory: true)
        let framework = base.appendingPathComponent(name).appendingPathComponent("framework", isDirectory: true)
        for folder in [reference, framework] {
            try fileRepPlantFolder(folder)
            try plant(folder)
        }
        #expect(fileRepTree(reference) == fileRepTree(framework))
        return (reference, framework)
    }

    /// Makes each call on both sides and checks, after every one, that the
    /// two answered the same and left the same files. Returns what the
    /// framework answered, and its tree after each step.
    private func walk(
        _ steps: [FileRepStep], _ pair: (reference: URL, framework: URL), fileName: String = "Book.bin"
    ) async -> (answers: [String], trees: [[String]]) {
        var answers: [String] = []
        var trees: [[String]] = []
        for (index, step) in steps.enumerated() {
            let fromReference = await fileRepRun(step, in: pair.reference, reference: true, fileName: fileName)
            let fromFramework = await fileRepRun(step, in: pair.framework, reference: false, fileName: fileName)
            #expect(fromReference == fromFramework, "step \(index) \(step)")
            let referenceTree = fileRepTree(pair.reference)
            let frameworkTree = fileRepTree(pair.framework)
            #expect(referenceTree == frameworkTree, "step \(index) \(step)")
            answers.append(fromFramework)
            trees.append(frameworkTree)
        }
        return (answers, trees)
    }

    // MARK: Names

    @Test("The staged and previous names are built exactly as the original builds them")
    func names() throws {
        let realFile = base.appendingPathComponent("names/Real.bin")
        try fileRepPlant("x", at: realFile)
        let realFolder = base.appendingPathComponent("names/Folder.bin", isDirectory: true)
        try fileRepPlantFolder(realFolder)
        try fileRepPlantFolder(base.appendingPathComponent("names/.Folder.bin.updating", isDirectory: true))

        var urls: [URL] = [
            URL(fileURLWithPath: "/lib/abc/Book.bin"),
            URL(fileURLWithPath: "/lib/abc/Two Words.bin"),
            URL(fileURLWithPath: "/lib/abc/名前 é e\u{301}.bin"),
            URL(fileURLWithPath: "/lib/abc/.hidden"),
            URL(fileURLWithPath: "/lib/abc/no-extension"),
            URL(fileURLWithPath: "/lib/abc/a%20b#c?d.bin"),
            URL(fileURLWithPath: "/lib/abc/trailing/", isDirectory: true),
            URL(fileURLWithPath: "relative/Book.bin"),
            URL(fileURLWithPath: "Book.bin"),
            URL(fileURLWithPath: "/"),
            URL(fileURLWithPath: "/lib/abc/.."),
            realFile,
            realFolder,
            base.appendingPathComponent("names/Folder.bin"),
            base.appendingPathComponent("names/missing.bin"),
        ]
        if let web = URL(string: "https://example.invalid/a/b%20c.bin?q=1#f") { urls.append(web) }

        for url in urls {
            let staged = FileReplacement.stagedURL(for: url)
            let previous = FileReplacement.previousURL(for: url)
            #expect(staged.absoluteString == FileRepReference.stagedURL(for: url).absoluteString, "\(url)")
            #expect(previous.absoluteString == FileRepReference.previousURL(for: url).absoluteString, "\(url)")
            #expect(staged.path == FileRepReference.stagedURL(for: url).path, "\(url)")
            #expect(previous.path == FileRepReference.previousURL(for: url).path, "\(url)")
        }

        let plain = URL(fileURLWithPath: "/lib/abc/Book.bin")
        #expect(FileReplacement.stagedURL(for: plain).path == "/lib/abc/.Book.bin.updating")
        #expect(FileReplacement.previousURL(for: plain).path == "/lib/abc/.Book.bin.previous")
        // The names the two functions give out are read back as what they are.
        #expect(FileReplacement.leftover(named: FileReplacement.stagedURL(for: plain).lastPathComponent) == .staged)
        #expect(FileReplacement.leftover(named: FileReplacement.previousURL(for: plain).lastPathComponent)
                == .previous(originalName: "Book.bin"))
    }

    // MARK: The four calls

    @Test("Stage, swap, discard: the new bytes are in place and nothing else is left")
    func happyPath() async throws {
        let pair = try sides("happy") { folder in
            try fileRepPlant("old bytes", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("new bytes, longer", at: folder.appendingPathComponent("incoming/New.bin"))
            try fileRepPlant("{}", at: folder.appendingPathComponent("manifest.json"))
        }
        let result = await walk([.stage("New.bin"), .swap, .discard], pair)
        #expect(result.answers == ["staged at .Book.bin.updating", "ok", "ok"])
        #expect(result.trees == [
            [".Book.bin.updating = new bytes, longer", "Book.bin = old bytes",
             "incoming/", "incoming/New.bin = new bytes, longer", "manifest.json = {}"],
            [".Book.bin.previous = old bytes", "Book.bin = new bytes, longer",
             "incoming/", "incoming/New.bin = new bytes, longer", "manifest.json = {}"],
            ["Book.bin = new bytes, longer",
             "incoming/", "incoming/New.bin = new bytes, longer", "manifest.json = {}"],
        ])
    }

    @Test("Restore after a swap puts the old bytes back and leaves no previous file")
    func restoreAfterSwap() async throws {
        let pair = try sides("restore") { folder in
            try fileRepPlant("old", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("new", at: folder.appendingPathComponent("incoming/New.bin"))
        }
        let result = await walk([.stage("New.bin"), .swap, .restore, .restore, .discard], pair)
        #expect(result.answers == ["staged at .Book.bin.updating", "ok", "ok", "ok", "ok"])
        let restored = ["Book.bin = old", "incoming/", "incoming/New.bin = new"]
        #expect(result.trees[1] == [".Book.bin.previous = old", "Book.bin = new", "incoming/", "incoming/New.bin = new"])
        // The new file is replaced by the rename, not kept anywhere.
        #expect(result.trees[2] == restored)
        // A second restore, and a discard, find nothing to do.
        #expect(result.trees[3] == restored)
        #expect(result.trees[4] == restored)
    }

    @Test("Restore and discard with no previous file change nothing")
    func restoreAndDiscardWithNothingToDo() async throws {
        let pair = try sides("nothing") { folder in
            try fileRepPlant("old", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("copy", at: folder.appendingPathComponent(".Book.bin.updating"))
        }
        let result = await walk([.restore, .discard], pair)
        #expect(result.answers == ["ok", "ok"])
        let untouched = [".Book.bin.updating = copy", "Book.bin = old"]
        #expect(result.trees == [untouched, untouched])
    }

    @Test("Restore when the file itself is gone brings the previous file back under its name")
    func restoreWithoutTheFile() async throws {
        let pair = try sides("restore-missing") { folder in
            try fileRepPlant("old", at: folder.appendingPathComponent(".Book.bin.previous"))
        }
        let result = await walk([.restore], pair)
        #expect(result.answers == ["ok"])
        #expect(result.trees == [["Book.bin = old"]])
    }

    @Test("Staging replaces a stale staged file, whether that is a file or a folder")
    func stageOverStaleStagedFile() async throws {
        let pair = try sides("stale") { folder in
            try fileRepPlant("old", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("half of an earlier copy", at: folder.appendingPathComponent(".Book.bin.updating"))
            try fileRepPlant("new", at: folder.appendingPathComponent("incoming/New.bin"))
            try fileRepPlant("newer", at: folder.appendingPathComponent("incoming/Newer.bin"))
        }
        let result = await walk([.stage("New.bin"), .stage("Newer.bin")], pair)
        #expect(result.answers == ["staged at .Book.bin.updating", "staged at .Book.bin.updating"])
        #expect(result.trees[0].first == ".Book.bin.updating = new")
        #expect(result.trees[1].first == ".Book.bin.updating = newer")

        let folders = try sides("stale-folder") { folder in
            try fileRepPlant("inner", at: folder.appendingPathComponent(".Book.bin.updating/inner.txt"))
            try fileRepPlant("new", at: folder.appendingPathComponent("incoming/New.bin"))
        }
        let second = await walk([.stage("New.bin")], folders)
        #expect(second.answers == ["staged at .Book.bin.updating"])
        // The file being replaced need not exist for staging.
        #expect(second.trees == [[".Book.bin.updating = new", "incoming/", "incoming/New.bin = new"]])
    }

    @Test("Staging a missing source throws the copy's error and leaves nothing, not even an earlier staged file")
    func stageMissingSource() async throws {
        let pair = try sides("no-source") { folder in
            try fileRepPlant("old", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlantFolder(folder.appendingPathComponent("incoming"))
        }
        let result = await walk([.stage("Absent.bin")], pair)
        #expect(result.answers == ["threw NSCocoaErrorDomain \(CocoaError.fileReadNoSuchFile.rawValue)"])
        #expect(result.trees == [["Book.bin = old", "incoming/"]])

        let withStale = try sides("no-source-stale") { folder in
            try fileRepPlant("old", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("stale", at: folder.appendingPathComponent(".Book.bin.updating"))
            try fileRepPlantFolder(folder.appendingPathComponent("incoming"))
        }
        let second = await walk([.stage("Absent.bin")], withStale)
        #expect(second.answers == ["threw NSCocoaErrorDomain \(CocoaError.fileReadNoSuchFile.rawValue)"])
        #expect(second.trees == [["Book.bin = old", "incoming/"]])
    }

    @Test("A copy that fails half way leaves nothing at the staged name")
    func stageRemovesAPartialCopy() async throws {
        // A folder as the source, with one file in it that cannot be read:
        // the copy creates the staged folder, copies some of it and then
        // throws. Whoever runs as root can read everything, so there the
        // copy would not fail at all.
        guard getuid() != 0 else { return }
        let pair = try sides("partial") { folder in
            try fileRepPlant("old", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("a", at: folder.appendingPathComponent("incoming/Bundle/a-readable"))
            try fileRepPlant("b", at: folder.appendingPathComponent("incoming/Bundle/b-locked"))
            try fileRepPlant("c", at: folder.appendingPathComponent("incoming/Bundle/c-readable"))
        }
        let locked = [pair.reference, pair.framework].map { $0.path + "/incoming/Bundle/b-locked" }
        for path in locked {
            let locking = chmod(path, 0)
            #expect(locking == 0)
        }
        defer { for path in locked { _ = chmod(path, 0o644) } }

        // That such a copy does leave a part behind when nobody cleans up.
        let probe = base.appendingPathComponent("partial/probe")
        let probeError: (any Error)?
        do {
            try FileManager.default.copyItem(at: pair.framework.appendingPathComponent("incoming/Bundle"), to: probe)
            probeError = nil
        } catch {
            probeError = error
        }
        #expect(probeError != nil)
        #expect(FileManager.default.fileExists(atPath: probe.path))

        let reference = await fileRepRun(.stage("Bundle"), in: pair.reference, reference: true)
        let framework = await fileRepRun(.stage("Bundle"), in: pair.framework, reference: false)
        #expect(reference == framework)
        // The copy's own error, passed on as it is.
        #expect(framework == "threw " + fileRepErrorKey(probeError ?? CocoaError(.fileNoSuchFile)))
        for folder in [pair.reference, pair.framework] {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            #expect(names == ["Book.bin", "incoming"])
        }
    }

    @Test("Staging into a folder that does not exist throws and creates nothing")
    func stageIntoMissingFolder() async throws {
        let pair = try sides("no-folder") { folder in
            try fileRepPlant("new", at: folder.appendingPathComponent("incoming/New.bin"))
        }
        let result = await walk([.stage("New.bin")], pair, fileName: "gone/Book.bin")
        // The source is looked for under the same folder, so the helper's
        // source path is the planted one.
        #expect(result.answers.first?.hasPrefix("threw NSCocoaErrorDomain") == true)
        #expect(result.trees == [["incoming/", "incoming/New.bin = new"]])
    }

    @Test("Swap with the file missing throws ENOENT and leaves the staged file; an old previous file is already gone")
    func swapWithMissingTarget() async throws {
        let pair = try sides("no-target") { folder in
            try fileRepPlant("new", at: folder.appendingPathComponent(".Book.bin.updating"))
            try fileRepPlant("older still", at: folder.appendingPathComponent(".Book.bin.previous"))
        }
        let result = await walk([.swap], pair)
        #expect(result.answers == ["threw NSPOSIXErrorDomain \(POSIXErrorCode.ENOENT.rawValue)"])
        #expect(result.trees == [[".Book.bin.updating = new"]])

        // The error is a POSIXError, not just an NSError that looks like one.
        let file = pair.framework.appendingPathComponent("Book.bin")
        var thrown: (any Error)?
        do {
            try await FileReplacement.swapIn(FileReplacement.stagedURL(for: file), for: file)
        } catch {
            thrown = error
        }
        #expect((thrown as? POSIXError)?.code == .ENOENT)
    }

    @Test("Swap with the staged file missing: the first rename is undone, the original is back, ENOENT is thrown")
    func swapWithMissingStagedFile() async throws {
        let pair = try sides("no-staged") { folder in
            try fileRepPlant("old", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("older still", at: folder.appendingPathComponent(".Book.bin.previous"))
        }
        let result = await walk([.swap], pair)
        #expect(result.answers == ["threw NSPOSIXErrorDomain \(POSIXErrorCode.ENOENT.rawValue)"])
        // The stale previous file was removed first; the rollback then
        // moved the original, not the stale file, back.
        #expect(result.trees == [["Book.bin = old"]])
    }

    @Test("Swap reports the code of the rename that failed, not always the same one")
    func swapReportsTheErrnoOfTheFailedRename() async throws {
        // The "folder" of the file is a plain file: the first rename fails
        // with ENOTDIR.
        let notAFolder = try sides("not-a-folder") { folder in
            try fileRepPlant("i am a file", at: folder.appendingPathComponent("plain"))
        }
        let first = await walk([.swap], notAFolder, fileName: "plain/Book.bin")
        #expect(first.answers == ["threw NSPOSIXErrorDomain \(POSIXErrorCode.ENOTDIR.rawValue)"])
        #expect(first.trees == [["plain = i am a file"]])

        // The file is a folder and the staged item a file: the first rename
        // moves the folder away, the second then succeeds.
        let folderAsFile = try sides("folder-as-file") { folder in
            try fileRepPlant("inner", at: folder.appendingPathComponent("Book.bin/inner.txt"))
            try fileRepPlant("new", at: folder.appendingPathComponent(".Book.bin.updating"))
        }
        let second = await walk([.swap, .restore], folderAsFile)
        #expect(second.answers == ["ok", "ok"])
        #expect(second.trees[0] == [".Book.bin.previous/", ".Book.bin.previous/inner.txt = inner", "Book.bin = new"])
        // A folder cannot be renamed over a file: restore ignores that.
        #expect(second.trees[1] == second.trees[0])
    }

    @Test("A reader that opened the old file before the swap still reads the old bytes after it, and after the discard")
    func openHandleKeepsTheOldBytes() async throws {
        let pair = try sides("handle") { folder in
            try fileRepPlant("old bytes, read through an open handle", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("new", at: folder.appendingPathComponent("incoming/New.bin"))
        }
        let file = pair.framework.appendingPathComponent("Book.bin")
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let firstPart = try handle.read(upToCount: 9)

        let result = await walk([.stage("New.bin"), .swap, .discard], pair)
        #expect(result.answers == ["staged at .Book.bin.updating", "ok", "ok"])

        let rest = try handle.readToEnd()
        #expect(firstPart == Data("old bytes".utf8))
        #expect(rest == Data(", read through an open handle".utf8))
        #expect(FileManager.default.contents(atPath: file.path) == Data("new".utf8))
        #expect(result.trees.last == ["Book.bin = new", "incoming/", "incoming/New.bin = new"])
    }

    @Test("A second replacement after a finished one starts clean")
    func twoReplacementsInARow() async throws {
        let pair = try sides("twice") { folder in
            try fileRepPlant("v1", at: folder.appendingPathComponent("Book.bin"))
            try fileRepPlant("v2", at: folder.appendingPathComponent("incoming/V2.bin"))
            try fileRepPlant("v3", at: folder.appendingPathComponent("incoming/V3.bin"))
        }
        // The first one is never discarded: the second swap removes its
        // previous file itself.
        let result = await walk([.stage("V2.bin"), .swap, .stage("V3.bin"), .swap], pair)
        #expect(result.answers == ["staged at .Book.bin.updating", "ok", "staged at .Book.bin.updating", "ok"])
        #expect(result.trees.last?.prefix(2) == [".Book.bin.previous = v2", "Book.bin = v3"])
    }

    // MARK: Reading a name

    /// Every odd case the documentation names, with the answer written out.
    private static let namedCases: [(name: String, expected: FileReplacement.Leftover)] = [
        (".Book.bin.updating", .staged),
        (".Book.bin.previous", .previous(originalName: "Book.bin")),
        ("Book.bin", .notALeftover),
        ("Book.bin.updating", .notALeftover),
        ("Book.bin.previous", .notALeftover),
        (".hidden.json", .notALeftover),
        ("", .notALeftover),
        (".", .notALeftover),
        ("..", .notALeftover),
        (".updating", .staged),
        ("..updating", .staged),
        (".previous", .previous(originalName: "")),
        ("..previous", .previous(originalName: "")),
        ("...previous", .previous(originalName: ".")),
        (".a.previous", .previous(originalName: "a")),
        (".a.updating.previous", .previous(originalName: "a.updating")),
        (".a.previous.updating", .staged),
        (".x.previous.previous", .previous(originalName: "x.previous")),
        (".x.updating.updating", .staged),
        ("..x.previous", .previous(originalName: ".x")),
        (".x.previous ", .notALeftover),
        (".x.PREVIOUS", .notALeftover),
        (".x.Updating", .notALeftover),
        (".xprevious", .notALeftover),
        (".x.previous.bak", .notALeftover),
        (".previousx", .notALeftover),
        (". .previous", .previous(originalName: " ")),
        (".Two Words.bin.previous", .previous(originalName: "Two Words.bin")),
        (".名前.previous", .previous(originalName: "名前")),
        // A combining mark makes the dot, or the last letter, another
        // character.
        (".\u{301}x.previous", .notALeftover),
        (".x.previous\u{301}", .notALeftover),
        (".x.updating\u{301}", .notALeftover),
        (".x\u{301}.previous", .previous(originalName: "x\u{301}")),
        (".x.\u{301}previous", .notALeftover),
    ]

    @Test("Each named odd case is read as documented, and as the original reads it")
    func leftoverNamedCases() {
        for (name, expected) in Self.namedCases {
            let got = FileReplacement.leftover(named: name)
            #expect(got == expected, "\(name.debugDescription)")
            #expect(fileRepDescribe(got) == FileRepReference.classify(name), "\(name.debugDescription)")
        }
    }

    @Test("Generated names are read exactly as the original reads them",
          arguments: [1, 2, 3, 5, 8, 13] as [UInt64])
    func leftoverDifferential(seed: UInt64) {
        let pieces = [
            ".", ".", "..", "a", "x", "Book.bin", ".updating", ".updating", ".previous", ".previous",
            "updating", "previous", "", " ", "\u{301}", "é", "e\u{301}", "/", "x.", ".PREVIOUS", "名",
            "\u{200D}", "\n", ".previou", "s", ".updatin", "g",
        ]
        var rng = FileRepRandom(state: seed)
        var seen: [String: Int] = [:]
        var emptyOriginal = 0
        for _ in 0..<4000 {
            var name = ""
            for _ in 0..<rng.below(6) { name += rng.pick(pieces) }
            let got = FileReplacement.leftover(named: name)
            let expected = FileRepReference.classify(name)
            #expect(fileRepDescribe(got) == expected, "seed \(seed): \(name.debugDescription)")
            switch got {
            case .notALeftover: seen[name.hasPrefix(".") ? "hidden, nothing" : "not hidden", default: 0] += 1
            case .staged: seen["staged", default: 0] += 1
            case .previous(let original):
                seen["previous", default: 0] += 1
                if original.isEmpty { emptyOriginal += 1 }
            }
        }
        // The sequence is only evidence if it reached every answer.
        for key in ["not hidden", "hidden, nothing", "staged", "previous"] {
            #expect((seen[key] ?? 0) > 50, "seed \(seed): \(key) reached \(seen[key] ?? 0) times")
        }
        #expect(emptyOriginal > 0, "seed \(seed): no empty original name")
    }

    // MARK: Recovery

    /// A library as a kill can leave it, with every case the loop tells
    /// apart and a few it must walk past.
    private func plantRecoveryLibrary(_ root: URL) throws {
        func file(_ path: String, _ text: String) throws {
            try fileRepPlant(text, at: URL(fileURLWithPath: root.path + "/" + path))
        }
        func folder(_ path: String) throws {
            try fileRepPlantFolder(URL(fileURLWithPath: root.path + "/" + path, isDirectory: true))
        }
        // Killed while the copy was being staged, before the first rename.
        try file("killed-before-the-swap/Book.bin", "old")
        try file("killed-before-the-swap/.Book.bin.updating", "half of ne")
        try file("killed-before-the-swap/manifest.json", "{}")
        // Killed between the two renames: no file, both hidden ones.
        try file("killed-between-the-renames-long-id/.Book.bin.previous", "old")
        try file("killed-between-the-renames-long-id/.Book.bin.updating", "new")
        try file("killed-between-the-renames-long-id/manifest.json", "{}")
        // Killed after the swap, before the previous file was discarded.
        try file("killed-after-the-swap/Book.bin", "new")
        try file("killed-after-the-swap/.Book.bin.previous", "old")
        // Several files in one folder, in every state at once.
        try file("several/A.bin", "A new")
        try file("several/.A.bin.previous", "A old")
        try file("several/.B.bin.previous", "B old")
        try file("several/C.bin", "C old")
        try file("several/.C.bin.updating", "C half")
        try file("several/D.bin", "D")
        try file("several/.E.bin.previous", "E old")
        try file("several/.E.bin.updating", "E new")
        try file("several/.hash.json", "{\"kept\":true}")
        try file("several/.DS_Store", "kept")
        try file("several/manifest.json", "{}")
        // One level only: hidden names deeper down are not looked at.
        try file("several/res/.Deep.bin.updating", "kept")
        try file("several/res/.Deep.bin.previous", "kept")
        // The odd names.
        try file("odd/.previous", "names the folder itself: removed")
        try file("odd/..previous", "the same: removed")
        try file("odd/.updating", "removed")
        try file("odd/.a.updating.previous", "becomes a.updating")
        try file("odd/.x.previous.previous", "becomes x.previous")
        try file("odd/.y.previous.updating", "removed")
        try file("odd/.z.previous", "z is a folder: removed")
        try file("odd/z/inner.txt", "kept")
        try file("odd/.folder.updating/inner.txt", "a folder with the staged name: removed whole")
        try file("odd/.folder.previous/inner.txt", "a folder with the previous name: renamed")
        try file("odd/.Two Words.bin.previous", "spaces")
        try file("odd/.名前.bin.previous", "not ASCII")
        try file("odd/.q.previous.bak", "kept")
        try file("odd/q.previous", "kept")
        try file("odd/q.updating", "kept")
        // Hidden folders of the library are not entered.
        try file(".staging/abc/.Book.bin.updating", "kept")
        try file(".staging/.Book.bin.previous", "kept")
        try file(".hidden-folder/.Book.bin.previous", "kept")
        try file(".hidden-folder/.Book.bin.updating", "kept")
        // Hidden and plain files directly in the library root.
        try file(".Root.bin.updating", "kept: the root itself is not a source folder")
        try file("a-plain-file", "kept: not a folder, listing it fails")
        try folder("empty")
        try file("nothing-to-do/Book.bin", "kept")
        try file("nothing-to-do/manifest.json", "{}")
    }

    @Test("Recovery: the loop with only the name reading delegated leaves the same tree, byte for byte, as the original loop")
    func recoveryScenario() throws {
        var roots: [URL] = []
        var logs: [[String]] = []
        for side in ["reference", "wired"] {
            let root = base.appendingPathComponent("recovery/\(side)/Library", isDirectory: true)
            try fileRepPlantFolder(root)
            try plantRecoveryLibrary(root)
            roots.append(root)
        }
        let before = fileRepTree(roots[0])
        #expect(before == fileRepTree(roots[1]))

        for (index, root) in roots.enumerated() {
            let layout = SourceFolderLayout(root: root, manifestFileName: "manifest.json", stagingFolderName: ".staging")
            var log: [String] = []
            if index == 0 {
                FileRepReference.recoverInterruptedMDXReplacements(
                    rootDirectoryURL: root, layout: layout, debugLog: { log.append($0) })
            } else {
                fileRepWiredRecover(rootDirectoryURL: root, layout: layout, debugLog: { log.append($0) })
            }
            logs.append(log)
        }

        let afterReference = fileRepTree(roots[0])
        let afterWired = fileRepTree(roots[1])
        #expect(afterReference == afterWired)
        // The order of the lines follows the order the file system lists
        // names in, which is the loop's and not the classification's.
        #expect(logs[0].sorted() == logs[1].sorted())
        #expect(afterWired != before)

        // What the original itself did, so that the comparison is known to
        // have compared something.
        #expect(afterWired == [
            ".Root.bin.updating = kept: the root itself is not a source folder",
            ".hidden-folder/",
            ".hidden-folder/.Book.bin.previous = kept",
            ".hidden-folder/.Book.bin.updating = kept",
            ".staging/",
            ".staging/.Book.bin.previous = kept",
            ".staging/abc/",
            ".staging/abc/.Book.bin.updating = kept",
            "a-plain-file = kept: not a folder, listing it fails",
            "empty/",
            "killed-after-the-swap/",
            "killed-after-the-swap/Book.bin = new",
            "killed-before-the-swap/",
            "killed-before-the-swap/Book.bin = old",
            "killed-before-the-swap/manifest.json = {}",
            "killed-between-the-renames-long-id/",
            "killed-between-the-renames-long-id/Book.bin = old",
            "killed-between-the-renames-long-id/manifest.json = {}",
            "nothing-to-do/",
            "nothing-to-do/Book.bin = kept",
            "nothing-to-do/manifest.json = {}",
            "odd/",
            "odd/.q.previous.bak = kept",
            "odd/Two Words.bin = spaces",
            "odd/a.updating = becomes a.updating",
            "odd/folder/",
            "odd/folder/inner.txt = a folder with the previous name: renamed",
            "odd/q.previous = kept",
            "odd/q.updating = kept",
            "odd/x.previous = becomes x.previous",
            "odd/z/",
            "odd/z/inner.txt = kept",
            "odd/名前.bin = not ASCII",
            "several/",
            "several/.DS_Store = kept",
            "several/.hash.json = {\"kept\":true}",
            "several/A.bin = A new",
            "several/B.bin = B old",
            "several/C.bin = C old",
            "several/D.bin = D",
            "several/E.bin = E old",
            "several/manifest.json = {}",
            "several/res/",
            "several/res/.Deep.bin.previous = kept",
            "several/res/.Deep.bin.updating = kept",
        ].sorted())
        #expect(logs[1].sorted() == [
            "🧹 Removed an interrupted preset update's staged file in killed-before-th",
            "🧹 Removed an interrupted preset update's staged file in killed-between-t",
            "🧹 Removed an interrupted preset update's staged file in odd",
            "🧹 Removed an interrupted preset update's staged file in odd",
            "🧹 Removed an interrupted preset update's staged file in odd",
            "🧹 Removed an interrupted preset update's staged file in several",
            "🧹 Removed an interrupted preset update's staged file in several",
            "🧹 Restored B.bin after an interrupted preset update in several",
            "🧹 Restored Book.bin after an interrupted preset update in killed-between-t",
            "🧹 Restored E.bin after an interrupted preset update in several",
            "🧹 Restored Two Words.bin after an interrupted preset update in odd",
            "🧹 Restored a.updating after an interrupted preset update in odd",
            "🧹 Restored folder after an interrupted preset update in odd",
            "🧹 Restored x.previous after an interrupted preset update in odd",
            "🧹 Restored 名前.bin after an interrupted preset update in odd",
        ].sorted())

        // A second pass finds nothing left to repair, on either side.
        for (index, root) in roots.enumerated() {
            let layout = SourceFolderLayout(root: root, manifestFileName: "manifest.json", stagingFolderName: ".staging")
            var log: [String] = []
            if index == 0 {
                FileRepReference.recoverInterruptedMDXReplacements(
                    rootDirectoryURL: root, layout: layout, debugLog: { log.append($0) })
            } else {
                fileRepWiredRecover(rootDirectoryURL: root, layout: layout, debugLog: { log.append($0) })
            }
            #expect(log.isEmpty, "side \(index)")
        }
        #expect(fileRepTree(roots[0]) == afterReference)
        #expect(fileRepTree(roots[1]) == afterWired)
    }

    @Test("Recovery of a library whose root is missing does nothing on either side")
    func recoveryWithoutARoot() {
        var logs: [[String]] = []
        for side in ["reference", "wired"] {
            let root = base.appendingPathComponent("no-library/\(side)/Library", isDirectory: true)
            let layout = SourceFolderLayout(root: root, manifestFileName: "manifest.json", stagingFolderName: ".staging")
            var log: [String] = []
            if side == "reference" {
                FileRepReference.recoverInterruptedMDXReplacements(
                    rootDirectoryURL: root, layout: layout, debugLog: { log.append($0) })
            } else {
                fileRepWiredRecover(rootDirectoryURL: root, layout: layout, debugLog: { log.append($0) })
            }
            logs.append(log)
            #expect(!FileManager.default.fileExists(atPath: root.path))
        }
        #expect(logs == [[], []])
    }

    @Test("What a kill leaves at each point of a real replacement is repaired to a whole file")
    func recoveryAfterRealCalls() async throws {
        // Three libraries per side, each stopped at another point of the
        // same replacement made with the real calls.
        let stops: [(name: String, steps: [FileRepStep], expected: String)] = [
            ("stopped-after-stage", [.stage("New.bin")], "old"),
            ("stopped-after-swap", [.stage("New.bin"), .swap], "new"),
            ("finished", [.stage("New.bin"), .swap, .discard], "new"),
        ]
        for stop in stops {
            var trees: [[String]] = []
            for reference in [true, false] {
                let root = base.appendingPathComponent(
                    "real/\(stop.name)/\(reference ? "reference" : "wired")/Library", isDirectory: true)
                let folder = root.appendingPathComponent("abc", isDirectory: true)
                try fileRepPlant("old", at: folder.appendingPathComponent("Book.bin"))
                try fileRepPlant("new", at: folder.appendingPathComponent("incoming/New.bin"))
                for step in stop.steps {
                    let answer = await fileRepRun(step, in: folder, reference: reference)
                    #expect(!answer.hasPrefix("threw"), "\(stop.name) \(step)")
                }
                let layout = SourceFolderLayout(root: root, manifestFileName: "manifest.json", stagingFolderName: ".staging")
                if reference {
                    FileRepReference.recoverInterruptedMDXReplacements(
                        rootDirectoryURL: root, layout: layout, debugLog: { _ in })
                } else {
                    fileRepWiredRecover(rootDirectoryURL: root, layout: layout, debugLog: { _ in })
                }
                trees.append(fileRepTree(root))
            }
            #expect(trees[0] == trees[1], "\(stop.name)")
            #expect(trees[1] == ["abc/", "abc/Book.bin = \(stop.expected)", "abc/incoming/", "abc/incoming/New.bin = new"],
                    "\(stop.name)")
        }
    }
}
