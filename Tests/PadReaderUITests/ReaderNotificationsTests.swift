import Foundation
import Testing
@testable import PadReaderUI

/// Pins the raw names and keys of the notifications between page
/// containers: stored and running code posts and observes them by these
/// exact strings.
@Suite
struct ReaderNotificationsTests {

    @Test("The notification names keep their raw values")
    func names() {
        #expect(Notification.Name.readerAppearanceDidChange.rawValue == "appearanceModeDidChange")
        #expect(Notification.Name.readerPageMovedToNewScene.rawValue == "articleMovedToNewScene")
    }

    @Test("The keys of a moved page keep their raw values")
    func keys() {
        #expect(ReaderNotificationKey.pageID == "articleId")
        #expect(ReaderNotificationKey.sourceSessionID == "sourceSessionId")
    }
}
