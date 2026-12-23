import Testing
import Foundation
@testable import PadReaderCore

// MARK: - The original, transcribed

/// `sceneStateActivity(articles:groupId:layoutMode:)` and
/// `parseSceneState(from:)` of the first app's
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Data/ViewModels/ArticleDisplayItem.swift`,
/// lines 94-135 as of commit 185c0fde, copied with their line numbers
/// at that commit.
///
/// What differs from the app:
///
/// - An article is the three strings that are saved; the app's item also
///   has a content state (pending after a restore) and an origin
///   (restored), which the tests below check on their own.
/// - `AppIdentifiers.Activity.sceneState` is written out.
/// - Line 100, `activity.title = articles.first?.word ?? "OpenMDict"`, is
///   left out: the title stays with the app.
private enum Reference {
    struct Article: Equatable {
        var word: String
        var dictId: String
        var dictName: String
    }

    static let sceneState = "io.github.naco-siren.OpenMDict.sceneState"

    static func sceneStateActivity(articles: [Article], groupId: String, layoutMode: Int) -> NSUserActivity {
        let activity = NSUserActivity(activityType: sceneState)                // 99

        let articlesData = articles.map { article -> [String: String] in      // 103
            ["word": article.word, "dictId": article.dictId, "dictName": article.dictName]   // 104
        }

        activity.userInfo = [                                                  // 107
            "articles": articlesData,
            "groupId": groupId,
            "layoutMode": layoutMode
        ]

        return activity                                                        // 113
    }

    static func parseSceneState(from activity: NSUserActivity) -> (articles: [Article], groupId: String, layoutMode: Int)? {
        guard activity.activityType == sceneState,                             // 118
              let info = activity.userInfo,                                    // 119
              let articlesData = info["articles"] as? [[String: String]] else {   // 120
            return nil
        }

        let articles = articlesData.compactMap { dict -> Article? in           // 124
            guard let word = dict["word"],                                     // 125
                  let dictId = dict["dictId"],                                 // 126
                  let dictName = dict["dictName"] else { return nil }          // 127
            return Article(word: word, dictId: dictId, dictName: dictName)     // 128
        }

        let groupId = info["groupId"] as? String ?? ""                         // 131
        let layoutMode = info["layoutMode"] as? Int ?? 0                       // 132

        return (articles, groupId, layoutMode)                                 // 134
    }
}

// MARK: - Tests

@Suite
struct SceneStateCodecTests {

    // The first app's activity type and field names. A scene saved by any
    // build of that app has exactly these.
    static let activityType = "io.github.naco-siren.OpenMDict.sceneState"

    static func keys(title: String? = nil) -> SceneStateCodec.Keys {
        SceneStateCodec.Keys(
            pages: "articles", key: "word", sourceID: "dictId", sourceTitle: "dictName",
            title: title, collectionID: "groupId", layoutMode: "layoutMode")
    }

    static let codec = SceneStateCodec(activityType: activityType, keys: keys())
    static let titledCodec = SceneStateCodec(activityType: activityType, keys: keys(title: "title"))

    static func page(_ key: String, _ sourceID: String, _ sourceTitle: String, title: String? = nil) -> PageItem {
        PageItem(entry: EntryReference(sourceID: sourceID, key: key), sourceTitle: sourceTitle, title: title)
    }

    static let twoPages = SceneState(
        pages: [page("apple", "src-1", "First"), page("pear tree", "src-2", "Second & <Third>")],
        collectionID: "col-7",
        layoutMode: 2)

    /// An activity of `type` with `userInfo`, as the system hands one back.
    static func activity(_ userInfo: [AnyHashable: Any]?, type: String = activityType) -> NSUserActivity {
        let activity = NSUserActivity(activityType: type)
        activity.userInfo = userInfo
        return activity
    }

    static func xml(_ userInfo: [AnyHashable: Any]?) throws -> String {
        let data = try PropertyListSerialization.data(fromPropertyList: try #require(userInfo), format: .xml, options: 0)
        return try #require(String(data: data, encoding: .utf8))
    }

    /// What a decoded page is, in every field.
    static func fields(_ page: PageItem) -> [String] {
        [page.id, page.entry.key, page.entry.sourceID, page.sourceTitle, page.title ?? "<nil>",
         "\(page.content)", page.resolvedFrom ?? "<nil>", "\(page.origin)"]
    }

    // MARK: Writing

    @Test("The activity has the codec's type and nothing but the user info")
    func activityShape() {
        let activity = Self.codec.activity(for: Self.twoPages)
        #expect(activity.activityType == Self.activityType)
        #expect(activity.title == nil)
        #expect(activity.userInfo?.count == 3)
    }

    @Test("Apart from type and user info the activity is as a new one")
    func nothingElseIsSet() {
        let activity = Self.codec.activity(for: Self.twoPages)
        let fresh = NSUserActivity(activityType: Self.activityType)
        #expect(activity.isEligibleForSearch == fresh.isEligibleForSearch)
        #expect(activity.isEligibleForHandoff == fresh.isEligibleForHandoff)
        #expect(activity.isEligibleForPublicIndexing == fresh.isEligibleForPublicIndexing)
        #expect(activity.requiredUserInfoKeys == fresh.requiredUserInfoKeys)
        #expect(activity.keywords == fresh.keywords)
        #expect(activity.webpageURL == fresh.webpageURL)
        #expect(activity.expirationDate == fresh.expirationDate)
        #expect(activity.needsSave == fresh.needsSave)
        #expect(activity.targetContentIdentifier == fresh.targetContentIdentifier)
        #expect(activity.persistentIdentifier == fresh.persistentIdentifier)
        #expect(activity.supportsContinuationStreams == fresh.supportsContinuationStreams)
    }

    @Test("The user info is the three fields under the first app's names")
    func goldenUserInfo() throws {
        let info = try #require(Self.codec.activity(for: Self.twoPages).userInfo)
        let golden: NSDictionary = [
            "articles": [
                ["word": "apple", "dictId": "src-1", "dictName": "First"],
                ["word": "pear tree", "dictId": "src-2", "dictName": "Second & <Third>"],
            ],
            "groupId": "col-7",
            "layoutMode": 2,
        ]
        #expect(NSDictionary(dictionary: info).isEqual(to: golden as! [AnyHashable: Any]))
        #expect(Set(info.keys.compactMap { $0 as? String }) == ["articles", "groupId", "layoutMode"])
    }

    @Test("The user info as an XML property list, to the byte")
    func goldenPropertyList() throws {
        let golden = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>articles</key>
        \t<array>
        \t\t<dict>
        \t\t\t<key>dictId</key>
        \t\t\t<string>src-1</string>
        \t\t\t<key>dictName</key>
        \t\t\t<string>First</string>
        \t\t\t<key>word</key>
        \t\t\t<string>apple</string>
        \t\t</dict>
        \t\t<dict>
        \t\t\t<key>dictId</key>
        \t\t\t<string>src-2</string>
        \t\t\t<key>dictName</key>
        \t\t\t<string>Second &amp; &lt;Third&gt;</string>
        \t\t\t<key>word</key>
        \t\t\t<string>pear tree</string>
        \t\t</dict>
        \t</array>
        \t<key>groupId</key>
        \t<string>col-7</string>
        \t<key>layoutMode</key>
        \t<integer>2</integer>
        </dict>
        </plist>

        """
        #expect(try Self.xml(Self.codec.activity(for: Self.twoPages).userInfo) == golden)
    }

    @Test("The arrangement is written as an integer and the rest as strings")
    func valueTypes() throws {
        let info = try #require(Self.codec.activity(for: Self.twoPages).userInfo)
        let layoutMode = try #require(info["layoutMode"] as? NSNumber)
        #expect(String(cString: layoutMode.objCType) == "q")
        #expect(info["groupId"] is NSString)
        let pages = try #require(info["articles"] as? [NSDictionary])
        #expect(pages.count == 2)
        for page in pages {
            #expect(page.count == 3)
            for (key, value) in page {
                #expect(key is NSString)
                #expect(value is NSString)
            }
        }
    }

    @Test("No pages, no collection and arrangement 0 are still written")
    func emptyState() throws {
        let info = try #require(
            Self.codec.activity(for: SceneState(pages: [], collectionID: "", layoutMode: 0)).userInfo)
        let golden: NSDictionary = ["articles": [[String: String]](), "groupId": "", "layoutMode": 0]
        #expect(NSDictionary(dictionary: info).isEqual(to: golden as! [AnyHashable: Any]))
        #expect(info.count == 3)
    }

    @Test("Only a page's key, source id and source title are written")
    func onlyThreeFieldsOfAPage() throws {
        let page = PageItem(
            entry: EntryReference(sourceID: "s", key: "k"), sourceTitle: "S", title: "Shown",
            content: .loaded(html: "<p>", css: "p{}"), resolvedFrom: "asked", origin: .opened)
        let info = try #require(Self.codec.activity(for: SceneState(pages: [page], collectionID: "c", layoutMode: 1)).userInfo)
        #expect(info["articles"] as? [[String: String]] == [["word": "k", "dictId": "s", "dictName": "S"]])
    }

    @Test("The same page twice is written twice, in order")
    func repeatedPages() throws {
        let state = SceneState(
            pages: [Self.page("b", "s", "S"), Self.page("a", "s", "S"), Self.page("b", "s", "S")],
            collectionID: "", layoutMode: 0)
        let info = try #require(Self.codec.activity(for: state).userInfo)
        let words = (info["articles"] as? [[String: String]])?.map { $0["word"] }
        #expect(words == ["b", "a", "b"])
    }

    // MARK: The title field

    @Test("A title is written only when the keys name the field and the page has one")
    func titleWrittenWhenBothAreThere() throws {
        let state = SceneState(
            pages: [Self.page("k1", "s", "S", title: "One"), Self.page("k2", "s", "S")],
            collectionID: "c", layoutMode: 0)

        let titled = try #require(Self.titledCodec.activity(for: state).userInfo)
        #expect(titled["articles"] as? [[String: String]] == [
            ["word": "k1", "dictId": "s", "dictName": "S", "title": "One"],
            ["word": "k2", "dictId": "s", "dictName": "S"],
        ])

        let plain = try #require(Self.codec.activity(for: state).userInfo)
        #expect(plain["articles"] as? [[String: String]] == [
            ["word": "k1", "dictId": "s", "dictName": "S"],
            ["word": "k2", "dictId": "s", "dictName": "S"],
        ])
    }

    @Test("A title is read only when the keys name the field")
    func titleReadWhenNamed() throws {
        let saved = Self.activity([
            "articles": [
                ["word": "k1", "dictId": "s", "dictName": "S", "title": "One"],
                ["word": "k2", "dictId": "s", "dictName": "S"],
            ],
            "groupId": "c",
            "layoutMode": 1,
        ])
        let titled = try #require(Self.titledCodec.state(from: saved))
        #expect(titled.pages.map(\.title) == ["One", nil])
        let plain = try #require(Self.codec.state(from: saved))
        #expect(plain.pages.map(\.title) == [nil, nil])
        #expect(plain.pages.map(\.entry.key) == ["k1", "k2"])
    }

    @Test("An empty title is a title")
    func emptyTitle() throws {
        let state = SceneState(pages: [Self.page("k", "s", "S", title: "")], collectionID: "c", layoutMode: 0)
        let info = try #require(Self.titledCodec.activity(for: state).userInfo)
        #expect(info["articles"] as? [[String: String]] == [["word": "k", "dictId": "s", "dictName": "S", "title": ""]])
        let back = try #require(Self.titledCodec.state(from: Self.activity(info)))
        #expect(back.pages.map(\.title) == [""])
    }

    @Test("A state with titles comes back with them")
    func titledRoundTrip() throws {
        let state = SceneState(
            pages: [Self.page("k1", "s", "S", title: "One"), Self.page("k2", "t", "T")],
            collectionID: "c", layoutMode: 3)
        let back = try #require(Self.titledCodec.state(from: Self.titledCodec.activity(for: state)))
        #expect(back.pages.map(Self.fields) == [
            ["s:k1", "k1", "s", "S", "One", "pending", "<nil>", "restored"],
            ["t:k2", "k2", "t", "T", "<nil>", "pending", "<nil>", "restored"],
        ])
        #expect(back.collectionID == "c")
        #expect(back.layoutMode == 3)
    }

    // MARK: Reading

    @Test("A saved scene reads back as pending, restored pages in their order")
    func readsSavedScene() throws {
        let saved = Self.activity([
            "articles": [
                ["word": "apple", "dictId": "src-1", "dictName": "First"],
                ["word": "pear tree", "dictId": "src-2", "dictName": "Second"],
            ],
            "groupId": "col-7",
            "layoutMode": 2,
        ])
        let state = try #require(Self.codec.state(from: saved))
        #expect(state.pages.map(Self.fields) == [
            ["src-1:apple", "apple", "src-1", "First", "<nil>", "pending", "<nil>", "restored"],
            ["src-2:pear tree", "pear tree", "src-2", "Second", "<nil>", "pending", "<nil>", "restored"],
        ])
        #expect(state.collectionID == "col-7")
        #expect(state.layoutMode == 2)
    }

    @Test("A scene that went through a property list reads the same", arguments: [
        PropertyListSerialization.PropertyListFormat.binary, .xml,
    ])
    func readsAfterPropertyList(format: PropertyListSerialization.PropertyListFormat) throws {
        let written = try #require(Self.codec.activity(for: Self.twoPages).userInfo)
        let data = try PropertyListSerialization.data(fromPropertyList: written, format: format, options: 0)
        let read = try #require(
            try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [AnyHashable: Any])
        let state = try #require(Self.codec.state(from: Self.activity(read)))
        #expect(state == Self.twoPages)
        #expect(state.pages.map(\.origin) == [.restored, .restored])
    }

    @Test("An activity of another type carries no state")
    func otherType() {
        let info = Self.codec.activity(for: Self.twoPages).userInfo
        #expect(Self.codec.state(from: Self.activity(info, type: "io.github.naco-siren.OpenMDict.viewArticle")) == nil)
        #expect(Self.codec.state(from: Self.activity(info, type: Self.activityType + " ")) == nil)
        #expect(Self.codec.state(from: Self.activity(info, type: Self.activityType)) != nil)
    }

    @Test("The type is compared exactly")
    func typeInAnotherCase() {
        let info = Self.codec.activity(for: Self.twoPages).userInfo
        #expect(Self.codec.state(from: Self.activity(info, type: Self.activityType.uppercased())) == nil)
    }

    /// A user activity never reports a missing user info: a new one, and
    /// one whose user info was set to nil, both report an empty one. The
    /// codec's check for a missing user info can therefore not be reached
    /// with a real activity; what is pinned here is the empty one.
    @Test("A new activity, whose user info is empty, carries no state")
    func emptyUserInfo() {
        let fresh = NSUserActivity(activityType: Self.activityType)
        #expect(fresh.userInfo?.isEmpty == true)
        #expect(Self.codec.state(from: fresh) == nil)
        #expect(Self.activity(nil).userInfo?.isEmpty == true)
        #expect(Self.codec.state(from: Self.activity(nil)) == nil)
    }

    /// Line 120: the pages must be a list of sets of string fields, as a
    /// whole. One field of another kind anywhere drops the whole state.
    @Test("Pages that are missing or not all strings carry no state")
    func unreadablePages() {
        let good = ["word": "k", "dictId": "s", "dictName": "S"]
        let cases: [[AnyHashable: Any]] = [
            [:],
            ["groupId": "c", "layoutMode": 1],
            ["articles": "k", "groupId": "c", "layoutMode": 1],
            ["articles": 3, "groupId": "c", "layoutMode": 1],
            ["articles": ["k"], "groupId": "c", "layoutMode": 1],
            ["articles": good, "groupId": "c", "layoutMode": 1],
            ["articles": [good, ["word": "k", "dictId": "s", "dictName": 5]], "groupId": "c", "layoutMode": 1],
            ["articles": [good, ["word": "k", "dictId": "s", "dictName": "S", "extra": 5]], "groupId": "c", "layoutMode": 1],
            ["Articles": [good], "groupId": "c", "layoutMode": 1],
        ]
        for (index, info) in cases.enumerated() {
            #expect(Self.codec.state(from: Self.activity(info)) == nil, "case \(index)")
        }
    }

    @Test("An empty list of pages is a state without pages")
    func noPages() throws {
        let state = try #require(Self.codec.state(from: Self.activity(["articles": [[String: String]]()])))
        #expect(state == SceneState(pages: [], collectionID: "", layoutMode: 0))
    }

    @Test("A page that lacks one of its three fields is left out; the others keep their order")
    func incompletePages() throws {
        let saved = Self.activity([
            "articles": [
                ["word": "first", "dictId": "s", "dictName": "S"],
                ["dictId": "s", "dictName": "S"],
                ["word": "no source", "dictName": "S"],
                ["word": "no source title", "dictId": "s"],
                [String: String](),
                ["Word": "wrong case", "dictId": "s", "dictName": "S"],
                ["word": "", "dictId": "", "dictName": ""],
                ["word": "last", "dictId": "s", "dictName": "S", "extra": "ignored"],
            ],
            "groupId": "c",
            "layoutMode": 1,
        ])
        let state = try #require(Self.codec.state(from: saved))
        #expect(state.pages.map(\.entry.key) == ["first", "", "last"])
        #expect(state.pages.map(\.id) == ["s:first", ":", "s:last"])

        // With every page left out, the collection and the arrangement
        // are still read.
        let noneLeft = Self.activity(["articles": [["word": "k"]], "groupId": "c", "layoutMode": 2])
        #expect(Self.codec.state(from: noneLeft) == SceneState(pages: [], collectionID: "c", layoutMode: 2))
    }

    @Test("A collection id that is missing or no string reads as empty")
    func collectionIDFallback() throws {
        let pages = [["word": "k", "dictId": "s", "dictName": "S"]]
        let cases: [(Any?, String)] = [
            ("col", "col"), ("", ""), (nil, ""), (7, ""), (["col"], ""), (NSNull(), ""),
        ]
        for (value, expected) in cases {
            var info: [AnyHashable: Any] = ["articles": pages, "layoutMode": 1]
            if let value { info["groupId"] = value }
            let state = try #require(Self.codec.state(from: Self.activity(info)))
            #expect(state.collectionID == expected, "\(String(describing: value))")
            #expect(state.pages.count == 1)
            #expect(state.layoutMode == 1)
        }
    }

    @Test("An arrangement that is missing or no integer reads as 0; any integer is kept")
    func layoutModeFallback() throws {
        let pages = [["word": "k", "dictId": "s", "dictName": "S"]]
        let cases: [(Any?, Int)] = [
            (0, 0), (1, 1), (2, 2), (3, 3),
            // No arrangement has these values; they are kept all the same.
            (99, 99), (-1, -1), (Int.max, Int.max), (Int.min, Int.min),
            (nil, 0), ("2", 0), (2.5, 0), ([2], 0), (NSNull(), 0),
        ]
        for (value, expected) in cases {
            var info: [AnyHashable: Any] = ["articles": pages, "groupId": "c"]
            if let value { info["layoutMode"] = value }
            let state = try #require(Self.codec.state(from: Self.activity(info)))
            #expect(state.layoutMode == expected, "\(String(describing: value))")
            #expect(state.collectionID == "c")
        }
    }

    /// What the system hands back are number objects, and `as? Int`
    /// accepts every one that holds a whole number.
    @Test("A number object reads as the integer it converts to, else as 0")
    func numberObjects() throws {
        let pages = [["word": "k", "dictId": "s", "dictName": "S"]]
        let cases: [(NSNumber, Int)] = [
            (NSNumber(value: 3.0), 3), (NSNumber(value: true), 1), (NSNumber(value: false), 0),
            (NSNumber(value: 2.5), 0), (NSNumber(value: Int32(2)), 2),
        ]
        for (value, expected) in cases {
            let state = try #require(Self.codec.state(from: Self.activity(["articles": pages, "layoutMode": value])))
            #expect(state.layoutMode == expected, "\(value)")
        }
    }

    @Test("Fields the keys do not name are ignored")
    func unknownFields() throws {
        let saved = Self.activity([
            "articles": [["word": "k", "dictId": "s", "dictName": "S"]],
            "groupId": "c",
            "layoutMode": 1,
            "future": ["anything": 1],
        ])
        let state = try #require(Self.codec.state(from: saved))
        #expect(state == SceneState(pages: [Self.page("k", "s", "S")], collectionID: "c", layoutMode: 1))
    }

    @Test("Other names for the fields are used as given")
    func otherNames() throws {
        let other = SceneStateCodec(
            activityType: "example.scene",
            keys: SceneStateCodec.Keys(
                pages: "p", key: "k", sourceID: "s", sourceTitle: "n", title: "t", collectionID: "c", layoutMode: "m"))
        let state = SceneState(pages: [Self.page("key", "src", "Name", title: "Title")], collectionID: "col", layoutMode: 4)
        let activity = other.activity(for: state)
        #expect(activity.activityType == "example.scene")
        let golden: NSDictionary = ["p": [["k": "key", "s": "src", "n": "Name", "t": "Title"]], "c": "col", "m": 4]
        #expect(NSDictionary(dictionary: try #require(activity.userInfo)).isEqual(to: golden as! [AnyHashable: Any]))
        #expect(other.state(from: activity)?.pages.map(Self.fields) == [
            ["src:key", "key", "src", "Name", "Title", "pending", "<nil>", "restored"],
        ])
        // The first app's codec reads nothing from it, and the other way round.
        #expect(Self.codec.state(from: activity) == nil)
        #expect(other.state(from: Self.codec.activity(for: state)) == nil)
    }

    #if os(macOS)
    @Test("Equal field names stop the program")
    func equalNames() async {
        await #expect(processExitsWith: .failure) {
            _ = SceneStateCodec.Keys(
                pages: "a", key: "k", sourceID: "s", sourceTitle: "n", title: nil, collectionID: "a", layoutMode: "m")
        }
        await #expect(processExitsWith: .failure) {
            _ = SceneStateCodec.Keys(
                pages: "a", key: "k", sourceID: "s", sourceTitle: "n", title: nil, collectionID: "c", layoutMode: "a")
        }
        await #expect(processExitsWith: .failure) {
            _ = SceneStateCodec.Keys(
                pages: "p", key: "k", sourceID: "s", sourceTitle: "n", title: nil, collectionID: "a", layoutMode: "a")
        }
        await #expect(processExitsWith: .failure) {
            _ = SceneStateCodec.Keys(
                pages: "p", key: "k", sourceID: "s", sourceTitle: "n", title: "k", collectionID: "c", layoutMode: "m")
        }
        await #expect(processExitsWith: .failure) {
            _ = SceneStateCodec.Keys(
                pages: "p", key: "k", sourceID: "s", sourceTitle: "s", title: nil, collectionID: "c", layoutMode: "m")
        }
    }
    #endif

    // MARK: - Against the original

    static let sampleStrings = ["", "a", " pear tree ", "naïve", "字", "<&>\"'", "line\nbreak", "😀"]

    /// States that cover no page, one page, repeated pages and every
    /// sample string in every field, with arrangements in and out of
    /// range.
    private static func sampleStates() -> [(articles: [Reference.Article], groupId: String, layoutMode: Int)] {
        var lists: [[Reference.Article]] = [[]]
        for word in sampleStrings {
            for source in sampleStrings {
                lists.append([Reference.Article(word: word, dictId: source, dictName: source + word)])
            }
        }
        let all = sampleStrings.map { Reference.Article(word: $0, dictId: "s" + $0, dictName: "S") }
        lists.append(all)
        lists.append(all + all.reversed())
        var result: [(articles: [Reference.Article], groupId: String, layoutMode: Int)] = []
        for (index, articles) in lists.enumerated() {
            for layoutMode in [0, 1, 2, 3, -1, 99, Int.max] {
                result.append((articles, sampleStrings[index % sampleStrings.count], layoutMode))
            }
        }
        return result
    }

    @Test("What the codec writes is what the original wrote, and each reads the other's")
    func matchesOriginal() throws {
        var compared = 0
        for sample in Self.sampleStates() {
            let state = SceneState(
                pages: sample.articles.map { Self.page($0.word, $0.dictId, $0.dictName) },
                collectionID: sample.groupId, layoutMode: sample.layoutMode)
            let old = Reference.sceneStateActivity(
                articles: sample.articles, groupId: sample.groupId, layoutMode: sample.layoutMode)
            let new = Self.codec.activity(for: state)

            #expect(new.activityType == old.activityType)
            let oldInfo = try #require(old.userInfo)
            let newInfo = try #require(new.userInfo)
            #expect(NSDictionary(dictionary: newInfo).isEqual(to: oldInfo))
            #expect(try Self.xml(newInfo) == Self.xml(oldInfo))

            // The original's save through the codec's read, and the reverse.
            let fromOld = try #require(Self.codec.state(from: old))
            #expect(fromOld == state)
            #expect(fromOld.pages.allSatisfy { $0.origin == .restored && $0.title == nil && $0.resolvedFrom == nil })
            let byOld = try #require(Reference.parseSceneState(from: new))
            #expect(byOld.articles == sample.articles)
            #expect(byOld.groupId == sample.groupId)
            #expect(byOld.layoutMode == sample.layoutMode)
            compared += 1
        }
        // 1 + 64 + 2 lists of pages, 7 arrangements each.
        #expect(compared == 67 * 7)
    }

    @Test("Damaged user info reads through the codec as it did through the original")
    func matchesOriginalOnDamagedInput() {
        let good = ["word": "k", "dictId": "s", "dictName": "S"]
        let pageLists: [Any?] = [
            nil, "k", 3, ["k"], good, [[String: String]](), [good], [good, ["word": "k"]],
            [good, ["word": "k", "dictId": "s", "dictName": 5]], [["dictId": "s", "dictName": "S"], good],
        ]
        let collectionIDs: [Any?] = [nil, "c", "", 7, ["c"]]
        let layoutModes: [Any?] = [nil, 0, 2, 99, -1, "2", 2.5, [2]]
        let types = [Self.activityType, "other"]
        var compared = 0
        var readable = 0
        for type in types {
            for pages in pageLists {
                for collectionID in collectionIDs {
                    for layoutMode in layoutModes {
                        var info: [AnyHashable: Any] = [:]
                        if let pages { info["articles"] = pages }
                        if let collectionID { info["groupId"] = collectionID }
                        if let layoutMode { info["layoutMode"] = layoutMode }
                        let activity = Self.activity(info, type: type)
                        let old = Reference.parseSceneState(from: activity)
                        let new = Self.codec.state(from: activity)
                        compared += 1
                        #expect((old == nil) == (new == nil))
                        if let old, let new {
                            readable += 1
                            #expect(new.pages.map { Reference.Article(word: $0.entry.key, dictId: $0.entry.sourceID, dictName: $0.sourceTitle) } == old.articles)
                            #expect(new.collectionID == old.groupId)
                            #expect(new.layoutMode == old.layoutMode)
                        }
                    }
                }
            }
        }
        #expect(compared == 2 * 10 * 5 * 8)
        // Of the ten page values, four are lists of string fields.
        #expect(readable == 4 * 5 * 8)
    }
}
