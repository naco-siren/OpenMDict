//
//  ArticlesViewController.swift
//  OpenMDict-iOS
//
//  Multi-article browser for regular mode (iPad)
//  Passive View - receives data from Container, sends callbacks up
//

import Combine
import UIKit
import WebKit
import PadReaderCore
import PadReaderData
import PadReaderUI

// MARK: - Delegate

protocol ArticlesViewControllerDelegate: AnyObject {
    func articlesViewController(_ vc: ArticlesViewController, didCloseArticle article: ArticleDisplayItem)
    func articlesViewController(_ vc: ArticlesViewController, didSelectArticle article: ArticleDisplayItem)
    func articlesViewController(_ vc: ArticlesViewController, didRequestFocusOn article: ArticleDisplayItem)
    func articlesViewController(_ vc: ArticlesViewController, didRequestJumpSearch word: String, inDict dictId: String)
    func articlesViewController(_ vc: ArticlesViewController, didRequestNewWindow article: ArticleDisplayItem)
}

// MARK: - Articles View Controller

class ArticlesViewController: UIViewController {
    
    private let instanceID = UUID().uuidString.prefix(8)
    
    private var lastKnownSafeAreaTop: CGFloat = -1
    /// The collection view size seen at the last layout pass. The columns and
    /// list sections size their pages in points from the height, and the grid
    /// picks its column count from the width; iOS 17 does not ask for the
    /// sections again when only the bounds change (rotation, Split View), so
    /// the layout is invalidated whenever the size differs.
    private var lastLayoutSize: CGSize = .zero

    weak var delegate: ArticlesViewControllerDelegate?
    
    /// Delegate for handling entry:// links from cells
    weak var cellDelegate: ArticleCellDelegate?
    
    // MARK: - Internal State (view-rendering only, not source of truth)

    private var bookmarkCancellable: AnyCancellable?
    private var lookupHistoryCancellable: AnyCancellable?
    private var enhanceCancellable: AnyCancellable?
    private var articles: [ArticleDisplayItem] = []
    private var layoutMode: ArticleLayoutMode = .columns
    /// Lazy-init from the persisted regular-trait zoom.  The cell
    /// registration closure already calls `cell.setZoomLevel(self.zoomLevel)`
    /// for every dequeued cell, so seeding the right initial value here
    /// makes freshly-built cells (cold start, scroll-induced dequeue,
    /// article-list rebuild) render at the user's last-used level.
    /// Subsequent updates arrive via `setZoomLevel(_:)` from
    /// DetailContainerVC.applyZoom().
    private lazy var zoomLevel: Int = pageEnvironment.initialZoomLevel(for: .grid)

    // Track cell that needs to present find after context menu dismisses
    private var pendingFindIndexPath: IndexPath?

    /// Current JS highlight keyword from the DetailContainerVC search bar.
    /// Stored so off-screen cells can apply it when scrolling into view.
    private var currentHighlightKeyword: String?
    
    // MARK: - Collection View
    
    private lazy var collectionView: UICollectionView = {
        let cv = UICollectionView(frame: .zero, collectionViewLayout: createLayout(for: layoutMode))
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.contentInsetAdjustmentBehavior = .never
        cv.backgroundColor = .systemGroupedBackground
        cv.delegate = self
        return cv
    }()
    
    private var pageControl: UIPageControl?
     
    private var dataSource: UICollectionViewDiffableDataSource<Int, ArticleDisplayItem>!
    
    private lazy var emptyView: PagePlaceholderView = {
        let v = PagePlaceholderView.empty(symbol: self.symbols.empty, message: self.strings.emptyMessage)
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()
    
    /// Get effective safe area, falling back to parent's safe area if ours is 0.
    /// This handles the edge case where child VC is created during trait transition
    /// and its safe area never propagates from parent.
    private var effectiveSafeAreaTop: CGFloat {
        let myTop = view.safeAreaInsets.top
        if myTop > 0 { return myTop }
        // Fallback to parent's safe area
        let parentTop = parent?.view.safeAreaInsets.top ?? 0
        return parentTop
    }
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        debugLog("📐 [\(instanceID)] ArticlesVC.viewDidLoad - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")
        
        view.backgroundColor = .systemGroupedBackground
        setupCollectionView()
        view.addSubview(emptyView)

        // Refresh bookmark icon state when bookmarks change
        bookmarkCancellable = pageEnvironment.annotations.bookmarkChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.bookmarksDidChange()
            }

        // Refresh lookup count when lookup history changes
        lookupHistoryCancellable = pageEnvironment.annotations.openCountChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.lookupCountsDidChange()
            }

        // Apply each visible page's enhance strength again when strengths change
        enhanceCancellable = pageEnvironment.annotations.enhanceStrengthChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshDarkModeEnhance()
            }

        // Initialize paging for default mode
        collectionView.isPagingEnabled = (layoutMode == .list)
        
        NSLayoutConstraint.activate([
            emptyView.topAnchor.constraint(equalTo: view.topAnchor),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        updateEmptyState()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        debugLog("📐 [\(instanceID)] ArticlesVC.viewWillAppear - safeArea: \(view.safeAreaInsets), view.frame: \(view.frame), cv.frame: \(collectionView.frame)")
        debugLog("📐 [\(instanceID)] ArticlesVC.viewWillAppear - contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue)")
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        debugLog("📐 [\(instanceID)] ArticlesVC.viewDidAppear - safeArea: \(view.safeAreaInsets), view.frame: \(view.frame), cv.frame: \(collectionView.frame)")
        debugLog("📐 [\(instanceID)] ArticlesVC.viewDidAppear - cv.contentInset: \(collectionView.contentInset), cv.adjustedContentInset: \(collectionView.adjustedContentInset)")
        debugLog("📐 [\(instanceID)] ArticlesVC.viewDidAppear - cv.contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue)")
        // Log first visible cell position if any
        if let firstCell = collectionView.visibleCells.first {
            debugLog("📐 [\(instanceID)] ArticlesVC.viewDidAppear - firstCell.frame: \(firstCell.frame)")
        }
        
        // Final safety check: if safe area is still 0 but we're in a nav controller, force layout rebuild
        // This handles edge cases where safe area propagation is delayed during trait transitions
        if view.safeAreaInsets.top == 0 && parent?.navigationController != nil {
            DispatchQueue.main.async { [weak self] in
                self?.checkAndFixSafeAreaLayout()
            }
        }
    }
    
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        debugLog("📐 [\(instanceID)] ArticlesVC.viewSafeAreaInsetsDidChange - safeArea: \(view.safeAreaInsets)")
        
        // Force layout recalculation when safe area changes
        collectionView.collectionViewLayout.invalidateLayout()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        debugLog("📐 [\(instanceID)] ArticlesVC.viewDidLayoutSubviews - safeArea: \(view.safeAreaInsets), view.frame: \(view.frame), cv.frame: \(collectionView.frame)")
        debugLog("📐 [\(instanceID)] ArticlesVC.viewDidLayoutSubviews - contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue), adjustedContentInset: \(collectionView.adjustedContentInset)")
        
        // Detect safe area changes - viewSafeAreaInsetsDidChange may not be called
        // when ArticlesVC is added as child during trait transition
        let currentSafeAreaTop = view.safeAreaInsets.top
        if currentSafeAreaTop != lastKnownSafeAreaTop {
            debugLog("📐 [\(instanceID)] Safe area changed: \(lastKnownSafeAreaTop) → \(currentSafeAreaTop), invalidating layout")
            lastKnownSafeAreaTop = currentSafeAreaTop

            // Must recreate layout, not just invalidate - invalidateLayout doesn't always reposition cells
            let newLayout = createLayout(for: layoutMode)
            collectionView.setCollectionViewLayout(newLayout, animated: false)
            lastLayoutSize = collectionView.bounds.size
        }

        let size = collectionView.bounds.size
        if size != lastLayoutSize {
            debugLog("📐 [\(instanceID)] Size changed: \(lastLayoutSize) → \(size), invalidating layout")
            lastLayoutSize = size
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }
    
    /// Check if safe area has updated and fix layout if needed
    private func checkAndFixSafeAreaLayout() {
        let currentSafeArea = view.safeAreaInsets.top
        if currentSafeArea != lastKnownSafeAreaTop && currentSafeArea > 0 {
            debugLog("📐 [\(instanceID)] checkAndFixSafeAreaLayout - safe area now \(currentSafeArea), was \(lastKnownSafeAreaTop)")
            lastKnownSafeAreaTop = currentSafeArea
            let newLayout = createLayout(for: layoutMode)
            collectionView.setCollectionViewLayout(newLayout, animated: false)
        }
    }
    
    // MARK: - Collection View Setup
    
    private func setupCollectionView() {
        // Only allow cell selection in Grid mode
        collectionView.allowsSelection = (layoutMode == .grid)
        
        view.addSubview(collectionView)
        // ORIGINAL: view.topAnchor (no safe area)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        debugLog("📐 [\(instanceID)] ArticlesVC.setupCollectionView - contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue)")
        
        // Cell registration
        let environment = pageEnvironment
        let cellReg = UICollectionView.CellRegistration<ArticleCell, ArticleDisplayItem> { [weak self] cell, indexPath, article in
            cell.configure(article, layoutMode: self?.layoutMode ?? .columns, environment: environment)
            cell.setZoomLevel(self?.zoomLevel ?? ZoomLevel.defaultLevel)

            // Wire pageView callbacks
            // Entry links go to the cell delegate with the article's
            // dictionary; sounds play from that dictionary.
            cell.pageView?.onEntryLinkTapped = { [weak self, weak cell] word, fragment in
                guard let self, let cell else { return }
                self.cellDelegate?.articleCell(cell, didTapEntryLink: word, fragment: fragment, inDict: article.dictId)
            }
            cell.pageView?.onSoundLinkTapped = { url in
                AudioService.shared.play(url: url, dictId: article.dictId)
            }
            cell.pageView?.onCloseTapped = { [weak self] in
                guard let self = self else { return }
                self.delegate?.articlesViewController(self, didCloseArticle: article)
            }
            cell.pageView?.onNewWindowTapped = { [weak self] in
                guard let self else { return }
                self.delegate?.articlesViewController(self, didRequestNewWindow: article)
            }
            cell.pageView?.onBookmarkTapped = { [weak self, weak cell] isCurrentlyBookmarked in
                if isCurrentlyBookmarked {
                    self?.confirmRemoveBookmark(article)
                } else {
                    cell?.pageView?.setBookmarked(true)
                    let annotations = environment.annotations
                    if annotations.toggleBookmark(article.entry) {
                        annotations.didBookmark(article.entry)
                    }
                }
            }
            cell.pageView?.onFindTapped = { [weak self] in
                self?.dismissAllFindsExcept(cell)
            }
            cell.pageView?.onDragItemRequested = { [weak self] in
                let sessionID = self?.view.window?.windowScene?.session.persistentIdentifier
                let activity = environment.activity(for: article, draggedFromSession: sessionID)
                let itemProvider = NSItemProvider(object: activity)
                let dragItem = UIDragItem(itemProvider: itemProvider)
                dragItem.localObject = article
                return dragItem
            }
            cell.pageView?.onJumpSearch = { [weak self] text in
                guard let self else { return }
                self.delegate?.articlesViewController(self, didRequestJumpSearch: text, inDict: article.dictId)
            }
            cell.pageView?.onEnhanceDarkModeStrengthChanged = { newStrength in
                environment.annotations.setEnhanceStrength(newStrength, forSource: article.dictId)
            }
        }
        
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, article in
            collectionView.dequeueConfiguredReusableCell(using: cellReg, for: indexPath, item: article)
        }
        
        // Page control on the left side for list mode on iOS/iPadOS 16+
        if #available(iOS 16.0, *) {
            let pc = UIPageControl()
            pc.translatesAutoresizingMaskIntoConstraints = false
            pc.currentPageIndicatorTintColor = .label
            pc.pageIndicatorTintColor = .tertiaryLabel
            pc.isUserInteractionEnabled = true
            pc.addTarget(self, action: #selector(pageControlTapped(_:)), for: .valueChanged)
            pc.direction = .topToBottom
            pc.backgroundStyle = .minimal
            view.addSubview(pc)
            NSLayoutConstraint.activate([
                pc.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
                pc.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
                pc.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            ])
            pc.isHidden = true
            pageControl = pc
        }
        
        debugLog("📐 [\(instanceID)] ArticlesVC.setupCollectionView - contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue)")
    }
    
    // MARK: - Public API (called by Container)
    
    /// Called by parent when safe area changes during trait transition
    func invalidateLayoutForSafeAreaChange() {
        debugLog("📐 [\(instanceID)] ArticlesVC.invalidateLayoutForSafeAreaChange called, current safeArea: \(view.safeAreaInsets)")

        // Just invalidating doesn't fully update cell positions
        // Force recreate the entire layout
        let newLayout = createLayout(for: layoutMode)
        collectionView.setCollectionViewLayout(newLayout, animated: false)
    }
    
    func configure(articles: [ArticleDisplayItem], animated: Bool) {
        self.articles = articles
        applySnapshot(animated: animated)
        updateEmptyState()
        
        // Update page control
        pageControl?.numberOfPages = articles.count
    }
    
    func applyLayout(_ mode: ArticleLayoutMode, animated: Bool) {
        let oldMode = self.layoutMode
        self.layoutMode = mode

        // Dismiss per-cell find navigators when entering grid mode
        if mode == .grid {
            if #available(iOS 16, *) {
                dismissAllFindsExcept(nil)
            }
        }

        // List mode uses paging behavior
        collectionView.isPagingEnabled = (mode == .list)
        
        // Only allow cell selection in Grid mode (to switch to Columns)
        // In List/Columns, clicks should go to WebView for link handling
        collectionView.allowsSelection = (mode == .grid)
        
        // Check if scroll direction changed (columns ↔ grid/list)
        let oldIsHorizontal = (oldMode == .columns)
        let newIsHorizontal = (mode == .columns)
        let scrollDirectionChanged = (oldIsHorizontal != newIsHorizontal)
        
        if scrollDirectionChanged {
            // Must recreate layout when scrollDirection changes
            let newLayout = createLayout(for: mode)
            collectionView.setCollectionViewLayout(newLayout, animated: animated)
        } else {
            // Same scroll direction - just invalidate
            collectionView.collectionViewLayout.invalidateLayout()
            
            if animated {
                if #available(iOS 17, *) {
                    // iOS 17+: native animation via reconfigureItems
                } else {
                    // iOS 15-16: manual animation wrapper
                    UIView.animate(withDuration: 0.3) {
                        self.collectionView.layoutIfNeeded()
                    }
                }
            }
        }
        
        // Reconfigure cells for new layout mode
        if !articles.isEmpty {
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(articles)
            dataSource.apply(snapshot, animatingDifferences: animated && !scrollDirectionChanged)
        }
        
        // Show page control under List layout
        if let pc = pageControl {
            pc.isHidden = (mode != .list)
            if mode == .list {
                pc.numberOfPages = articles.count
                pc.currentPage = 0
            }
        }
    }
    
    func scrollToArticle(_ article: ArticleDisplayItem, animated: Bool) {
        guard let index = articles.firstIndex(of: article),
              dataSource.snapshot().numberOfItems > 0 else { return }
        
        let indexPath = IndexPath(item: index, section: 0)
        let scrollPosition: UICollectionView.ScrollPosition = switch layoutMode {
        case .columns: .centeredHorizontally
        case .grid, .list: .centeredVertically
        }
        collectionView.scrollToItem(at: indexPath, at: scrollPosition, animated: animated)
    }
    
    /// Current scroll offset of the collection view (used for page navigation)
    var currentScrollOffset: CGPoint { collectionView.contentOffset }

    /// Index of the article closest to the center of the viewport (used for trait-change state sync)
    var visibleArticleIndex: Int? {
        let center = CGPoint(
            x: collectionView.bounds.midX + collectionView.contentOffset.x,
            y: collectionView.bounds.midY + collectionView.contentOffset.y
        )
        return collectionView.indexPathForItem(at: center)?.item
    }

    /// Scroll to a specific item by index path (used for ⌘[/] page navigation)
    func scrollToItem(at indexPath: IndexPath, animated: Bool) {
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: animated)
    }

    /// Scroll the cell at index 0 (the most recently navigated-to article) to
    /// an in-page anchor.  Used by cross-reference click handling so the user
    /// lands at the matching `id` inside the target article.  If the cell
    /// isn't yet dequeued (collection view hasn't laid out post-configure),
    /// retry on the next runloop tick.
    func scrollFirstCell(toAnchor anchor: String?) {
        guard let anchor, !anchor.isEmpty else { return }
        let indexPath = IndexPath(item: 0, section: 0)
        if let cell = collectionView.cellForItem(at: indexPath) as? ArticleCell {
            cell.scroll(toAnchor: anchor)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let cell = self?.collectionView.cellForItem(at: indexPath) as? ArticleCell else { return }
                cell.scroll(toAnchor: anchor)
            }
        }
    }

    func setZoomLevel(_ level: Int) {
        zoomLevel = level

        // Update all visible cells
        for cell in collectionView.visibleCells {
            if let articleCell = cell as? ArticleCell {
                articleCell.setZoomLevel(level)
            }
        }
    }

    /// Re-apply per-dict dark mode enhancement to all visible cells.
    /// Called when DictMetadataService revision changes (e.g. user toggled enhanceDarkMode).
    func refreshDarkModeEnhance() {
        for cell in collectionView.visibleCells {
            guard let articleCell = cell as? ArticleCell,
                  let indexPath = collectionView.indexPath(for: cell),
                  let article = dataSource.itemIdentifier(for: indexPath) else { continue }
            articleCell.setDarkModeEnhance(strength: pageEnvironment.annotations.enhanceStrength(forSource: article.dictId))
        }
    }

    /// Re-evaluate visibility of the enhance dark mode button on all visible cells.
    /// Called when the Settings toggle changes.
    func refreshEnhanceDarkModeVisibility() {
        for cell in collectionView.visibleCells {
            guard let articleCell = cell as? ArticleCell else { continue }
            articleCell.pageView?.updateEnhanceDarkModeButtonVisibility()
        }
    }

    // MARK: - Layouts

    private func createLayout(for mode: ArticleLayoutMode) -> UICollectionViewLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        
        // Columns mode: entire collectionView scrolls horizontally
        // Grid/List modes: collectionView scrolls vertically
        configuration.scrollDirection = (mode == .columns) ? .horizontal : .vertical
        
        return UICollectionViewCompositionalLayout(
            sectionProvider: { [weak self] sectionIndex, environment in
                guard let self = self else { return nil }
                
                switch self.layoutMode {
                case .grid: return self.createGridSection(environment: environment)
                case .list: return self.createListSection(environment: environment)
                case .columns: return self.createColumnsSection(environment: environment)
                }
            },
            configuration: configuration
        )
    }
    
    private func createColumnsSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let safeTop = effectiveSafeAreaTop
        let mySafeTop = view.safeAreaInsets.top
        debugLog("📐 [\(instanceID)] ArticlesVC.createColumnsSection - safeArea: \(view.safeAreaInsets), effectiveSafeTop: \(safeTop), containerSize: \(environment.container.effectiveContentSize)")
        
        // IMPORTANT: Horizontal scroll behavior in UICollectionViewCompositionalLayout
        // ============================================================================
        // For horizontal scroll, the system AUTOMATICALLY:
        // 1. Subtracts safe area from effectiveContentSize.height (768 → 698)
        // 2. Positions cells below the safe area
        //
        // However, when child VC's safe area is 0 (due to trait transition timing),
        // the system doesn't know about safe area, so we must manually correct.
        // This is why we need `needsCorrection` only for columns, not for grid/list.
        let containerHeight = environment.container.effectiveContentSize.height
        let needsCorrection = mySafeTop == 0 && safeTop > 0
        let correctedHeight = needsCorrection ? containerHeight - safeTop : containerHeight
                 
        // With horizontal scrollDirection, cells fill the full height
        // and scroll horizontally across the screen
        let itemSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0),
            heightDimension: .fractionalHeight(1.0)
        )
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let bottomMargin: CGFloat = if #available(iOS 26, *) { 0 } else { 16 }
        item.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 0, bottom: bottomMargin, trailing: 0)

        // Use corrected height instead of fractionalHeight(1.0) to fix safe area issue
        let groupSize = NSCollectionLayoutSize(
            widthDimension: .absolute(400),
            heightDimension: .absolute(correctedHeight)
        )
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])
        
        let section = NSCollectionLayoutSection(group: group)
        // Only add top inset when safe area correction is needed (see comment above)
        let topInset: CGFloat = needsCorrection ? safeTop : 0
        section.contentInsets = NSDirectionalEdgeInsets(top: topInset, leading: 16, bottom: 0, trailing: 16)
        section.interGroupSpacing = 16

        return section
    }

    private func createGridSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let safeTop = effectiveSafeAreaTop
        debugLog("📐 [\(instanceID)] ArticlesVC.createGridSection - safeArea: \(view.safeAreaInsets), effectiveSafeTop: \(safeTop), containerSize: \(environment.container.effectiveContentSize)")

        // IMPORTANT: Vertical scroll behavior in UICollectionViewCompositionalLayout
        // ==========================================================================
        // For vertical scroll, the system does NOT automatically handle safe area:
        // 1. effectiveContentSize.height remains full height (768, not 698)
        // 2. Cells start at Y=0, ignoring safe area
        //
        // Therefore, we ALWAYS need to manually add safeTop as top inset.

        // Calculate columns based on container width
        let containerWidth = environment.container.effectiveContentSize.width
        let columnCount = max(2, Int(floor(containerWidth / 320)))
        let itemFraction = 1.0 / CGFloat(columnCount)
        
        let itemSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(itemFraction),
            heightDimension: .fractionalWidth(itemFraction)  // Square cells
        )
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        item.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        
        let groupSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0),
            heightDimension: .fractionalWidth(itemFraction)
        )
        
        // Use subitems array with explicit count - NOT subitem:count:
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: groupSize,
            subitems: Array(repeating: item, count: columnCount)
        )
        
        let section = NSCollectionLayoutSection(group: group)
        // Always add safe area as top inset (vertical scroll doesn't auto-handle it)
        section.contentInsets = NSDirectionalEdgeInsets(top: safeTop + 8, leading: 8, bottom: 8, trailing: 8)

        return section
    }

    private func createListSection(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let safeTop = effectiveSafeAreaTop
        debugLog("📐 [\(instanceID)] ArticlesVC.createListSection - safeArea: \(view.safeAreaInsets), effectiveSafeTop: \(safeTop), containerSize: \(environment.container.effectiveContentSize)")
        
        // Vertical scroll: must calculate height manually (see createGridSection comment)
        let correctedHeight = view.bounds.height - safeTop
                 
        // Each item fills all space
        let itemSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0),
            heightDimension: .absolute(correctedHeight),
        )
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        item.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 0, bottom: 16, trailing: 0)

        // Group height equals container to ensure full-height paging
        let groupSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1.0),
            heightDimension: .fractionalHeight(1.0)
        )
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, subitems: [item])
        let leadingMargin: CGFloat = if #available(iOS 16, *) { 12 } else { 0 }
        group.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: leadingMargin, bottom: 0, trailing: 0)
        
        let section = NSCollectionLayoutSection(group: group)
        // Always add safe area as top inset (vertical scroll doesn't auto-handle it)
        section.contentInsets = NSDirectionalEdgeInsets(top: safeTop, leading: 16, bottom: 0, trailing: 16)
        section.interGroupSpacing = 0
        
        return section
    }
    
    // MARK: - Private
    
    private func applySnapshot(animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, ArticleDisplayItem>()
        snapshot.appendSections([0])
        snapshot.appendItems(articles)
        dataSource.apply(snapshot, animatingDifferences: animated)
    }
    
    private func updateEmptyState() {
        emptyView.isHidden = !articles.isEmpty
        collectionView.isHidden = articles.isEmpty
    }
    
    @objc private func pageControlTapped(_ sender: UIPageControl) {
        guard layoutMode == .list else { return }
        let indexPath = IndexPath(item: sender.currentPage, section: 0)
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: true)
    }
    
    private func bookmarksDidChange() {
        // Directly update bookmark icon on visible cells.
        // Avoids reconfigureItems which re-runs the full cell registration
        // closure (including setZoomLevel), causing a subtle reflow glitch.
        for cell in collectionView.visibleCells {
            if let articleCell = cell as? ArticleCell {
                articleCell.refreshBookmarkState()
            }
        }
    }

    private func lookupCountsDidChange() {
        // Directly update lookup count label on visible cells (same pattern as bookmarks).
        for cell in collectionView.visibleCells {
            if let articleCell = cell as? ArticleCell {
                articleCell.refreshOpenCount()
            }
        }
    }

    private func confirmRemoveBookmark(_ article: ArticleDisplayItem) {
        let annotations = pageEnvironment.annotations
        let alert = UIAlertController(
            title: strings.removeBookmarkTitle,
            message: strings.removeBookmarkMessage(article.title ?? article.entry.key, article.sourceTitle),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: strings.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: strings.delete, style: .destructive) { _ in
            annotations.toggleBookmark(article.entry)
        })
        present(alert, animated: true)
    }

    private func dismissAllFindsExcept(_ excludeCell: ArticleCell?) {
        guard #available(iOS 16.0, *) else { return }
        
        for cell in collectionView.visibleCells {
            if let articleCell = cell as? ArticleCell, articleCell !== excludeCell {
                articleCell.dismissFind()
            }
        }
    }

    // MARK: - Page Environment

    private let pageEnvironment: any PageEnvironment
    private let strings: PageCollectionStrings = .openMDict
    private let symbols: PageCollectionSymbols = .openMDict

    init(pageEnvironment: any PageEnvironment) {
        self.pageEnvironment = pageEnvironment
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - UICollectionViewDelegate

extension ArticlesViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let articleCell = cell as? ArticleCell else { return }

        // Apply per-dict dark mode enhancement to cells scrolling into view.
        if let article = dataSource.itemIdentifier(for: indexPath) {
            articleCell.setDarkModeEnhance(strength: pageEnvironment.annotations.enhanceStrength(forSource: article.dictId))
        }

        // Apply pending JS highlight keyword to cells scrolling into view.
        // The keyword is stored by highlightKeywordInAllCells() and applied
        // here so off-screen cells get highlighted when they become visible.
        if #available(iOS 16, *), let keyword = currentHighlightKeyword {
            articleCell.highlightKeyword(keyword)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let article = dataSource.itemIdentifier(for: indexPath) else { return }
        if layoutMode == .grid {
            delegate?.articlesViewController(self, didRequestFocusOn: article)
        } else {
            delegate?.articlesViewController(self, didSelectArticle: article)
        }
    }
    
    // MARK: - Scroll handling for List pager mode

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        updateWebViewInteractivity()
        updatePageControlIndex()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            updateWebViewInteractivity()
            updatePageControlIndex()
        }
    }

    private func updateWebViewInteractivity() {
        guard layoutMode == .list else { return }

        // Find the "current" cell (most visible)
        let visibleCells = collectionView.visibleCells.compactMap { $0 as? ArticleCell }
        let centerY = collectionView.bounds.midY + collectionView.contentOffset.y

        for cell in visibleCells {
            let cellCenterY = cell.frame.midY
            let isCurrent = abs(cellCenterY - centerY) < cell.frame.height / 2
            cell.setWebViewInteractive(isCurrent)
        }
    }
    
    private func updatePageControlIndex() {
        guard let pc = pageControl else { return }
        guard layoutMode == .list, !articles.isEmpty else { return }
        
        let pageHeight = collectionView.bounds.height
        let currentPage = Int(round(collectionView.contentOffset.y / pageHeight))
        pc.currentPage = min(max(0, currentPage), articles.count - 1)
    }
    
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let article = dataSource.itemIdentifier(for: indexPath) else { return nil }

        // In List/Columns mode, only show context menu when long-pressing the header.
        // Long-press on the WebView area should trigger text selection instead.
        // Grid mode: WebView is non-interactive, so context menu works anywhere.
        if layoutMode != .grid,
           let cell = collectionView.cellForItem(at: indexPath) as? ArticleCell {
            let pointInCell = collectionView.convert(point, to: cell)
            guard cell.isPointInHeader(pointInCell) else { return nil }
        }

        var actions: [UIAction] = []
        let annotations = pageEnvironment.annotations
        let isBM = annotations.isBookmarked(article.entry)
        let bmTitle = isBM ? strings.removeBookmark : strings.bookmark
        let bmIcon = isBM ? "bookmark.slash" : "bookmark"
        let bmAttributes: UIMenuElement.Attributes = isBM ? .destructive : []
        actions.append(.init(title: bmTitle, image: UIImage(systemName: bmIcon), attributes: bmAttributes) { [weak self] _ in
            if isBM {
                self?.confirmRemoveBookmark(article)
            } else {
                annotations.toggleBookmark(article.entry)
                annotations.didBookmark(article.entry)
            }
        })
        if layoutMode != .grid, traitCollection.userInterfaceStyle == .dark, UserDefaults.shared.showEnhanceDarkMode {
            let current = annotations.enhanceStrength(forSource: article.dictId)
            let isOn = current != nil
            let enhanceIcon = isOn ? "moon.stars.fill" : "moon.stars"
            // Context menu: simple toggle between off ↔ default tier.
            let nextStrength: EnhanceDarkModeStrength? = isOn ? nil : .standard
            actions.append(.init(title: strings.enhanceDarkMode, image: UIImage(systemName: enhanceIcon), state: isOn ? .on : .off) { _ in
                annotations.setEnhanceStrength(nextStrength, forSource: article.dictId)
            })
        }
        if #available(iOS 16, *) {
            actions.append(.init(title: strings.findInPage, image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
                self?.pendingFindIndexPath = indexPath
            })
        }
        if pageEnvironment.supportsMultipleWindows {
            actions.append(.init(title: strings.openInNewWindow, image: UIImage(systemName: "rectangle.badge.plus")) { [weak self] _ in
                guard let self else { return }
                self.delegate?.articlesViewController(self, didRequestNewWindow: article)
            })
        }
        actions.append(.init(title: strings.close, image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
            if let self = self {
                self.delegate?.articlesViewController(self, didCloseArticle: article)
            }
        })
        
        let symbols = self.symbols
        return UIContextMenuConfiguration(
            identifier: indexPath as NSCopying,
            previewProvider: { PagePreviewViewController(page: article, symbol: symbols.preview) },
            actionProvider: { _ in UIMenu(children: actions) }
        )
    }
    
    func collectionView(_ collectionView: UICollectionView,
                        willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
                        animator: UIContextMenuInteractionAnimating?) {
        let pendingFind = self.pendingFindIndexPath
        self.pendingFindIndexPath = nil
        
        animator?.addCompletion { [weak self] in
            guard let self = self else { return }
            
            // Handle pending find request first
            if #available(iOS 16.0, *), let indexPath = pendingFind,
               let cell = self.collectionView.cellForItem(at: indexPath) as? ArticleCell {
                self.dismissAllFindsExcept(cell)
                cell.presentFind()
                return  // Skip reload when presenting find
            }
            
            // Normal case: reload visible cells
            for cell in self.collectionView.visibleCells {
                if let articleCell = cell as? ArticleCell {
                    articleCell.reloadPage()
                }
            }
        }
    }
}

// MARK: - Find in Page

@available(iOS 16.0, *)
extension ArticlesViewController {
    /// Highlight keyword in all visible cells using JavaScript.
    /// Also stores the keyword so off-screen cells apply it when scrolling into view.
    func highlightKeywordInAllCells(_ keyword: String?) {
        currentHighlightKeyword = keyword
        for cell in collectionView.visibleCells {
            (cell as? ArticleCell)?.highlightKeyword(keyword)
        }
    }
}
