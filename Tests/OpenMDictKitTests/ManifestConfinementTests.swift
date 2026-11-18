import Foundation
import Testing
@testable import OpenMDictKit

@Suite("DictManifest.confined")
struct ManifestConfinementTests {

    /// An example rule (one path level). `confined` does not know the rule;
    /// the app passes its own.
    static func usable(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.utf8.contains(where: { $0 == 0x2F || $0 == 0 })
    }

    static func entry(_ name: String) -> DictManifest.ResourceEntry {
        .init(fileName: name, hash: "h-" + name, sizeBytes: 1, importedAt: Date(timeIntervalSince1970: 0))
    }

    static func manifest(id: String = "abc", mdx: String = "main.mdx",
                         mdd: [String] = [], css: [String] = [], js: [String] = [], fonts: [String] = []) -> DictManifest {
        DictManifest(
            id: id,
            mdx: .init(fileName: mdx, sizeBytes: 1, importedAt: Date(timeIntervalSince1970: 0)),
            mdd: mdd.map(entry), css: css.map(entry), js: js.map(entry), fonts: fonts.map(entry)
        )
    }

    @Test("A well-formed manifest for the same id is returned unchanged")
    func unchanged() {
        let m = Self.manifest(mdd: ["a.mdd"], css: ["a b.css", ".hidden.css"], js: ["x.js"], fonts: ["名.ttf"])
        #expect(m.confined(toID: "abc", isUsableFileName: Self.usable) == m)
    }

    @Test("The folder's id replaces the embedded one", arguments: ["", "..", "other-id", "abc/"])
    func idIsReplaced(embedded: String) {
        let m = Self.manifest(id: embedded, css: ["a.css"])
        let confined = m.confined(toID: "abc", isUsableFileName: Self.usable)
        #expect(confined?.id == "abc")
        #expect(confined?.mdx == m.mdx)
        #expect(confined?.css == m.css)
        #expect(confined != m)
    }

    @Test("An unusable MDX name gives nil", arguments: ["", ".", "..", "../other/main.mdx", "sub/main.mdx"])
    func badMainFile(name: String) {
        #expect(Self.manifest(mdx: name).confined(toID: "abc", isUsableFileName: Self.usable) == nil)
    }

    @Test("Unusable resource names are dropped from every kind; the rest keep their order")
    func badResourcesDropped() {
        let bad = ["../x", "", "a/b", ".."]
        let m = Self.manifest(
            mdd: ["1.mdd"] + bad + ["2.mdd"],
            css: bad + ["1.css"],
            js: ["1.js"] + bad,
            fonts: bad
        )
        let confined = m.confined(toID: "abc", isUsableFileName: Self.usable)
        #expect(confined?.mdd.map(\.fileName) == ["1.mdd", "2.mdd"])
        #expect(confined?.css.map(\.fileName) == ["1.css"])
        #expect(confined?.js.map(\.fileName) == ["1.js"])
        #expect(confined?.fonts.isEmpty == true)
    }

    @Test("isConfined: true only for the same id with every name usable")
    func isConfined() {
        let good = Self.manifest(mdd: ["a.mdd"], css: ["a.css"], js: ["a.js"], fonts: ["a.ttf"])
        #expect(good.isConfined(toID: "abc", isUsableFileName: Self.usable))
        // A foreign id is refused even though confined() would repair it.
        #expect(!good.isConfined(toID: "other", isUsableFileName: Self.usable))
        #expect(!Self.manifest(id: "").isConfined(toID: "abc", isUsableFileName: Self.usable))
        // One unusable name anywhere is enough.
        #expect(!Self.manifest(mdx: "../m.mdx").isConfined(toID: "abc", isUsableFileName: Self.usable))
        #expect(!Self.manifest(mdd: ["ok.mdd", "../x"]).isConfined(toID: "abc", isUsableFileName: Self.usable))
        #expect(!Self.manifest(css: ["a/b.css"]).isConfined(toID: "abc", isUsableFileName: Self.usable))
        #expect(!Self.manifest(js: [""]).isConfined(toID: "abc", isUsableFileName: Self.usable))
        #expect(!Self.manifest(fonts: [".."]).isConfined(toID: "abc", isUsableFileName: Self.usable))
    }

    @Test("The rule is asked about every name and decides alone")
    func ruleDecides() {
        let m = Self.manifest(mdd: ["a"], css: ["b"], js: ["c"], fonts: ["d"])
        var asked: [String] = []
        let all = m.confined(toID: "abc") { asked.append($0); return true }
        #expect(all == m)
        #expect(Set(asked) == ["main.mdx", "a", "b", "c", "d"])
        #expect(m.confined(toID: "abc") { $0 == "main.mdx" } == Self.manifest())
        #expect(m.confined(toID: "abc") { _ in false } == nil)
    }
}
