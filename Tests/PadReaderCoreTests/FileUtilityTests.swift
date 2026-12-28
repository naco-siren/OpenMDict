import Testing
import Foundation
@testable import PadReaderCore

@Suite
struct MIMETypeTests {

    @Test("Known extensions map to their type, in any letter case")
    func knownExtensions() {
        #expect(MIMEType.forPathExtension("css") == "text/css")
        #expect(MIMEType.forPathExtension("CSS") == "text/css")
        #expect(MIMEType.forPathExtension("jpeg") == "image/jpeg")
        #expect(MIMEType.forPathExtension("woff2") == "font/woff2")
        #expect(MIMEType.forPathExtension("spx") == "audio/x-speex")
    }

    @Test("Unknown or missing extensions fall back to a binary type")
    func fallback() {
        #expect(MIMEType.forPathExtension("") == MIMEType.fallback)
        #expect(MIMEType.forPathExtension("xyz") == MIMEType.fallback)
        #expect(MIMEType.forPath("README") == MIMEType.fallback)
    }

    @Test("The type of a path comes from its last component's extension")
    func paths() {
        #expect(MIMEType.forPath("img/v1.2/logo.PNG") == "image/png")
        #expect(MIMEType.forPath("/a.b/page.html") == "text/html")
    }

    @Test("Only text types declare an encoding")
    func textTypes() {
        #expect(MIMEType.isText("text/css"))
        #expect(MIMEType.isText("text/html"))
        #expect(!MIMEType.isText("application/javascript"))
        #expect(!MIMEType.isText("image/png"))
    }
}

@Suite
struct DirectoryFileLookupTests {

    /// A fresh directory holding `Style.css` and `data.bin`.
    static func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PadReaderCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("body{}".utf8).write(to: directory.appendingPathComponent("Style.css"))
        try Data([0, 1, 2, 3]).write(to: directory.appendingPathComponent("data.bin"))
        return directory
    }

    @Test("An exact name is read as is")
    func exactMatch() throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let match = try #require(DirectoryFileLookup.read("data.bin", in: directory))
        #expect(match.data == Data([0, 1, 2, 3]))
        #expect(match.fileName == "data.bin")
        #expect(match.isExact)
    }

    @Test("A name that differs only in letter case still resolves")
    func caseInsensitiveMatch() throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let match = try #require(DirectoryFileLookup.read("style.CSS", in: directory))
        #expect(match.data == Data("body{}".utf8))
        // On a case-sensitive volume (iOS) the directory scan finds the file
        // and reports its name on disk; on a case-insensitive one (the usual
        // macOS volume) the exact path already resolves.
        if match.isExact {
            #expect(match.fileName == "style.CSS")
        } else {
            #expect(match.fileName == "Style.css")
        }
    }

    @Test("Memory-mapped reads return the same bytes")
    func mappedRead() throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let match = try #require(
            DirectoryFileLookup.read("data.bin", in: directory, options: [.mappedIfSafe])
        )
        #expect(match.data == Data([0, 1, 2, 3]))
    }

    @Test("A missing file or a missing directory yields nothing")
    func missing() throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(DirectoryFileLookup.read("absent.css", in: directory) == nil)
        #expect(DirectoryFileLookup.read(
            "Style.css", in: directory.appendingPathComponent("nowhere", isDirectory: true)
        ) == nil)
    }
}
