//
//  WordListViewController.swift
//  OpenMDict-iOS
//
//  OpenMDict's word list: PadReaderUI's query list over the lookup history,
//  in OpenMDict's wording, for the group or dictionary picked in the
//  sidebar. This file decides which scopes the search bar offers and which
//  session searches in each:
//  - Spelling: the session the window's two lists share, set by the
//    window's OpenMDictShellDomain
//  - Semantic: this list's own
//  - Article: this list's own, once every enabled dictionary is indexed
//
//  The Lookup Basics tutorial shows the same list with a mock session, a
//  history of its own and a sample clipboard.
//

import UIKit
import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderUI

class WordListViewController: QueryListViewController {

    /// The scopes of the search bar, by the ids of their descriptors. The
    /// list starts on spelling at every launch: the first context is set
    /// before the view loads, when only the spelling session exists.
    enum SearchScope: String {
        case spelling
        case semantic
        case article
    }

    // MARK: - State

    /// Whether the list only demonstrates looking up: its field counts as
    /// active, as it cannot be activated inside the tutorial, and its rows
    /// are never covered by an empty state.
    private let isTutorialMode: Bool

    /// What the sidebar picked, set only by `load(_:)`, which every change
    /// of group or dictionary goes through.
    ///
    /// Not read from the session: there is none on the article scope while
    /// indexing is incomplete, and one just made has no context until
    /// `load(_:)` gives it one. The scopes depend on the context, so
    /// reading it there would change the scope bar under the user.
    private var resolvedContext: SearchContext = .none

    /// The session of the spelling scope, set by OpenMDictShellDomain.
    private var spellingSession: (any LookupSessionProtocol)?

    /// Made when the semantic scope is first selected, then kept, so the
    /// scope keeps its query and rows.
    private var semanticSession: SemanticLookupSession?

    /// Made when the article scope is first selected, or stays selected,
    /// with every enabled dictionary indexed. Then kept like
    /// `semanticSession`.
    private var articleSession: ArticleLookupSession?

    private var cancellables = Set<AnyCancellable>()

    private var currentScope: SearchScope {
        currentScopeID.flatMap(SearchScope.init) ?? .spelling
    }

    // MARK: - Interface

    /// The session of the current scope, which is the one to read; nil on
    /// the article scope while indexing is incomplete.
    ///
    /// Setting it sets the spelling scope's session. On another scope it
    /// takes over when the user returns to spelling.
    var searchSession: (any LookupSessionProtocol)? {
        get { session as? any LookupSessionProtocol }
        set {
            spellingSession = newValue
            if currentScope == .spelling {
                session = newValue
            }
        }
    }

    /// Hands the group or dictionary to every session, not only the current
    /// one: each scope has to search it when the user returns to it.
    override func load(_ selection: any ScopeSelection) {
        guard let context = (selection as? OpenMDictScope)?.context else {
            assertionFailure("The word list searches groups and dictionaries only")
            return
        }
        spellingSession?.setContext(context)
        semanticSession?.setContext(context)
        articleSession?.setContext(context)
        resolvedContext = context
        contextDidChange()
        // The new context may have no dictionary enabled for article
        // search, or the first one.
        if isViewLoaded { refreshScopes() }
    }

    /// What the current session searches, not `resolvedContext`: an article
    /// opened on the article scope while it has no session counts as found
    /// in every dictionary ("all"), as one opened without a context does.
    override var recordedScope: LookupScope? {
        switch searchSession?.currentContext {
        case .dictionary(let dict): .source(dict.id)
        case .group(let group): .collection(group.id)
        case .none?, nil: .collection("all")
        }
    }

    // MARK: - Lifecycle

    /// - Parameter isTutorialMode: Whether the Lookup Basics tutorial shows
    ///   the list.
    init(isTutorialMode: Bool = false) {
        self.isTutorialMode = isTutorialMode
        super.init(
            history: isTutorialMode
                ? TutorialLookupHistory()
                : StoreBackedHistoryListProvider(
                    history: LookupHistoryService.shared,
                    sources: DictMetadataService.shared
                ),
            strings: .openMDict,
            clipboard: QueryClipboardPolicy(
                maxCharacters: 50,
                maxWords: 10,
                fixedText: isTutorialMode ? "ephemeral" : nil
            )
        )
        isAlwaysActive = isTutorialMode
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        // The master toggle's own notification, not
        // `UserDefaults.didChangeNotification`: the system writes a flurry
        // of unrelated defaults whenever a search field becomes first
        // responder.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(articleSearchToggleDidChange),
            name: .articleSearchMasterToggleDidChange,
            object: nil
        )
        // Ticks when a dictionary is enabled or disabled for article
        // search, and with every step of indexing.
        ArticleIndexService.shared.$revision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.articleIndexDidChange()
            }
            .store(in: &cancellables)
        // A group or dictionary was renamed here or on another device.
        DictionaryService.shared.$displayNameRevision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshTitle()
            }
            .store(in: &cancellables)
    }

    // MARK: - What the list shows

    override var context: QueryListContext? {
        QueryListContext(resolvedContext)
    }

    override var noContextSymbol: String { "text.book.closed" }

    override func emptyState() -> EmptyStateView.Configuration? {
        if isTutorialMode { return nil }
        // Until every enabled dictionary is indexed there is nothing to
        // search, whatever is in the field.
        if currentScope == .article && !articleScopeFullyIndexed() {
            return .compact(
                icon: "text.magnifyingglass",
                title: L10n.WordList.articleScopeComingSoonTitle,
                message: L10n.WordList.articleScopeComingSoonMessage
            )
        }
        return super.emptyState()
    }

    /// The article scope can be without a session after indexing has
    /// finished: the list then still holds what another scope found. It
    /// shows the first section of that as search results.
    override func visibleSections(of found: [QuerySection]) -> [QuerySection] {
        guard currentScope == .article, session == nil else { return super.visibleSections(of: found) }
        guard let rows = found.first?.rows, !rows.isEmpty else { return [] }
        return [.searchResults(rows.map(WordDisplayItem.init(row:)))]
    }

    /// A word without a dictionary that is sent to the spelling scope
    /// belongs there in a group only: in a dictionary it opens there, and
    /// without a context it goes into the field.
    override func rowToSelect(_ row: QueryRow) -> QueryRow {
        guard let search = row.action.searched, search.scopeID != nil else { return row }
        guard let context else {
            return QueryRow(title: row.title, symbol: row.symbol, action: .search(search.text))
        }
        guard let dictID = context.scope.sourceID else { return row }
        return QueryRow(title: row.title, sourceTitle: context.title, symbol: row.symbol,
                        action: .open(EntryReference(sourceID: dictID, key: search.text), fragment: nil))
    }

    override func contextMenuActions(for opening: QueryOpening) -> [UIAction] {
        let word = WordDisplayItem(opening: opening)

        // Create article - try to load if dictionary is ready
        var article = ArticleDisplayItem(
            word: word.word,
            dictId: word.dictId,
            dictName: word.dictName,
            contentState: .pending
        )
        if let dict = DictionaryService.shared.dict(id: word.dictId), let entry = dict.lookup(word.word) {
            article.contentState = .loaded(html: entry.article.html, css: nil)
        }

        var actions: [UIAction] = [
            UIAction(title: L10n.Articles.open, image: UIImage(systemName: "doc.text")) { _ in
                self.onOpen?(opening)
            },
        ]
        if UIApplication.shared.supportsMultipleScenes {
            actions.append(UIAction(title: L10n.Articles.openInNewWindow, image: UIImage(systemName: "square.split.2x1")) { [weak self] _ in
                let session = self?.view.window?.windowScene?.session
                SceneDelegate.openNewWindow(for: article, sourceSession: session)
            })
        }
        return actions
    }

    // MARK: - Scopes

    /// Spelling and Semantic, then Article while article search is on and
    /// the context has a dictionary the user has not disabled for it.
    /// Without one the scope could never find anything.
    override var scopes: [QueryScopeDescriptor] {
        var scopes = [
            QueryScopeDescriptor(id: SearchScope.spelling.rawValue, title: L10n.WordList.searchScopeSpelling),
            QueryScopeDescriptor(id: SearchScope.semantic.rawValue, title: L10n.WordList.searchScopeSemantic),
        ]
        if articleScopeAvailable() {
            scopes.append(QueryScopeDescriptor(id: SearchScope.article.rawValue, title: L10n.WordList.searchScopeArticle))
        }
        return scopes
    }

    override func session(for scopeID: String, replacing current: (any QuerySession)?) -> (any QuerySession)? {
        switch SearchScope(rawValue: scopeID) {
        case .spelling, nil:
            return spellingSession
        case .semantic:
            if semanticSession == nil {
                let new = SemanticLookupSession()
                if let current = current as? any LookupSessionProtocol {
                    new.setContext(current.currentContext)
                    new.updateQuery(current.currentQuery)
                }
                semanticSession = new
            }
            return semanticSession
        case .article:
            // Nothing to search until then; `emptyState()` says so.
            guard articleScopeFullyIndexed() else { return nil }
            return articleSession ?? makeArticleSession(query: current?.currentQuery ?? "")
        }
    }

    private func makeArticleSession(query: String) -> ArticleLookupSession {
        let new = ArticleLookupSession()
        new.setContext(resolvedContext)
        new.updateQuery(query)
        articleSession = new
        return new
    }

    private func refreshScopes() {
        let offered = scopes
        if offered != shownScopes {
            debugLog("WordListVC.applyScopeBarRefresh: \(shownScopes.count)→\(offered.count) scopes (ctxDicts=\(contextDictIds().count), master=\(UserDefaults.standard.articleSearchEnabled), scope=\(currentScope))")
        }
        reloadScopes()
    }

    /// Nonisolated, with a hop to the main actor: the notification center
    /// calls it on whatever thread posts, and a main-actor selector called
    /// off the main thread traps.
    @objc nonisolated private func articleSearchToggleDidChange() {
        Task { @MainActor [weak self] in
            self?.refreshScopes()
        }
    }

    private func articleIndexDidChange() {
        refreshScopes()
        guard currentScope == .article else { return }
        // The last dictionary was indexed while the user was on the scope,
        // so no change of scope brings its session.
        if articleScopeFullyIndexed(), articleSession == nil {
            session = makeArticleSession(query: navigationItem.searchController?.searchBar.text ?? "")
        }
        rebuildSections()
    }

    /// Whether article search is on and the context has at least one
    /// dictionary the user has not disabled for it.
    private func articleScopeAvailable() -> Bool {
        guard UserDefaults.standard.articleSearchEnabled else { return false }
        let service = ArticleIndexService.shared
        return contextDictIds().contains { !service.snapshot(for: $0).userExcluded }
    }

    /// Whether article search can run: it is on, and every dictionary of
    /// the context the user has not disabled for it is indexed, at least
    /// one. A disabled one may be left half indexed.
    private func articleScopeFullyIndexed() -> Bool {
        guard UserDefaults.standard.articleSearchEnabled else { return false }
        let service = ArticleIndexService.shared
        let enabled = contextDictIds().filter { !service.snapshot(for: $0).userExcluded }
        guard !enabled.isEmpty else { return false }
        return enabled.allSatisfy { service.snapshot(for: $0).state == .indexed }
    }

    private func contextDictIds() -> [String] {
        switch resolvedContext {
        case .group(let g): return g.dictionaryIds
        case .dictionary(let d): return [d.id]
        case .none: return []
        }
    }

    // MARK: - Tutorial

    /// Returns the frame of the search bar in the specified coordinate space.
    func searchBarFrame(in coordinateSpace: UIView) -> CGRect? {
        guard let searchBar = navigationItem.searchController?.searchBar else { return nil }
        return searchBar.convert(searchBar.bounds, to: coordinateSpace)
    }
}
