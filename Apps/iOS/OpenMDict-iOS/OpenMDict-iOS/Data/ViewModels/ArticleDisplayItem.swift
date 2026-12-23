//
//  ArticleDisplayItem.swift
//  OpenMDict-iOS
//
//  ViewModel for article cells with support for pending/loaded states
//

import CoreSpotlight
import Foundation
import OpenMDictKit
import PadReaderCore
import UIKit

// MARK: - Article Item

/// An article is the framework's page item: the pending/loaded state, why it
/// is open, and the equality the article lists rely on all live there.
typealias ArticleContentState = PageContent
typealias ArticleOrigin = PageOrigin
typealias ArticleDisplayItem = PageItem

/// The article vocabulary over a page item. Nonisolated because these are
/// pure data members that nonisolated helpers read and build.
nonisolated extension PageItem {

    /// Creates an article with the key as its title.
    init(word: String, dictId: String, dictName: String, contentState: PageContent = .pending,
         resolvedFrom: String? = nil, origin: PageOrigin = .opened) {
        self.init(entry: EntryReference(sourceID: dictId, key: word), sourceTitle: dictName, title: nil,
                  content: contentState, resolvedFrom: resolvedFrom, origin: origin)
    }

    /// The key the article is of. Bookmarks, lookup counts and history are
    /// kept under it.
    var word: String { entry.key }
    var dictId: String { entry.sourceID }
    var dictName: String { sourceTitle }

    var contentState: PageContent {
        get { content }
        set { content = newValue }
    }

    /// The header title: the key, or "query → key" for a fallback hit
    /// (`MDictWordEntry.fallback`), as the Action Extension does.
    var displayWord: String { displayTitle }
}

// MARK: - Handoff Support

extension ArticleDisplayItem {
    
    var userActivity: NSUserActivity {
        let activity = NSUserActivity(activityType: AppIdentifiers.Activity.viewArticle)
        activity.title = word
        activity.userInfo = ["id": id, "word": word, "dictId": dictId, "dictName": dictName]
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = true
        activity.isEligibleForPrediction = true
        activity.persistentIdentifier = id

        // Rich attributes for Spotlight search results and Siri suggestions
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = word
        attributes.contentDescription = dictName
        attributes.keywords = [word, dictName]
        activity.contentAttributeSet = attributes

        return activity
    }
    
    /// Create from NSUserActivity (state restoration / handoff)
    /// Content will be in pending state - needs to be loaded after dictionary is ready
    static func from(userActivity: NSUserActivity) -> ArticleDisplayItem? {
        guard userActivity.activityType == AppIdentifiers.Activity.viewArticle,
              let info = userActivity.userInfo,
              let word = info["word"] as? String,
              let dictId = info["dictId"] as? String,
              let dictName = info["dictName"] as? String else { return nil }
        return ArticleDisplayItem(
            word: word,
            dictId: dictId,
            dictName: dictName,
            contentState: .pending
        )
    }
}

// MARK: - Scene State Restoration

extension SceneStateCodec {

    /// The activity type and field names of a saved scene. The system hands
    /// a saved scene back to whichever build runs next, so none of these
    /// names may change. An article is saved as its word and its
    /// dictionary's id and name; it has no title of its own to save.
    static let openMDict = SceneStateCodec(
        activityType: AppIdentifiers.Activity.sceneState,
        keys: Keys(
            pages: "articles",
            key: "word",
            sourceID: "dictId",
            sourceTitle: "dictName",
            title: nil,
            collectionID: "groupId",
            layoutMode: "layoutMode"
        )
    )
}

extension ArticleDisplayItem {

    /// Create scene state activity with multiple articles
    static func sceneStateActivity(
        articles: [ArticleDisplayItem],
        groupId: String,
        layoutMode: Int
    ) -> NSUserActivity {
        let activity = SceneStateCodec.openMDict.activity(
            for: SceneState(pages: articles, collectionID: groupId, layoutMode: layoutMode)
        )
        activity.title = articles.first?.word ?? "OpenMDict"
        return activity
    }

    /// Parse scene state from activity. The articles come back pending and
    /// marked as restored.
    static func parseSceneState(from activity: NSUserActivity) -> (articles: [ArticleDisplayItem], groupId: String, layoutMode: Int)? {
        guard let state = SceneStateCodec.openMDict.state(from: activity) else { return nil }
        return (state.pages, state.collectionID, state.layoutMode)
    }
}

// MARK: - Factory (MainActor required for MDict access)

extension ArticleDisplayItem {
    
    /// Create from MDictLookupResult.
    /// Uses `preferredTitle` (userDisplayName → extractedTitle → metadata.title
    /// → originalFileName → id) so dicts without an MDX header title still
    /// get a human-readable name in the article header.
    /// - Parameter query: The word looked up; kept as `resolvedFrom` when
    ///   a fallback found the entry.
    @MainActor
    init(from result: MDictLookupResult, query: String? = nil) {
        self.init(from: result.entry, dict: result.dict, query: query)
    }

    /// Create from MDict and entry.
    /// Uses `preferredTitle` for the same reason as `init(from: MDictLookupResult)`.
    /// - Parameter query: The word looked up; kept as `resolvedFrom` when
    ///   a fallback found the entry.
    @MainActor
    init(from entry: MDictWordEntry, dict: MDict, css: String? = nil, query: String? = nil) {
        self.init(
            word: entry.key,
            dictId: dict.id,
            dictName: dict.preferredTitle,
            contentState: .loaded(html: entry.article.html, css: css),
            resolvedFrom: entry.fallback == nil ? nil : query
        )
    }
    
    /// Create pending article (for state restoration or entry:// links when dict not loaded)
    static func pending(word: String, dictId: String, dictName: String,
                        origin: ArticleOrigin = .opened) -> ArticleDisplayItem {
        ArticleDisplayItem(word: word, dictId: dictId, dictName: dictName, contentState: .pending, origin: origin)
    }
}

// MARK: - Status Placeholder

/// The placeholder shown for a page that ends without content because of its
/// dictionary: the same line History, Bookmarks and the sidebar show.
struct ArticleStatusPlaceholder {
    let symbol: String
    let message: String

    init(_ article: ArticleDisplayItem) {
        let status: String
        switch article.contentState {
        case .loadFailed:
            symbol = "exclamationmark.triangle"
            status = L10n.Sidebar.dictionaryNotLoaded
        default:
            symbol = "questionmark.folder"
            status = L10n.dictUnavailable
        }
        message = article.dictName.isEmpty ? status : "\(article.dictName) · \(status)"
    }
}
