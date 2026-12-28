//
//  SceneStateCodec.swift
//  PadReaderCore
//
//  What a window saves about itself, and its form as a user activity.
//
//  The system keeps one user activity per window while the app is not
//  running and hands it back when the window is rebuilt. What a build
//  writes there, a later build must still read, so the activity's type and
//  the names of its fields never change for an app once it has shipped.
//  They are the app's: the codec is made with them and holds no name of
//  its own.
//
//  The codec only converts. Which pages, collection and arrangement a
//  window saves, and what it does with the ones it reads back, is the
//  shell's business.
//

import Foundation

/// What a window saves about itself.
public struct SceneState: Equatable, Sendable {

    /// The open pages, front to back.
    public let pages: [PageItem]

    /// The id of the collection the user searches in; empty when none is
    /// saved.
    public let collectionID: String

    /// The raw value of the pages' arrangement. It is kept as saved, also
    /// when no arrangement has that value.
    public let layoutMode: Int

    public init(pages: [PageItem], collectionID: String, layoutMode: Int) {
        self.pages = pages
        self.collectionID = collectionID
        self.layoutMode = layoutMode
    }
}

/// Converts a `SceneState` to a user activity of one type and back.
public struct SceneStateCodec: Sendable {

    /// The names of the fields in the activity's user info.
    ///
    /// The user info has three fields: the pages, the collection id and
    /// the arrangement. The pages are a list with one set of fields per
    /// page.
    public struct Keys: Sendable {
        let pages: String
        let key: String
        let sourceID: String
        let sourceTitle: String
        let title: String?
        let collectionID: String
        let layoutMode: String

        /// The three names of the user info must differ from each other,
        /// and so must the names of a page's fields; equal names are a
        /// programming error and stop the program here.
        ///
        /// - Parameters:
        ///   - pages: The list of pages.
        ///   - key: A page's key in its source.
        ///   - sourceID: The id of a page's source.
        ///   - sourceTitle: The display name of a page's source.
        ///   - title: A page's own title, for an app whose keys are not
        ///     titles. With `nil` titles are neither written nor read.
        ///   - collectionID: The collection id.
        ///   - layoutMode: The arrangement's raw value.
        public init(
            pages: String,
            key: String,
            sourceID: String,
            sourceTitle: String,
            title: String?,
            collectionID: String,
            layoutMode: String
        ) {
            let pageFields = [key, sourceID, sourceTitle] + (title.map { [$0] } ?? [])
            precondition(Set([pages, collectionID, layoutMode]).count == 3, "The user info's field names must differ")
            precondition(Set(pageFields).count == pageFields.count, "A page's field names must differ")
            self.pages = pages
            self.key = key
            self.sourceID = sourceID
            self.sourceTitle = sourceTitle
            self.title = title
            self.collectionID = collectionID
            self.layoutMode = layoutMode
        }
    }

    let activityType: String
    let keys: Keys

    /// - Parameters:
    ///   - activityType: The type of the activities this codec writes, and
    ///     the only type it reads.
    ///   - keys: The names of the fields.
    public init(activityType: String, keys: Keys) {
        self.activityType = activityType
        self.keys = keys
    }

    /// A new activity of the codec's type that carries `state`.
    ///
    /// Each page is written as its key, its source's id and its source's
    /// title, all strings. A page's own title is written as a fourth
    /// string only when the keys name a title field and the page has a
    /// title. Nothing else of a page is saved. The collection id is
    /// written as a string and the arrangement as an integer, always.
    ///
    /// Only the type and the user info are set; the activity's title and
    /// everything else are the caller's.
    public func activity(for state: SceneState) -> NSUserActivity {
        let activity = NSUserActivity(activityType: activityType)
        let pages = state.pages.map { page -> [String: String] in
            var fields = [
                keys.key: page.entry.key,
                keys.sourceID: page.entry.sourceID,
                keys.sourceTitle: page.sourceTitle,
            ]
            if let titleKey = keys.title, let title = page.title {
                fields[titleKey] = title
            }
            return fields
        }
        activity.userInfo = [
            keys.pages: pages,
            keys.collectionID: state.collectionID,
            keys.layoutMode: state.layoutMode,
        ]
        return activity
    }

    /// The state `activity` carries, or `nil` when it carries none: its
    /// type is not the codec's, it has no user info, or the pages field is
    /// missing or is not a list of sets of string fields.
    ///
    /// - A page that lacks its key, its source's id or its source's title
    ///   is left out; the others keep their order. Fields the keys do not
    ///   name are ignored.
    /// - Every page comes back waiting for its content and marked as
    ///   restored, with its own title when the keys name a title field
    ///   and the page has that field.
    /// - A collection id that is missing or not a string reads as the
    ///   empty string.
    /// - An arrangement that is missing, or whose value does not convert
    ///   to `Int`, reads as 0. A number object converts when it holds a
    ///   whole number in range: a stored real 3 reads as 3, a stored
    ///   Boolean as 0 or 1.
    public func state(from activity: NSUserActivity) -> SceneState? {
        guard activity.activityType == activityType,
              let info = activity.userInfo,
              let saved = info[keys.pages] as? [[String: String]] else {
            return nil
        }
        let pages = saved.compactMap { fields -> PageItem? in
            guard let key = fields[keys.key],
                  let sourceID = fields[keys.sourceID],
                  let sourceTitle = fields[keys.sourceTitle] else { return nil }
            return PageItem(
                entry: EntryReference(sourceID: sourceID, key: key),
                sourceTitle: sourceTitle,
                title: keys.title.flatMap { fields[$0] },
                content: .pending,
                origin: .restored
            )
        }
        return SceneState(
            pages: pages,
            collectionID: info[keys.collectionID] as? String ?? "",
            layoutMode: info[keys.layoutMode] as? Int ?? 0
        )
    }
}
