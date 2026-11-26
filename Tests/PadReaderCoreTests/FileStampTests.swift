import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Oracle
//
// The code below is the first app's own, copied as it stood before the
// framework types existed: its two record types, its stamp function and
// the three functions that read and write the record. Only the way the
// folder and the main file's name are found is replaced by `FSTSource`
// (the app asks its manifest for the name; here a missing manifest is a
// `nil` name). The order of the probes inside each function is the
// original's.

private struct FSTOracleStamp: Codable, Equatable {
    let size: Int64
    let modified: Double
}

private struct FSTOracleRecord: Codable {
    let sha256: String
    let stamp: FSTOracleStamp
}

private func fstOracleFileStamp(_ url: URL) -> FSTOracleStamp? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = (attrs[.size] as? NSNumber)?.int64Value,
          let date = attrs[.modificationDate] as? Date else { return nil }
    return FSTOracleStamp(size: size, modified: date.timeIntervalSince1970)
}

/// One source's folder: a main file whose name the manifest gives, and the
/// hidden record file next to it.
private struct FSTSource {
    let folder: URL
    /// The main file's name according to the manifest; `nil` stands for a
    /// manifest that cannot be loaded.
    var mainFileName: String? = "Book.bin"

    func loadManifest() -> String? { mainFileName }
    func mainURL(fileName: String) -> URL { folder.appendingPathComponent(fileName) }
    var hashURL: URL { folder.appendingPathComponent(".content-hash.json") }
}

private struct FSTOracleService {
    var source: FSTSource

    func recorded() -> String? {
        guard let fileName = source.loadManifest(),
              let data = try? Data(contentsOf: source.hashURL),
              let record = try? JSONDecoder().decode(FSTOracleRecord.self, from: data),
              let current = fstOracleFileStamp(source.mainURL(fileName: fileName)),
              current == record.stamp else { return nil }
        return record.sha256
    }

    func record(_ sha256: String) {
        guard let fileName = source.loadManifest(),
              let stamp = fstOracleFileStamp(source.mainURL(fileName: fileName)) else { return }
        record(sha256, stamp: stamp)
    }

    func record(_ sha256: String, stamp: FSTOracleStamp) {
        guard let fileName = source.loadManifest(),
              fstOracleFileStamp(source.mainURL(fileName: fileName)) == stamp,
              let data = try? JSONEncoder().encode(FSTOracleRecord(sha256: sha256.lowercased(), stamp: stamp)) else { return }
        try? data.write(to: source.hashURL, options: .atomic)
    }
}

// MARK: - The same three functions on the framework types

/// How the stamp-guarded function writes: through `encoded()` and its own
/// `Data.write`, or through `write(to:)`.
enum FSTWriteForm: CaseIterable, Sendable {
    case encodedThenDataWrite
    case writeTo
}

private struct FSTNewService {
    var source: FSTSource
    var form: FSTWriteForm = .encodedThenDataWrite

    func recorded() -> String? {
        guard let fileName = source.loadManifest(),
              let record = StampedContentHash.read(at: source.hashURL) else { return nil }
        return record.hash(ifCurrentFor: FileStamp.of(source.mainURL(fileName: fileName)))
    }

    func record(_ hash: String) {
        guard let fileName = source.loadManifest(),
              let stamp = FileStamp.of(source.mainURL(fileName: fileName)) else { return }
        record(hash, stamp: stamp)
    }

    func record(_ hash: String, stamp: FileStamp) {
        switch form {
        case .encodedThenDataWrite:
            guard let fileName = source.loadManifest(),
                  FileStamp.of(source.mainURL(fileName: fileName)) == stamp,
                  let data = try? StampedContentHash(hash: hash, stamp: stamp).encoded() else { return }
            try? data.write(to: source.hashURL, options: .atomic)
        case .writeTo:
            guard let fileName = source.loadManifest(),
                  FileStamp.of(source.mainURL(fileName: fileName)) == stamp else { return }
            StampedContentHash(hash: hash, stamp: stamp).write(to: source.hashURL)
        }
    }
}

// MARK: - Fixtures

private func fstOracle(_ stamp: FileStamp) -> FSTOracleStamp {
    FSTOracleStamp(size: stamp.size, modified: stamp.modified)
}

private func fstPlain(_ stamp: FSTOracleStamp?) -> FileStamp? {
    stamp.map { FileStamp(size: $0.size, modified: $0.modified) }
}

/// A fixed sequence of numbers, the same on every run.
private struct FSTSplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }
    mutating func pick<T>(_ values: [T]) -> T { values[below(values.count)] }
}

/// What is in a folder, in a form two folders can be compared by. A file
/// that holds JSON is shown with its keys sorted, so that two files with
/// the same content in a different key order count as equal; any other
/// file is shown byte for byte.
private func fstDisk(_ folder: URL) -> String {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return "no folder" }
    return names.sorted().map { name -> String in
        let path = folder.path + "/" + name
        var isDirectory: ObjCBool = false
        _ = fm.fileExists(atPath: path, isDirectory: &isDirectory)
        if isDirectory.boolValue { return "\(name): directory" }
        let data = fm.contents(atPath: path) ?? Data()
        if let object = try? JSONSerialization.jsonObject(with: data),
           JSONSerialization.isValidJSONObject(object),
           let sorted = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            return "\(name): json \(String(decoding: sorted, as: UTF8.self))"
        }
        return "\(name): bytes \(data.base64EncodedString())"
    }.joined(separator: " | ")
}

/// Two folders that are put through the same steps, one served by the
/// oracle and one by the framework types.
private struct FSTPair {
    var old: FSTOracleService
    var new: FSTNewService

    init(in base: URL, named name: String, form: FSTWriteForm = .encodedThenDataWrite) throws {
        let root = base.appendingPathComponent(name, isDirectory: true)
        let oldFolder = root.appendingPathComponent("old", isDirectory: true)
        let newFolder = root.appendingPathComponent("new", isDirectory: true)
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
        old = FSTOracleService(source: FSTSource(folder: oldFolder))
        new = FSTNewService(source: FSTSource(folder: newFolder), form: form)
    }

    private var folders: [URL] { [old.source.folder, new.source.folder] }

    mutating func setManifest(mainFileName: String?) {
        old.source.mainFileName = mainFileName
        new.source.mainFileName = mainFileName
    }

    /// Puts a file of `size` bytes with the given modification date at the
    /// main file's path in both folders, replacing whatever is there.
    func putMain(size: Int, modified: Double, fill: UInt8 = 0x41) {
        for folder in folders {
            let path = folder.path + "/Book.bin"
            try? FileManager.default.removeItem(atPath: path)
            FileManager.default.createFile(atPath: path, contents: Data(repeating: fill, count: size))
            try? FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: path)
        }
    }

    func setMainModified(_ modified: Double) {
        for folder in folders {
            try? FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: modified)],
                ofItemAtPath: folder.path + "/Book.bin")
        }
    }

    func putDirectoryAtMain(modified: Double) {
        for folder in folders {
            let path = folder.path + "/Book.bin"
            try? FileManager.default.removeItem(atPath: path)
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: path)
        }
    }

    func removeMain() {
        for folder in folders {
            try? FileManager.default.removeItem(atPath: folder.path + "/Book.bin")
        }
    }

    /// Puts `data` at the record's path in both folders. Not through
    /// either service: this stands for a record that is already on disk.
    func plantRecord(_ data: Data) {
        for url in [old.source.hashURL, new.source.hashURL] {
            try? FileManager.default.removeItem(at: url)
            FileManager.default.createFile(atPath: url.path, contents: data)
        }
    }

    func plantDirectoryAtRecord() {
        for url in [old.source.hashURL, new.source.hashURL] {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    func removeRecord() {
        for url in [old.source.hashURL, new.source.hashURL] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func removeFolders() {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }

    /// The main file's stamp in each folder, by each side's own function.
    func stamps() -> (old: FSTOracleStamp?, new: FileStamp?) {
        (fstOracleFileStamp(old.source.folder.appendingPathComponent("Book.bin")),
         FileStamp.of(new.source.folder.appendingPathComponent("Book.bin")))
    }

    func record(_ hash: String) {
        old.record(hash)
        new.record(hash)
    }

    func record(_ hash: String, stamp: FileStamp) {
        old.record(hash, stamp: fstOracle(stamp))
        new.record(hash, stamp: stamp)
    }

    /// Asks both sides for the recorded hash and compares the answers and
    /// what is on disk. Returns the answer.
    @discardableResult
    func agree(_ note: String = "", sourceLocation: SourceLocation = #_sourceLocation) -> String? {
        let fromOld = old.recorded()
        let fromNew = new.recorded()
        #expect(fromOld == fromNew, "recorded hash differs \(note)", sourceLocation: sourceLocation)
        let oldDisk = fstDisk(old.source.folder)
        let newDisk = fstDisk(new.source.folder)
        #expect(oldDisk == newDisk, "disk differs \(note)", sourceLocation: sourceLocation)
        let oldStamp = fstOracleFileStamp(old.source.folder.appendingPathComponent("Book.bin"))
        let newStamp = FileStamp.of(new.source.folder.appendingPathComponent("Book.bin"))
        #expect(fstPlain(oldStamp) == newStamp, "stamp differs \(note)", sourceLocation: sourceLocation)
        return fromNew
    }

    func recordExists() -> (old: Bool, new: Bool) {
        (FileManager.default.fileExists(atPath: old.source.hashURL.path),
         FileManager.default.fileExists(atPath: new.source.hashURL.path))
    }
}

private let fstHashLower = "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
private let fstHashUpper = "9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08"
private let fstOtherHash = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

/// Modification dates used below. All are exactly representable at the
/// precision the test volume keeps, or are compared only as read back.
private let fstWhole = 1_700_000_000.0
private let fstLater = 1_700_000_500.0
private let fstFraction = 1_700_000_000.25
private let fstFractionNear = 1_700_000_000.5

// MARK: - Tests

@Suite("File stamp and stamped content hash")
final class FileStampTests {

    private let base: URL

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileStampTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    private func pair(_ name: String = "pair", form: FSTWriteForm = .encodedThenDataWrite) throws -> FSTPair {
        try FSTPair(in: base, named: name, form: form)
    }

    private func scratch(_ name: String) throws -> URL {
        let folder = base.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: FileStamp.of

    @Test("The stamp of a file is its size and modification date, as the original function reads them")
    func stampOfFile() throws {
        let folder = try scratch("stamp-file")
        let url = folder.appendingPathComponent("a.bin")
        FileManager.default.createFile(atPath: url.path, contents: Data(repeating: 1, count: 1234))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: fstWhole)], ofItemAtPath: url.path)

        let stamp = FileStamp.of(url)
        #expect(stamp == FileStamp(size: 1234, modified: fstWhole))
        #expect(stamp == fstPlain(fstOracleFileStamp(url)))
    }

    @Test("An empty file has a stamp of size zero")
    func stampOfEmptyFile() throws {
        let folder = try scratch("stamp-empty")
        let url = folder.appendingPathComponent("empty.bin")
        FileManager.default.createFile(atPath: url.path, contents: Data())
        let stamp = FileStamp.of(url)
        #expect(stamp?.size == 0)
        #expect(stamp == fstPlain(fstOracleFileStamp(url)))
    }

    @Test("Nothing at the path, or a path below a file, has no stamp")
    func stampOfMissing() throws {
        let folder = try scratch("stamp-missing")
        let missing = folder.appendingPathComponent("nothing.bin")
        #expect(FileStamp.of(missing) == nil)
        #expect(fstOracleFileStamp(missing) == nil)

        let file = folder.appendingPathComponent("file.bin")
        FileManager.default.createFile(atPath: file.path, contents: Data([1]))
        let below = file.appendingPathComponent("child")
        #expect(FileStamp.of(below) == nil)
        #expect(fstOracleFileStamp(below) == nil)

        let noFolder = folder.appendingPathComponent("no-folder/child.bin")
        #expect(FileStamp.of(noFolder) == nil)
        #expect(fstOracleFileStamp(noFolder) == nil)
    }

    @Test("A folder has a stamp too, the same one the original function gives")
    func stampOfDirectory() throws {
        let folder = try scratch("stamp-directory")
        let url = folder.appendingPathComponent("sub", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: fstLater)], ofItemAtPath: url.path)
        let stamp = FileStamp.of(url)
        #expect(stamp != nil)
        #expect(stamp?.modified == fstLater)
        #expect(stamp == fstPlain(fstOracleFileStamp(url)))
    }

    @Test("A symbolic link is stamped as the link, not as what it points to, dangling or not")
    func stampOfSymbolicLink() throws {
        let folder = try scratch("stamp-link")
        let target = folder.appendingPathComponent("target.bin")
        FileManager.default.createFile(atPath: target.path, contents: Data(repeating: 2, count: 5000))
        let link = folder.appendingPathComponent("link.bin")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "target.bin")
        let dangling = folder.appendingPathComponent("dangling.bin")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: "gone.bin")

        let linkStamp = FileStamp.of(link)
        #expect(linkStamp != nil)
        #expect(linkStamp?.size != 5000)
        #expect(linkStamp == fstPlain(fstOracleFileStamp(link)))

        let danglingStamp = FileStamp.of(dangling)
        #expect(danglingStamp != nil)
        #expect(danglingStamp == fstPlain(fstOracleFileStamp(dangling)))
    }

    @Test("A modification date with a fraction of a second is kept, and read the same by both functions",
          arguments: [fstFraction, fstFractionNear, 1_700_000_000.123456, 0.75, 1_999_999_999.999])
    func stampKeepsFractions(modified: Double) throws {
        let folder = try scratch("stamp-fraction-\(modified)")
        let url = folder.appendingPathComponent("a.bin")
        FileManager.default.createFile(atPath: url.path, contents: Data([1, 2, 3]))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: url.path)
        let stamp = FileStamp.of(url)
        let oracle = fstOracleFileStamp(url)
        #expect(stamp == fstPlain(oracle))
        // What the volume keeps may be coarser than what was asked for,
        // but never by a whole millisecond.
        #expect(abs((stamp?.modified ?? 0) - modified) < 0.001)
        // Reading twice gives the same stamp.
        #expect(FileStamp.of(url) == stamp)
    }

    // MARK: hash(ifCurrentFor:)

    @Test("The hash is given only for the very stamp it was recorded with")
    func hashIfCurrent() {
        let stamp = FileStamp(size: 10, modified: fstFraction)
        let record = StampedContentHash(hash: fstHashLower, stamp: stamp)
        #expect(record.hash(ifCurrentFor: stamp) == fstHashLower)
        #expect(record.hash(ifCurrentFor: FileStamp(size: 10, modified: fstFraction)) == fstHashLower)
        #expect(record.hash(ifCurrentFor: nil) == nil)
        #expect(record.hash(ifCurrentFor: FileStamp(size: 11, modified: fstFraction)) == nil)
        #expect(record.hash(ifCurrentFor: FileStamp(size: 10, modified: fstFraction.nextUp)) == nil)
        #expect(record.hash(ifCurrentFor: FileStamp(size: 10, modified: fstFraction.nextDown)) == nil)
        #expect(record.hash(ifCurrentFor: FileStamp(size: 11, modified: fstFractionNear)) == nil)
    }

    @Test("A stamp whose date is not a number matches nothing, itself included")
    func hashIfCurrentNaN() {
        let stamp = FileStamp(size: 10, modified: .nan)
        let record = StampedContentHash(hash: fstHashLower, stamp: stamp)
        #expect(record.hash(ifCurrentFor: stamp) == nil)
        #expect(fstOracle(stamp) != fstOracle(stamp))
    }

    @Test("init lowercases the hash exactly as String.lowercased() does; nothing else is changed",
          arguments: [fstHashUpper, fstHashLower, "", "AbC", "ÀÉİ", " A b ", "0123456789ABCDEF"])
    func initLowercases(hash: String) {
        let stamp = FileStamp(size: 1, modified: 2)
        let record = StampedContentHash(hash: hash, stamp: stamp)
        #expect(record.hash == hash.lowercased())
        #expect(record.stamp == stamp)
    }

    // MARK: The JSON form

    @Test("The JSON form has exactly the keys earlier builds wrote")
    func jsonKeys() throws {
        let record = StampedContentHash(hash: fstHashLower, stamp: FileStamp(size: 123, modified: fstFraction))
        let object = try #require(try JSONSerialization.jsonObject(with: record.encoded()) as? [String: Any])
        #expect(Set(object.keys) == ["sha256", "stamp"])
        #expect(object["sha256"] as? String == fstHashLower)
        let stamp = try #require(object["stamp"] as? [String: Any])
        #expect(Set(stamp.keys) == ["size", "modified"])
        #expect((stamp["size"] as? NSNumber)?.int64Value == 123)
        #expect((stamp["modified"] as? NSNumber)?.doubleValue == fstFraction)

        let stampObject = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(record.stamp)) as? [String: Any])
        #expect(Set(stampObject.keys) == ["size", "modified"])
    }

    @Test("A record encoded by the original type decodes to the same values with the new one, and the other way round")
    func jsonCrossDecoding() throws {
        var random = FSTSplitMix64(state: 0x5EED_F11E_57A4_0001)
        var stamps: [FileStamp] = [
            FileStamp(size: 0, modified: 0),
            FileStamp(size: 1, modified: fstWhole),
            FileStamp(size: Int64.max, modified: fstFraction),
            FileStamp(size: -1, modified: -0.5),
            FileStamp(size: 19_700_000, modified: 1_700_000_000.123456789),
            FileStamp(size: 7, modified: Double.leastNonzeroMagnitude),
            FileStamp(size: 7, modified: Double.greatestFiniteMagnitude),
        ]
        for _ in 0..<200 {
            let size = Int64(bitPattern: random.next() >> UInt64(random.below(64)))
            // A date as a file system reports it: seconds and nanoseconds.
            let seconds = Double(random.below(2_000_000_000))
            let nanos = Double(random.below(1_000_000_000)) / 1_000_000_000
            stamps.append(FileStamp(size: size, modified: seconds + nanos))
        }
        let hashes = [fstHashLower, fstHashUpper, "", "MiXeD", "\"quoted\"\\/\n", "ÀÉİ"]

        for (index, stamp) in stamps.enumerated() {
            let hash = hashes[index % hashes.count]

            // Original writes, new reads. The original lowercases before
            // it encodes; so does the new init.
            let oldData = try JSONEncoder().encode(
                FSTOracleRecord(sha256: hash.lowercased(), stamp: fstOracle(stamp)))
            let readByNew = try JSONDecoder().decode(StampedContentHash.self, from: oldData)
            #expect(readByNew.hash == hash.lowercased())
            #expect(readByNew.stamp == stamp)
            #expect(readByNew == StampedContentHash(hash: hash, stamp: stamp))

            // New writes, original reads.
            let newData = try StampedContentHash(hash: hash, stamp: stamp).encoded()
            let readByOld = try JSONDecoder().decode(FSTOracleRecord.self, from: newData)
            #expect(readByOld.sha256 == hash.lowercased())
            #expect(readByOld.stamp == fstOracle(stamp))

            // The same content, whatever the order of the keys.
            let oldObject = try JSONSerialization.jsonObject(with: oldData) as? NSDictionary
            let newObject = try JSONSerialization.jsonObject(with: newData) as? NSDictionary
            #expect(oldObject != nil)
            #expect(oldObject == newObject)

            // The stamp on its own.
            let oldStampData = try JSONEncoder().encode(fstOracle(stamp))
            let newStampData = try JSONEncoder().encode(stamp)
            #expect(try JSONDecoder().decode(FileStamp.self, from: oldStampData) == stamp)
            #expect(try JSONDecoder().decode(FSTOracleStamp.self, from: newStampData) == fstOracle(stamp))
        }
    }

    @Test("Decoding keeps the hash as it is in the file, upper case included")
    func decodingDoesNotLowercase() throws {
        let data = try JSONEncoder().encode(
            FSTOracleRecord(sha256: fstHashUpper, stamp: FSTOracleStamp(size: 3, modified: fstWhole)))
        let record = try JSONDecoder().decode(StampedContentHash.self, from: data)
        #expect(record.hash == fstHashUpper)
        #expect(record != StampedContentHash(hash: fstHashUpper, stamp: FileStamp(size: 3, modified: fstWhole)))
        #expect(record.hash(ifCurrentFor: FileStamp(size: 3, modified: fstWhole)) == fstHashUpper)
    }

    @Test("A stamp whose date is not finite cannot be encoded, by either type, and write reports false")
    func nonFiniteStampIsNotWritten() throws {
        let folder = try scratch("non-finite")
        for modified in [Double.nan, Double.infinity, -Double.infinity] {
            let stamp = FileStamp(size: 1, modified: modified)
            let record = StampedContentHash(hash: fstHashLower, stamp: stamp)
            #expect(throws: (any Error).self) { try record.encoded() }
            #expect(throws: (any Error).self) {
                try JSONEncoder().encode(FSTOracleRecord(sha256: fstHashLower, stamp: fstOracle(stamp)))
            }
            let url = folder.appendingPathComponent("record-\(modified).json")
            let written = record.write(to: url)
            #expect(!written)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    // MARK: read(at:) and write(to:)

    @Test("write then read gives the record back; write replaces what was there and leaves nothing else behind")
    func writeThenRead() throws {
        let folder = try scratch("write-read")
        let url = folder.appendingPathComponent(".record.json")
        let first = StampedContentHash(hash: fstHashUpper, stamp: FileStamp(size: 9, modified: fstFraction))
        let wroteFirst = first.write(to: url)
        #expect(wroteFirst)
        #expect(StampedContentHash.read(at: url) == first)
        // The file holds one encoding of the record. The encoder does not
        // promise an order for the keys, so the bytes are compared by
        // what they decode to and by their length, which no order changes.
        let onDisk = try Data(contentsOf: url)
        #expect(try JSONDecoder().decode(StampedContentHash.self, from: onDisk) == first)
        #expect(try onDisk.count == first.encoded().count)

        let second = StampedContentHash(hash: fstOtherHash, stamp: FileStamp(size: 10, modified: fstLater))
        let wroteSecond = second.write(to: url)
        #expect(wroteSecond)
        #expect(StampedContentHash.read(at: url) == second)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [".record.json"])
    }

    @Test("write into a folder that does not exist reports false and creates nothing")
    func writeWithoutFolder() throws {
        let folder = try scratch("write-no-folder")
        let url = folder.appendingPathComponent("absent/.record.json")
        let record = StampedContentHash(hash: fstHashLower, stamp: FileStamp(size: 9, modified: fstWhole))
        let written = record.write(to: url)
        #expect(!written)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test("read gives nil for nothing, a folder, an empty file, other bytes and JSON of another shape")
    func readFailures() throws {
        let folder = try scratch("read-failures")
        let url = folder.appendingPathComponent(".record.json")
        #expect(StampedContentHash.read(at: url) == nil)

        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #expect(StampedContentHash.read(at: url) == nil)
        try FileManager.default.removeItem(at: url)

        for text in fstBrokenRecords {
            try? FileManager.default.removeItem(at: url)
            FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8))
            let viaNew = StampedContentHash.read(at: url)
            let viaOld = (try? Data(contentsOf: url)).flatMap {
                try? JSONDecoder().decode(FSTOracleRecord.self, from: $0)
            }
            #expect(viaNew == nil, "\(text)")
            #expect(viaOld == nil, "\(text)")
        }
    }

    @Test("read accepts what the original decoder accepts: other key order, extra keys, a whole number written as 12.0")
    func readTolerantForms() throws {
        let folder = try scratch("read-tolerant")
        let url = folder.appendingPathComponent(".record.json")
        for text in fstOddButValidRecords {
            try? FileManager.default.removeItem(at: url)
            FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8))
            let viaNew = StampedContentHash.read(at: url)
            let viaOld = (try? Data(contentsOf: url)).flatMap {
                try? JSONDecoder().decode(FSTOracleRecord.self, from: $0)
            }
            #expect((viaNew == nil) == (viaOld == nil), "\(text)")
            #expect(viaNew?.hash == viaOld?.sha256, "\(text)")
            #expect(viaNew?.stamp == fstPlain(viaOld?.stamp), "\(text)")
        }
    }

    // MARK: The three functions, old against new

    @Test("No record: nothing is reported, and recording then reports the lowercased hash", arguments: FSTWriteForm.allCases)
    func noRecordThenRecord(form: FSTWriteForm) throws {
        let pair = try pair("no-record-\(form)", form: form)
        pair.putMain(size: 100, modified: fstWhole)
        #expect(pair.agree("before") == nil)
        #expect(pair.recordExists() == (false, false))

        pair.record(fstHashUpper)
        #expect(pair.agree("after") == fstHashLower)
        #expect(pair.recordExists() == (true, true))
    }

    @Test("A record that cannot be decoded reports nothing and is replaced by the next recording", arguments: FSTWriteForm.allCases)
    func corruptRecord(form: FSTWriteForm) throws {
        let pair = try pair("corrupt-\(form)", form: form)
        pair.putMain(size: 100, modified: fstWhole)
        for text in fstBrokenRecords {
            pair.plantRecord(Data(text.utf8))
            #expect(pair.agree("planted \(text)") == nil)
            pair.record(fstHashLower)
            #expect(pair.agree("recorded over \(text)") == fstHashLower)
        }
    }

    @Test("A folder where the record should be: nothing is reported, and both sides do the same when recording", arguments: FSTWriteForm.allCases)
    func directoryAtRecordPath(form: FSTWriteForm) throws {
        let pair = try pair("record-directory-\(form)", form: form)
        pair.putMain(size: 100, modified: fstWhole)
        pair.plantDirectoryAtRecord()
        #expect(pair.agree("planted") == nil)
        pair.record(fstHashLower)
        pair.agree("after recording")
    }

    @Test("A record for an older stamp reports nothing: size changed, date changed, both", arguments: FSTWriteForm.allCases)
    func staleRecord(form: FSTWriteForm) throws {
        let pair = try pair("stale-\(form)", form: form)

        pair.putMain(size: 100, modified: fstWhole)
        pair.record(fstHashLower)
        #expect(pair.agree("fresh") == fstHashLower)

        // Size changed, date the same.
        pair.putMain(size: 101, modified: fstWhole)
        #expect(pair.agree("size changed") == nil)
        // Back to the recorded stamp: the record counts again.
        pair.putMain(size: 100, modified: fstWhole, fill: 0x42)
        #expect(pair.agree("same stamp, other bytes") == fstHashLower)

        // Date changed, size the same.
        pair.setMainModified(fstLater)
        #expect(pair.agree("date changed") == nil)
        pair.setMainModified(fstWhole)
        #expect(pair.agree("date back") == fstHashLower)

        // Both changed.
        pair.putMain(size: 5, modified: fstLater)
        #expect(pair.agree("both changed") == nil)

        // Recording again makes the record current.
        pair.record(fstOtherHash)
        #expect(pair.agree("recorded again") == fstOtherHash)
    }

    @Test("A record with an upper-case hash on disk is reported as it is")
    func upperCaseHashOnDisk() throws {
        let pair = try pair("upper-case")
        pair.putMain(size: 100, modified: fstWhole)
        let stamp = try #require(pair.stamps().new)
        let data = try JSONEncoder().encode(FSTOracleRecord(sha256: fstHashUpper, stamp: fstOracle(stamp)))
        pair.plantRecord(data)
        #expect(pair.agree() == fstHashUpper)
    }

    @Test("Main file missing: nothing is reported, nothing is recorded, and an existing record is left alone", arguments: FSTWriteForm.allCases)
    func mainFileMissing(form: FSTWriteForm) throws {
        let pair = try pair("missing-\(form)", form: form)

        // Never there.
        pair.record(fstHashLower)
        #expect(pair.agree("never there") == nil)
        #expect(pair.recordExists() == (false, false))
        pair.record(fstHashLower, stamp: FileStamp(size: 100, modified: fstWhole))
        #expect(pair.agree("never there, with stamp") == nil)
        #expect(pair.recordExists() == (false, false))

        // There, recorded, then removed.
        pair.putMain(size: 100, modified: fstWhole)
        pair.record(fstHashLower)
        #expect(pair.agree("recorded") == fstHashLower)
        pair.removeMain()
        #expect(pair.agree("removed") == nil)
        pair.record(fstOtherHash)
        #expect(pair.agree("recording without a file") == nil)
        #expect(pair.recordExists() == (true, true))

        // Put back with the recorded stamp: the old record counts again.
        pair.putMain(size: 100, modified: fstWhole)
        #expect(pair.agree("put back") == fstHashLower)
    }

    @Test("Manifest missing: nothing is reported or recorded, whatever is on disk", arguments: FSTWriteForm.allCases)
    func manifestMissing(form: FSTWriteForm) throws {
        var pair = try pair("no-manifest-\(form)", form: form)
        pair.putMain(size: 100, modified: fstWhole)
        pair.record(fstHashLower)
        #expect(pair.agree("with manifest") == fstHashLower)

        pair.setManifest(mainFileName: nil)
        #expect(pair.agree("without manifest") == nil)
        pair.record(fstOtherHash)
        pair.record(fstOtherHash, stamp: FileStamp(size: 100, modified: fstWhole))
        #expect(pair.agree("recording without manifest") == nil)

        pair.setManifest(mainFileName: "Book.bin")
        #expect(pair.agree("manifest back") == fstHashLower)

        // A manifest that names another file.
        pair.setManifest(mainFileName: "Other.bin")
        #expect(pair.agree("other name") == nil)
    }

    @Test("File replaced between the stamp and the write: the stamp-guarded function does not write", arguments: FSTWriteForm.allCases)
    func replacedWhileHashing(form: FSTWriteForm) throws {
        let pair = try pair("replaced-\(form)", form: form)
        pair.putMain(size: 100, modified: fstWhole)
        let taken = try #require(pair.stamps().new)
        #expect(fstPlain(pair.stamps().old) == taken)

        // Replaced by a file of another size.
        pair.putMain(size: 200, modified: fstWhole)
        pair.record(fstHashLower, stamp: taken)
        #expect(pair.agree("other size") == nil)
        #expect(pair.recordExists() == (false, false))

        // Replaced by a file of the same size with another date.
        pair.putMain(size: 100, modified: fstLater)
        pair.record(fstHashLower, stamp: taken)
        #expect(pair.agree("other date") == nil)
        #expect(pair.recordExists() == (false, false))

        // Removed.
        pair.removeMain()
        pair.record(fstHashLower, stamp: taken)
        #expect(pair.agree("removed") == nil)
        #expect(pair.recordExists() == (false, false))

        // An earlier record is not touched by a refused write.
        pair.putMain(size: 300, modified: fstLater)
        pair.record(fstOtherHash)
        #expect(pair.agree("recorded for the replacement") == fstOtherHash)
        pair.record(fstHashLower, stamp: taken)
        #expect(pair.agree("stale stamp after a good record") == fstOtherHash)

        // Not replaced: the write happens.
        pair.putMain(size: 100, modified: fstWhole)
        pair.record(fstHashUpper, stamp: taken)
        #expect(pair.agree("unchanged") == fstHashLower)
    }

    @Test("A replacement with the same size and date is not noticed, by either side")
    func replacementWithEqualStampIsNotNoticed() throws {
        let pair = try pair("equal-stamp")
        pair.putMain(size: 100, modified: fstWhole, fill: 0x41)
        let taken = try #require(pair.stamps().new)
        pair.putMain(size: 100, modified: fstWhole, fill: 0x5A)
        pair.record(fstHashLower, stamp: taken)
        #expect(pair.agree() == fstHashLower)
    }

    @Test("Sub-second modification dates: the record matches the exact date and no other", arguments: FSTWriteForm.allCases)
    func subSecondDates(form: FSTWriteForm) throws {
        let pair = try pair("sub-second-\(form)", form: form)
        for modified in [fstFraction, 1_700_000_000.123456, 1_700_000_000.999999, 1_234_567_890.000001] {
            pair.removeRecord()
            pair.putMain(size: 100, modified: modified)
            pair.record(fstHashLower)
            // The stamp went through JSON and back and still equals the
            // one read from the file.
            #expect(pair.agree("at \(modified)") == fstHashLower)

            pair.setMainModified(modified + 0.001)
            #expect(pair.agree("a millisecond after \(modified)") == nil)
            pair.setMainModified(modified.rounded(.down))
            #expect(pair.agree("whole second of \(modified)") == nil)
            pair.setMainModified(modified)
            #expect(pair.agree("back at \(modified)") == fstHashLower)
        }
    }

    @Test("A folder at the main file's path is stamped and recorded like a file, by both sides", arguments: FSTWriteForm.allCases)
    func directoryAtMainPath(form: FSTWriteForm) throws {
        let pair = try pair("main-directory-\(form)", form: form)
        pair.putDirectoryAtMain(modified: fstWhole)
        #expect(pair.agree("before") == nil)
        pair.record(fstHashUpper)
        #expect(pair.agree("recorded") == fstHashLower)
        pair.setMainModified(fstLater)
        #expect(pair.agree("date changed") == nil)

        // A file takes the folder's place.
        pair.putMain(size: 64, modified: fstLater)
        pair.agree("file instead")
    }

    @Test("The source's folder is gone: nothing is reported, nothing is created", arguments: FSTWriteForm.allCases)
    func folderGone(form: FSTWriteForm) throws {
        let pair = try pair("folder-gone-\(form)", form: form)
        pair.putMain(size: 100, modified: fstWhole)
        pair.record(fstHashLower)
        pair.removeFolders()
        #expect(pair.agree("gone") == nil)
        pair.record(fstHashLower)
        pair.record(fstHashLower, stamp: FileStamp(size: 100, modified: fstWhole))
        #expect(pair.agree("after recording") == nil)
        #expect(!FileManager.default.fileExists(atPath: pair.new.source.folder.path))
        #expect(!FileManager.default.fileExists(atPath: pair.old.source.folder.path))
    }

    @Test("A fixed sequence of 600 mixed steps leaves both sides with the same answers and the same disk",
          arguments: FSTWriteForm.allCases, [0x0F11_E57A_4D00_0001 as UInt64, 0x0F11_E57A_4D00_0002, 0x0F11_E57A_4D00_0003])
    func mixedSequence(form: FSTWriteForm, seed: UInt64) throws {
        var pair = try pair("mixed-\(form)-\(seed)", form: form)
        var random = FSTSplitMix64(state: seed)
        // Few sizes and dates, so that stamps often match by chance.
        let sizes = [0, 1, 7, 4096]
        let dates = [fstWhole, fstLater, fstFraction, fstFractionNear]
        let hashes = [fstHashLower, fstHashUpper, fstOtherHash, "", "AbC"]
        var held: FileStamp?
        var reported = 0

        for step in 0..<600 {
            let what: String
            switch random.below(12) {
            case 0, 1:
                let size = random.pick(sizes), date = random.pick(dates)
                pair.putMain(size: size, modified: date)
                what = "put \(size) @\(date)"
            case 2:
                pair.removeMain()
                what = "remove main"
            case 3, 4:
                let hash = random.pick(hashes)
                pair.record(hash)
                what = "record \(hash.prefix(6))"
            case 5:
                let stamps = pair.stamps()
                #expect(fstPlain(stamps.old) == stamps.new, "step \(step)")
                held = stamps.new
                what = "take stamp"
            case 6:
                if let held {
                    pair.record(random.pick(hashes), stamp: held)
                    what = "record with held stamp"
                } else {
                    what = "nothing held"
                }
            case 7:
                let stamp = FileStamp(size: Int64(random.pick(sizes)), modified: random.pick(dates))
                pair.record(random.pick(hashes), stamp: stamp)
                what = "record with made-up stamp \(stamp)"
            case 8:
                let text = random.pick(fstBrokenRecords + fstOddButValidRecords)
                pair.plantRecord(Data(text.utf8))
                what = "plant \(text)"
            case 9:
                pair.removeRecord()
                what = "remove record"
            case 10:
                let name: String? = random.pick([nil, "Book.bin", "Book.bin", "Other.bin"])
                pair.setManifest(mainFileName: name)
                what = "manifest \(name ?? "none")"
            default:
                if random.below(4) == 0 {
                    pair.putDirectoryAtMain(modified: random.pick(dates))
                    what = "directory at main"
                } else {
                    pair.setMainModified(random.pick(dates))
                    what = "touch"
                }
            }
            if pair.agree("step \(step): \(what)") != nil { reported += 1 }
        }
        // The sequence is worth something only if both outcomes occur.
        #expect(reported > 20)
        #expect(reported < 580)
    }
}

/// Record files that neither the original decoder nor the new one accepts.
private let fstBrokenRecords: [String] = [
    "",
    "not json",
    "{",
    "null",
    "[]",
    "{}",
    #"{"sha256":"ab"}"#,
    #"{"stamp":{"size":1,"modified":2}}"#,
    #"{"sha256":12,"stamp":{"size":1,"modified":2}}"#,
    #"{"sha256":null,"stamp":{"size":1,"modified":2}}"#,
    #"{"sha256":"ab","stamp":null}"#,
    #"{"sha256":"ab","stamp":{"size":1}}"#,
    #"{"sha256":"ab","stamp":{"modified":2}}"#,
    #"{"sha256":"ab","stamp":{"size":"1","modified":2}}"#,
    #"{"sha256":"ab","stamp":{"size":1.5,"modified":2}}"#,
    #"{"sha256":"ab","stamp":{"size":1,"modified":"2"}}"#,
    #"{"sha256":"ab","stamp":{"size":99999999999999999999,"modified":2}}"#,
    #"{"hash":"ab","stamp":{"size":1,"modified":2}}"#,
    #"{"SHA256":"ab","stamp":{"size":1,"modified":2}}"#,
    #"{"sha256":"ab","stamp":{"size":1,"modified":2}"#,
]

/// Record files in forms the app never writes but both decoders accept.
/// Sizes and dates are ones the mixed sequence also uses, so some of these
/// are current for the file on disk.
private let fstOddButValidRecords: [String] = [
    #"{"stamp":{"modified":1700000000,"size":7},"sha256":"AB"}"#,
    #"{"sha256":"ab","stamp":{"size":7,"modified":1700000000.25},"extra":true}"#,
    #"{"sha256":"ab","stamp":{"size":4096.0,"modified":1700000500,"more":[1,2]}}"#,
    #"  { "sha256" : "" , "stamp" : { "size" : 0 , "modified" : 1.7000000005e9 } }  "#,
    #"{"sha256":"first","sha256":"second","stamp":{"size":1,"modified":1700000000}}"#,
]
