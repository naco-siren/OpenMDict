//
//  ReaderNotifications.swift
//  PadReaderUI
//
//  Notifications between the page containers of a reader app's windows.
//
//  Why: each window has its own page containers, and some choices reach
//  every window: the appearance chosen in one, and a page that moved from
//  one window into a new one. Apps may post or observe them by their raw
//  names, so the raw values and keys do not change.
//

import Foundation

extension Notification.Name {
    /// The user chose an appearance in a page container. The object is the
    /// chosen `AppearanceMode`; every page container shows it.
    static let readerAppearanceDidChange = Notification.Name("appearanceModeDidChange")

    /// A page opened in a new window that names the window it came from,
    /// for example after being dragged out of it. `userInfo` holds
    /// `ReaderNotificationKey.pageID` and `ReaderNotificationKey.sourceSessionID`
    /// (both String); the page container in the window the page left closes
    /// it.
    public static let readerPageMovedToNewScene = Notification.Name("articleMovedToNewScene")
}

/// The `userInfo` keys of `readerPageMovedToNewScene`.
public enum ReaderNotificationKey {
    /// The id of the page that moved.
    public static let pageID = "articleId"
    /// The persistent identifier of the scene session the page left.
    public static let sourceSessionID = "sourceSessionId"
}
