//
//  PageGridViewController.swift
//  PadReaderUI
//
//  The open pages side by side in a collection view: in columns that
//  scroll sideways, in a grid of square previews, or in a list that pages
//  vertically. The view shows what its owner configures and reports what
//  the user does through its delegate; the owner keeps the list of open
//  pages. Each cell builds one page view and keeps it across reuse.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

// MARK: - Delegate

/// What the user does with the grid's pages.
@MainActor
public protocol PageGridViewControllerDelegate: AnyObject {
    /// The user closed `page` from its header or its context menu.
    func pageGrid(_ grid: PageGridViewController, didClose page: PageItem)
    /// The user tapped `page` in the grid layout, asking to read it in
    /// columns.
    func pageGrid(_ grid: PageGridViewController, didRequestFocusOn page: PageItem)
    /// The user chose the page view's search action on `selection` in a
    /// page of `sourceID`.
    func pageGrid(_ grid: PageGridViewController, didRequestSearchFor selection: String, inSource sourceID: String)
    /// The user asked to open `page` in a new window, from its header or
    /// its context menu.
    func pageGrid(_ grid: PageGridViewController, didRequestNewWindowFor page: PageItem)
    /// The user followed a link that the page view's router turned into an
    /// entry of `sourceID` to open. `fragment` is the link's part after
    /// `#`, nil when it has none. After placing the opened page at index
    /// 0, pass the fragment to `scroll(toAnchor:)` to land on that element.
    func pageGrid(_ grid: PageGridViewController, didFollowLinkToEntry key: String, fragment: String?, inSource sourceID: String)
    /// A link in `page` that the page view's router handed back (a
    /// `.notify` route), with its scheme, for the app to act on.
    func pageGrid(_ grid: PageGridViewController, didInterceptLink url: URL, scheme: String, on page: PageItem)
}

// MARK: - Context Menu Item

/// One action of a page's context menu, kept as data so the menu can be
/// checked without presenting it.
@MainActor
struct PageMenuItem {
    var title: String
    var symbol: String
    var attributes: UIMenuElement.Attributes = []
    var state: UIMenuElement.State = .off
    var perform: @MainActor () -> Void

    var action: UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol), attributes: attributes, state: state) { _ in perform() }
    }
}

// MARK: - Page Grid View Controller

@MainActor
public class PageGridViewController: UIViewController {

    private let instanceID = UUID().uuidString.prefix(8)

    private var lastKnownSafeAreaTop: CGFloat = -1
    /// The collection view size seen at the last layout pass. The columns and
    /// list sections size their pages in points from the height, and the grid
    /// picks its column count from the width; iOS 17 does not ask for the
    /// sections again when only the bounds change (rotation, Split View), so
    /// the layout is invalidated whenever the size differs.
    private var lastLayoutSize: CGSize = .zero

    public weak var delegate: (any PageGridViewControllerDelegate)?
    /// Receives the grid's layout diagnostics with the file and line that
    /// wrote them; nil drops them without building them.
    public var log: (@MainActor (_ message: String, _ file: String, _ line: Int) -> Void)?

    // MARK: - Internal State (view-rendering only, not source of truth)

    private var bookmarkCancellable: AnyCancellable?
    private var openCountCancellable: AnyCancellable?
    private var enhanceCancellable: AnyCancellable?
    private var pages: [PageItem] = []
    private var layoutMode: PageLayoutMode = .columns
    /// Read from the environment when first needed. Every configured cell is set to this step, so cells built later (at launch, while scrolling, after the list changes) show the step last chosen; `setZoomLevel(_:)` changes it.
    private lazy var zoomLevel: Int = environment.initialZoomLevel(for: .grid)

    // Track cell that needs to present find after context menu dismisses
    private(set) var pendingFindIndexPath: IndexPath?

    /// The keyword to highlight, kept so cells that scroll into view later highlight it too.
    private var currentHighlightKeyword: String?

    // MARK: - Collection View

    private lazy var collectionView: UICollectionView = {
        let cv = UICollectionView(frame: .zero, collectionViewLayout: createLayout(for: layoutMode))
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.contentInsetAdjustmentBehavior = .never
        cv.backgroundColor = .systemGroupedBackground
        cv.delegate = collectionDelegate
        return cv
    }()

    private var pageControl: UIPageControl?

    private var dataSource: UICollectionViewDiffableDataSource<Int, PageItem>!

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

    public override func viewDidLoad() {
        super.viewDidLoad()
        writeLog("[\(instanceID)] PageGrid.viewDidLoad - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")

        view.backgroundColor = .systemGroupedBackground
        setupCollectionView()
        view.addSubview(emptyView)

        // Refresh bookmark icon state when bookmarks change
        bookmarkCancellable = environment.annotations.bookmarkChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.bookmarksDidChange()
            }

        // Refresh the open-count row when open counts change
        openCountCancellable = environment.annotations.openCountChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.openCountsDidChange()
            }

        // Apply each visible page's enhance strength again when strengths change
        enhanceCancellable = environment.annotations.enhanceStrengthChanges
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

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        writeLog("[\(instanceID)] PageGrid.viewWillAppear - safeArea: \(view.safeAreaInsets), view.frame: \(view.frame), cv.frame: \(collectionView.frame)")
        writeLog("[\(instanceID)] PageGrid.viewWillAppear - contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue)")
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        writeLog("[\(instanceID)] PageGrid.viewDidAppear - safeArea: \(view.safeAreaInsets), view.frame: \(view.frame), cv.frame: \(collectionView.frame)")
        writeLog("[\(instanceID)] PageGrid.viewDidAppear - cv.contentInset: \(collectionView.contentInset), cv.adjustedContentInset: \(collectionView.adjustedContentInset)")
        writeLog("[\(instanceID)] PageGrid.viewDidAppear - cv.contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue)")
        // Log first visible cell position if any
        if let firstCell = collectionView.visibleCells.first {
            writeLog("[\(instanceID)] PageGrid.viewDidAppear - firstCell.frame: \(firstCell.frame)")
        }

        // Final safety check: if safe area is still 0 but we're in a nav controller, force layout rebuild
        // This handles edge cases where safe area propagation is delayed during trait transitions
        if view.safeAreaInsets.top == 0 && parent?.navigationController != nil {
            DispatchQueue.main.async { [weak self] in
                self?.checkAndFixSafeAreaLayout()
            }
        }
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        writeLog("[\(instanceID)] PageGrid.viewSafeAreaInsetsDidChange - safeArea: \(view.safeAreaInsets)")

        // Force layout recalculation when safe area changes
        collectionView.collectionViewLayout.invalidateLayout()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        writeLog("[\(instanceID)] PageGrid.viewDidLayoutSubviews - safeArea: \(view.safeAreaInsets), view.frame: \(view.frame), cv.frame: \(collectionView.frame)")
        writeLog("[\(instanceID)] PageGrid.viewDidLayoutSubviews - contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue), adjustedContentInset: \(collectionView.adjustedContentInset)")

        // Detect safe area changes - viewSafeAreaInsetsDidChange may not be called
        // when the grid is added as a child during a trait transition
        let currentSafeAreaTop = view.safeAreaInsets.top
        if currentSafeAreaTop != lastKnownSafeAreaTop {
            writeLog("[\(instanceID)] Safe area changed: \(lastKnownSafeAreaTop) → \(currentSafeAreaTop), invalidating layout")
            lastKnownSafeAreaTop = currentSafeAreaTop

            // Must recreate layout, not just invalidate - invalidateLayout doesn't always reposition cells
            let newLayout = createLayout(for: layoutMode)
            collectionView.setCollectionViewLayout(newLayout, animated: false)
            lastLayoutSize = collectionView.bounds.size
        }

        let size = collectionView.bounds.size
        if size != lastLayoutSize {
            writeLog("[\(instanceID)] Size changed: \(lastLayoutSize) → \(size), invalidating layout")
            lastLayoutSize = size
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    /// Check if safe area has updated and fix layout if needed
    private func checkAndFixSafeAreaLayout() {
        let currentSafeArea = view.safeAreaInsets.top
        if currentSafeArea != lastKnownSafeAreaTop && currentSafeArea > 0 {
            writeLog("[\(instanceID)] checkAndFixSafeAreaLayout - safe area now \(currentSafeArea), was \(lastKnownSafeAreaTop)")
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
        // The collection view fills the view; the sections inset for the safe area themselves.
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        writeLog("[\(instanceID)] PageGrid.setupCollectionView - contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue)")

        // Every configure wires the page view's callbacks again, because
        // reuse clears them; each reports the page it was wired for.
        let environment = self.environment
        let strings = self.strings
        let cellRegistration = UICollectionView.CellRegistration<PageCell, PageItem> { [weak self] cell, _, page in
            cell.configure(page, layoutMode: self?.layoutMode ?? .columns, environment: environment)
            cell.setZoomLevel(self?.zoomLevel ?? ZoomLevel.defaultLevel)

            cell.pageView?.onOpenEntry = { [weak self] key, fragment in
                guard let self else { return }
                self.delegate?.pageGrid(self, didFollowLinkToEntry: key, fragment: fragment, inSource: page.entry.sourceID)
            }
            cell.pageView?.onInterceptedLink = { [weak self] url, scheme in
                guard let self else { return }
                self.delegate?.pageGrid(self, didInterceptLink: url, scheme: scheme, on: page)
            }
            cell.pageView?.onCloseTapped = { [weak self] in
                guard let self else { return }
                self.delegate?.pageGrid(self, didClose: page)
            }
            cell.pageView?.onNewWindowTapped = { [weak self] in
                guard let self else { return }
                self.delegate?.pageGrid(self, didRequestNewWindowFor: page)
            }
            cell.pageView?.onBookmarkTapped = { [weak self, weak cell] isCurrentlyBookmarked in
                PageBookmarkActions.headerButtonTapped(
                    isCurrentlyBookmarked: isCurrentlyBookmarked, page: page, pageView: cell?.pageView,
                    presenter: self, strings: strings, annotations: environment.annotations)
            }
            cell.pageView?.onFindTapped = { [weak self, weak cell] in
                self?.dismissAllFindsExcept(cell)
            }
            cell.pageView?.onDragItemRequested = { [weak self] in
                let sessionID = self?.view.window?.windowScene?.session.persistentIdentifier
                let activity = environment.activity(for: page, draggedFromSession: sessionID)
                let dragItem = UIDragItem(itemProvider: NSItemProvider(object: activity))
                dragItem.localObject = page
                return dragItem
            }
            cell.pageView?.onJumpSearch = { [weak self] text in
                guard let self else { return }
                self.delegate?.pageGrid(self, didRequestSearchFor: text, inSource: page.entry.sourceID)
            }
            cell.pageView?.onEnhanceDarkModeStrengthChanged = { newStrength in
                environment.annotations.setEnhanceStrength(newStrength, forSource: page.entry.sourceID)
            }
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, page in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: page)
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

        writeLog("[\(instanceID)] PageGrid.setupCollectionView - contentInsetAdjustmentBehavior: \(collectionView.contentInsetAdjustmentBehavior.rawValue)")
    }

    // MARK: - Public API

    /// Rebuilds the layout; call it when the safe area changes during a
    /// trait transition, where invalidating alone leaves cells in place.
    public func invalidateLayoutForSafeAreaChange() {
        writeLog("[\(instanceID)] PageGrid.invalidateLayoutForSafeAreaChange called, current safeArea: \(view.safeAreaInsets)")

        // Just invalidating doesn't fully update cell positions
        // Force recreate the entire layout
        let newLayout = createLayout(for: layoutMode)
        collectionView.setCollectionViewLayout(newLayout, animated: false)
    }

    /// Shows `pages` in order. Page ids must be unique; a page appears at
    /// most once.
    public func configure(pages: [PageItem], animated: Bool) {
        assert(PageItem.idsAreUnique(pages), "Page ids must be unique")
        self.pages = pages
        applySnapshot(animated: animated)
        updateEmptyState()

        // Update page control
        pageControl?.numberOfPages = pages.count
    }

    public func applyLayout(_ mode: PageLayoutMode, animated: Bool) {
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
        if !pages.isEmpty {
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(pages)
            dataSource.apply(snapshot, animatingDifferences: animated && !scrollDirectionChanged)
        }

        // Show page control under List layout
        if let pc = pageControl {
            pc.isHidden = (mode != .list)
            if mode == .list {
                pc.numberOfPages = pages.count
                pc.currentPage = 0
            }
        }
    }

    /// Scrolls `page` to the middle of the view.
    public func scroll(to page: PageItem, animated: Bool) {
        guard let index = pages.firstIndex(of: page),
              dataSource.snapshot().numberOfItems > 0 else { return }

        let indexPath = IndexPath(item: index, section: 0)
        let scrollPosition: UICollectionView.ScrollPosition = switch layoutMode {
        case .columns: .centeredHorizontally
        case .grid, .list: .centeredVertically
        }
        collectionView.scrollToItem(at: indexPath, at: scrollPosition, animated: animated)
    }

    /// The collection view's content offset, for paging the list layout.
    public var currentScrollOffset: CGPoint { collectionView.contentOffset }

    /// The index of the page under the view's middle, or nil if no page is there.
    public var visiblePageIndex: Int? {
        // The bounds' origin is the content offset, so their middle is
        // already in the collection view's content coordinates.
        let center = CGPoint(x: collectionView.bounds.midX,
                             y: collectionView.bounds.midY)
        return collectionView.indexPathForItem(at: center)?.item
    }

    /// Scrolls the item at `indexPath` to the vertical middle, for paging
    /// the list layout.
    public func scrollToItem(at indexPath: IndexPath, animated: Bool) {
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: animated)
    }

    /// Scrolls the list layout one screen by `direction` (-1 back, 1 on)
    /// from the page its offset rests nearest, among `count` pages; nothing
    /// when the view has no height or the target is out of range. The
    /// content offset is in content coordinates, so it divides by the page
    /// height as it is.
    func scrollListPage(by direction: Int, count: Int, animated: Bool = true) {
        let pageHeight = view.bounds.height
        guard pageHeight > 0 else { return }
        let currentPage = Int(round(currentScrollOffset.y / pageHeight))
        let targetPage = currentPage + direction
        guard targetPage >= 0, targetPage < count else { return }
        scrollToItem(at: IndexPath(item: targetPage, section: 0), animated: animated)
    }

    /// Scrolls the page at index 0 to the element with id `anchorID`, so
    /// place the page to scroll at index 0 first. When its cell is not laid
    /// out yet it tries once more on the next turn of the main queue. nil
    /// or empty does nothing.
    public func scroll(toAnchor anchorID: String?) {
        guard let anchor = anchorID, !anchor.isEmpty else { return }
        let indexPath = IndexPath(item: 0, section: 0)
        if let cell = collectionView.cellForItem(at: indexPath) as? PageCell {
            cell.scroll(toAnchor: anchor)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let cell = self?.collectionView.cellForItem(at: indexPath) as? PageCell else { return }
                cell.scroll(toAnchor: anchor)
            }
        }
    }

    public func setZoomLevel(_ level: Int) {
        zoomLevel = level

        // Update all visible cells
        for cell in collectionView.visibleCells {
            if let pageCell = cell as? PageCell {
                pageCell.setZoomLevel(level)
            }
        }
    }

    /// Applies each visible page's source enhance strength again, after `enhanceStrengthChanges` emits.
    func refreshDarkModeEnhance() {
        for cell in collectionView.visibleCells {
            guard let pageCell = cell as? PageCell,
                  let indexPath = collectionView.indexPath(for: cell),
                  let page = dataSource.itemIdentifier(for: indexPath) else { continue }
            pageCell.setDarkModeEnhance(strength: environment.annotations.enhanceStrength(forSource: page.entry.sourceID))
        }
    }

    /// Updates the enhance button of every visible page; call it after the
    /// setting behind the page view configuration's `showsEnhanceControl`
    /// changes.
    public func refreshEnhanceDarkModeVisibility() {
        for cell in collectionView.visibleCells {
            guard let pageCell = cell as? PageCell else { continue }
            pageCell.pageView?.updateEnhanceDarkModeButtonVisibility()
        }
    }

    // MARK: - Layouts

    private func createLayout(for mode: PageLayoutMode) -> UICollectionViewLayout {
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
        writeLog("[\(instanceID)] PageGrid.createColumnsSection - safeArea: \(view.safeAreaInsets), effectiveSafeTop: \(safeTop), containerSize: \(environment.container.effectiveContentSize)")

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
        writeLog("[\(instanceID)] PageGrid.createGridSection - safeArea: \(view.safeAreaInsets), effectiveSafeTop: \(safeTop), containerSize: \(environment.container.effectiveContentSize)")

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
        writeLog("[\(instanceID)] PageGrid.createListSection - safeArea: \(view.safeAreaInsets), effectiveSafeTop: \(safeTop), containerSize: \(environment.container.effectiveContentSize)")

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
        var snapshot = NSDiffableDataSourceSnapshot<Int, PageItem>()
        snapshot.appendSections([0])
        snapshot.appendItems(pages)
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    private func updateEmptyState() {
        emptyView.isHidden = !pages.isEmpty
        collectionView.isHidden = pages.isEmpty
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
            if let pageCell = cell as? PageCell {
                pageCell.refreshBookmarkState()
            }
        }
    }

    private func openCountsDidChange() {
        // Directly update the open-count row on visible cells, as for bookmarks.
        for cell in collectionView.visibleCells {
            if let pageCell = cell as? PageCell {
                pageCell.refreshOpenCount()
            }
        }
    }

    private func dismissAllFindsExcept(_ excludeCell: PageCell?) {
        guard #available(iOS 16.0, *) else { return }

        for cell in collectionView.visibleCells {
            if let pageCell = cell as? PageCell, pageCell !== excludeCell {
                pageCell.dismissFind()
            }
        }
    }

    /// Hands a diagnostic to `log`; the message is built only when `log` is set.
    private func writeLog(_ message: @autoclosure () -> String, file: String = #fileID, line: Int = #line) {
        log?(message(), file, line)
    }

    // MARK: - Init

    private let environment: any PageEnvironment
    private let strings: PageCollectionStrings
    private let symbols: PageCollectionSymbols
    private let collectionDelegate = GridCollectionDelegate()

    public init(environment: any PageEnvironment,
                strings: PageCollectionStrings = .english,
                symbols: PageCollectionSymbols = .standard) {
        self.environment = environment
        self.strings = strings
        self.symbols = symbols
        super.init(nibName: nil, bundle: nil)
        collectionDelegate.grid = self
    }

    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Collection View Events

extension PageGridViewController {

    func willDisplay(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
        guard let pageCell = cell as? PageCell else { return }

        // Apply the source's enhance strength to cells scrolling into view.
        if let page = dataSource.itemIdentifier(for: indexPath) {
            pageCell.setDarkModeEnhance(strength: environment.annotations.enhanceStrength(forSource: page.entry.sourceID))
        }

        // Apply the stored highlight keyword to cells scrolling into view.
        // highlightKeyword(_:) stores it, so cells that were off screen then
        // are highlighted when they become visible.
        if #available(iOS 16, *), let keyword = currentHighlightKeyword {
            pageCell.highlightKeyword(keyword)
        }
    }

    func didSelectItem(at indexPath: IndexPath) {
        guard let page = dataSource.itemIdentifier(for: indexPath), layoutMode == .grid else { return }
        delegate?.pageGrid(self, didRequestFocusOn: page)
    }

    // MARK: - Scroll handling for List pager mode

    func scrollingDidEnd() {
        updateWebViewInteractivity()
        updatePageControlIndex()
    }

    private func updateWebViewInteractivity() {
        guard layoutMode == .list else { return }

        // Find the "current" cell (most visible)
        let visibleCells = collectionView.visibleCells.compactMap { $0 as? PageCell }
        let centerY = collectionView.bounds.midY  // in content coordinates, as cell frames are

        for cell in visibleCells {
            let cellCenterY = cell.frame.midY
            let isCurrent = abs(cellCenterY - centerY) < cell.frame.height / 2
            cell.setWebViewInteractive(isCurrent)
        }
    }

    private func updatePageControlIndex() {
        guard let pc = pageControl else { return }
        guard layoutMode == .list, !pages.isEmpty else { return }

        let pageHeight = collectionView.bounds.height
        let currentPage = Int(round(collectionView.contentOffset.y / pageHeight))
        pc.currentPage = min(max(0, currentPage), pages.count - 1)
    }

    func contextMenuConfiguration(forItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let page = dataSource.itemIdentifier(for: indexPath) else { return nil }

        // In List/Columns mode, only show context menu when long-pressing the header.
        // Long-press on the WebView area should trigger text selection instead.
        // Grid mode: WebView is non-interactive, so context menu works anywhere.
        if layoutMode != .grid,
           let cell = collectionView.cellForItem(at: indexPath) as? PageCell {
            let pointInCell = collectionView.convert(point, to: cell)
            guard cell.isPointInHeader(pointInCell) else { return nil }
        }

        let actions = contextMenuItems(for: page, at: indexPath).map { $0.action }
        let symbols = self.symbols
        return UIContextMenuConfiguration(
            identifier: indexPath as NSCopying,
            previewProvider: { PagePreviewViewController(page: page, symbol: symbols.preview) },
            actionProvider: { _ in UIMenu(children: actions) }
        )
    }

    func contextMenuItems(for page: PageItem, at indexPath: IndexPath) -> [PageMenuItem] {
        let annotations = environment.annotations
        let sourceID = page.entry.sourceID
        let isBookmarked = annotations.isBookmarked(page.entry)
        let cell = collectionView.cellForItem(at: indexPath) as? PageCell

        var items: [PageMenuItem] = []
        items.append(PageMenuItem(
            title: isBookmarked ? strings.removeBookmark : strings.bookmark,
            symbol: isBookmarked ? "bookmark.slash" : "bookmark",
            attributes: isBookmarked ? .destructive : []
        ) { [weak self, strings = self.strings] in
            PageBookmarkActions.menuItemChosen(offeredRemoval: isBookmarked, page: page, presenter: self,
                                               strings: strings, annotations: annotations)
        })
        if layoutMode != .grid, traitCollection.userInterfaceStyle == .dark, cell?.pageView?.allowsEnhanceControl ?? false {
            let isOn = annotations.enhanceStrength(forSource: sourceID) != nil
            // The menu switches between off and the standard tier; the header's slider sets the other tiers.
            let nextStrength: EnhanceDarkModeStrength? = isOn ? nil : .standard
            items.append(PageMenuItem(
                title: strings.enhanceDarkMode,
                symbol: isOn ? "moon.stars.fill" : "moon.stars",
                state: isOn ? .on : .off
            ) {
                annotations.setEnhanceStrength(nextStrength, forSource: sourceID)
            })
        }
        if #available(iOS 16, *) {
            items.append(PageMenuItem(title: strings.findInPage, symbol: "magnifyingglass") { [weak self] in
                self?.pendingFindIndexPath = indexPath
            })
        }
        if environment.supportsMultipleWindows {
            items.append(PageMenuItem(title: strings.openInNewWindow, symbol: "rectangle.badge.plus") { [weak self] in
                guard let self else { return }
                self.delegate?.pageGrid(self, didRequestNewWindowFor: page)
            })
        }
        items.append(PageMenuItem(title: strings.close, symbol: "xmark", attributes: .destructive) { [weak self] in
            if let self {
                self.delegate?.pageGrid(self, didClose: page)
            }
        })
        return items
    }

    func contextMenuInteractionWillEnd(animator: UIContextMenuInteractionAnimating?) {
        let pendingFind = self.pendingFindIndexPath
        self.pendingFindIndexPath = nil

        animator?.addCompletion { [weak self] in
            guard let self = self else { return }

            // Handle pending find request first
            if #available(iOS 16.0, *), let indexPath = pendingFind,
               let cell = self.collectionView.cellForItem(at: indexPath) as? PageCell {
                self.dismissAllFindsExcept(cell)
                cell.presentFind()
                return  // Skip reload when presenting find
            }

            // Normal case: reload visible cells
            for cell in self.collectionView.visibleCells {
                if let pageCell = cell as? PageCell {
                    pageCell.reloadPage()
                }
            }
        }
    }
}

// MARK: - Find in Page

@available(iOS 16.0, *)
extension PageGridViewController {
    /// Highlights `keyword` in every visible page, and in pages that
    /// scroll into view later; nil clears it.
    public func highlightKeyword(_ keyword: String?) {
        currentHighlightKeyword = keyword
        for cell in collectionView.visibleCells {
            (cell as? PageCell)?.highlightKeyword(keyword)
        }
    }
}

// MARK: - Collection View Delegate

/// The grid's collection view delegate. It hands every call to the grid,
/// so no delegate method is part of the grid's own interface.
@MainActor
private final class GridCollectionDelegate: NSObject, UICollectionViewDelegate {

    weak var grid: PageGridViewController?

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        grid?.willDisplay(cell, at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        grid?.didSelectItem(at: indexPath)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        grid?.scrollingDidEnd()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            grid?.scrollingDidEnd()
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        grid?.contextMenuConfiguration(forItemAt: indexPath, point: point)
    }

    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
        grid?.contextMenuInteractionWillEnd(animator: animator)
    }
}
#endif
