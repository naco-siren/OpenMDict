//
//  PagePagerViewController.swift
//  PadReaderUI
//
//  The open pages one at a time, in a collection view that pages
//  sideways, with a page control at the bottom. The collection view
//  recycles its cells and its data source is keyed by page id, so opening
//  a page configures one cell, and a page whose content changes reloads in
//  the cell it has, rather than every page being torn down and rebuilt: a
//  web view released in the middle of a navigation stays held by WebKit.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

// MARK: - Delegate

/// What the user does with the pager's pages.
@MainActor
public protocol PagePagerViewControllerDelegate: AnyObject {
    /// The user followed a link that the page view's router turned into an
    /// entry of `sourceID` to open. `fragment` is the link's part after
    /// `#`, nil when it has none. After placing the opened page at index
    /// 0, pass the fragment to `scroll(toAnchor:)` to land on that element.
    func pagePager(_ pager: PagePagerViewController, didFollowLinkToEntry key: String, fragment: String?, inSource sourceID: String)
    /// The user chose the page view's search action on `selection` in a
    /// page of `sourceID`.
    func pagePager(_ pager: PagePagerViewController, didRequestSearchFor selection: String, inSource sourceID: String)
    /// The pager shows the page at `index`: after a swipe that changed the
    /// page, and after every `showPage(at:animated:)`, including a tap on
    /// the page control.
    func pagePager(_ pager: PagePagerViewController, didShowPageAt index: Int)
    /// The user closed `page` from its header. `page` is the copy the
    /// pager holds at the cell's current index, so it is current even
    /// after the page's content changed.
    func pagePager(_ pager: PagePagerViewController, didClose page: PageItem)
    /// A link in `page` that the page view's router handed back (a
    /// `.notify` route), with its scheme, for the app to act on.
    func pagePager(_ pager: PagePagerViewController, didInterceptLink url: URL, scheme: String, on page: PageItem)
}

@MainActor
public final class PagePagerViewController: UIViewController {

    // MARK: - Delegate

    public weak var delegate: (any PagePagerViewControllerDelegate)?

    // MARK: - Pager State

    private var pages: [PageItem] = []
    /// id → page, for the data source, which is keyed by the stable page id.
    private var pagesByID: [String: PageItem] = [:]
    public private(set) var currentPageIndex: Int = 0
    /// Read from the environment when first needed. Every configured cell is set to this step, so cells built later (at launch, while scrolling, after the list changes) show the step last chosen; `setZoomLevel(_:)` changes it.
    private lazy var currentZoomLevel: Int = environment.initialZoomLevel(for: .pager)
    private var bookmarkCancellable: AnyCancellable?
    private var openCountCancellable: AnyCancellable?
    private var enhanceCancellable: AnyCancellable?

    // MARK: - Safe Area (manual, as in the page grid)

    /// Constraint from collectionView.top → view.top, constant = effective safe area.
    /// We manage this manually instead of using `safeAreaLayoutGuide.topAnchor`
    /// because safeAreaLayoutGuide doesn't propagate from UINavigationController
    /// during a `UIViewControllerTransitionCoordinator.animate` block.
    private var collectionViewTopConstraint: NSLayoutConstraint!

    /// Effective safe area top: own value, falling back to parent's.
    private var effectiveSafeAreaTop: CGFloat {
        let myTop = view.safeAreaInsets.top
        if myTop > 0 { return myTop }
        return parent?.view.safeAreaInsets.top ?? 0
    }

    // MARK: - Pager UI

    private lazy var pagerLayout: UICollectionViewFlowLayout = {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero
        return layout
    }()

    private lazy var collectionView: UICollectionView = {
        let cv = UICollectionView(frame: .zero, collectionViewLayout: pagerLayout)
        cv.translatesAutoresizingMaskIntoConstraints = false
        // Full-width cells and native paging snap one page at a time, with no visible scroll indicator.
        cv.isPagingEnabled = true
        cv.showsHorizontalScrollIndicator = false
        cv.showsVerticalScrollIndicator = false
        cv.alwaysBounceVertical = false
        // Safe area is handled manually via collectionViewTopConstraint.
        cv.contentInsetAdjustmentBehavior = .never
        cv.backgroundColor = .clear
        cv.delegate = collectionDelegate
        return cv
    }()

    /// Lazy, so `configure(pages:currentIndex:)` works before the view loads: an owner may open a page before the pager is on screen. The first access builds the data source and the collection view.
    private lazy var dataSource: UICollectionViewDiffableDataSource<Int, String> = makeDataSource()

    private lazy var pageControlBackdrop: UIVisualEffectView = {
        let effect: UIVisualEffect
        if #available(iOS 26, *) {
            effect = UIGlassEffect(style: .clear)
        } else {
            effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        let v = UIVisualEffectView(effect: effect)
        v.translatesAutoresizingMaskIntoConstraints = false
        v.isHidden = true
        return v
    }()

    private lazy var pageControl: UIPageControl = {
        let pc = UIPageControl()
        pc.translatesAutoresizingMaskIntoConstraints = false
        pc.hidesForSinglePage = true
        pc.currentPageIndicatorTintColor = .label
        pc.pageIndicatorTintColor = .tertiaryLabel
        pc.addTarget(self, action: #selector(pageControlValueChanged), for: .valueChanged)
        pc.isHidden = true
        return pc
    }()

    private lazy var emptyView: PagePlaceholderView = {
        let v = PagePlaceholderView.empty(symbol: self.symbols.empty, message: self.strings.emptyMessage)
        v.translatesAutoresizingMaskIntoConstraints = false
        v.backgroundColor = .systemBackground
        return v
    }()

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        navigationItem.largeTitleDisplayMode = .never
        setupUI()
        showEmpty()

        // Refresh the bookmark button, the open-count row and the enhance strength of visible cells when the annotations change, as the page grid does.
        bookmarkCancellable = environment.annotations.bookmarkChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.bookmarksDidChange()
            }

        openCountCancellable = environment.annotations.openCountChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.openCountsDidChange()
            }

        enhanceCancellable = environment.annotations.enhanceStrengthChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshDarkModeEnhance()
            }
    }

    private func setupUI() {
        view.addSubview(collectionView)
        view.addSubview(emptyView)

        pageControlBackdrop.contentView.addSubview(pageControl)
        view.addSubview(pageControlBackdrop)

        // Manual safe area: topAnchor + constant (not safeAreaLayoutGuide — see comment above)
        collectionViewTopConstraint = collectionView.topAnchor.constraint(equalTo: view.topAnchor, constant: effectiveSafeAreaTop)

        NSLayoutConstraint.activate([
            collectionViewTopConstraint,
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            // Page control backdrop — centered at bottom
            pageControlBackdrop.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pageControlBackdrop.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),

            // Page control inside backdrop
            pageControl.topAnchor.constraint(equalTo: pageControlBackdrop.contentView.topAnchor, constant: 4),
            pageControl.bottomAnchor.constraint(equalTo: pageControlBackdrop.contentView.bottomAnchor, constant: -4),
            pageControl.leadingAnchor.constraint(equalTo: pageControlBackdrop.contentView.leadingAnchor, constant: 4),
            pageControl.trailingAnchor.constraint(equalTo: pageControlBackdrop.contentView.trailingAnchor, constant: -4),

            emptyView.topAnchor.constraint(equalTo: view.topAnchor),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        collectionViewTopConstraint.constant = effectiveSafeAreaTop
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        // Keep collectionView below nav bar (parent fallback for first transition)
        collectionViewTopConstraint.constant = effectiveSafeAreaTop

        // Capsule shape for page control backdrop
        if pageControlBackdrop.bounds.height > 0 {
            pageControlBackdrop.layer.cornerRadius = pageControlBackdrop.bounds.height / 2
            pageControlBackdrop.layer.masksToBounds = true
        }

        // Each page fills the collection view; native paging snaps per page.
        let size = collectionView.bounds.size
        if size.width > 0, size.height > 0, pagerLayout.itemSize != size {
            pagerLayout.itemSize = size
            pagerLayout.invalidateLayout()
            // Restore the current page after a bounds / orientation change once
            // the new contentSize has settled (defer to next runloop tick).
            let targetPage = currentPageIndex
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pagerLayout.itemSize.width > 0 else { return }
                self.scrollToPage(targetPage, animated: false)
            }
        }
    }

    // MARK: - Data Source

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Int, String> {
        let cellRegistration = UICollectionView.CellRegistration<PagerPageCell, String> { [weak self] cell, _, pageID in
            guard let self, let page = self.pagesByID[pageID] else { return }
            let environment = self.environment

            cell.configure(page, environment: environment)
            cell.setZoomLevel(self.currentZoomLevel)

            // Every configure wires the callbacks again, because reuse
            // clears them, so the fields captured from the page stay
            // current. The close handler finds the page by the cell's live
            // index, so it reports the current copy even after the page's
            // content changed.
            cell.pageView?.onOpenEntry = { [weak self] key, fragment in
                guard let self else { return }
                self.delegate?.pagePager(self, didFollowLinkToEntry: key, fragment: fragment, inSource: page.entry.sourceID)
            }
            cell.pageView?.onInterceptedLink = { [weak self] url, scheme in
                guard let self else { return }
                self.delegate?.pagePager(self, didInterceptLink: url, scheme: scheme, on: page)
            }
            cell.pageView?.onJumpSearch = { [weak self] text in
                guard let self else { return }
                self.delegate?.pagePager(self, didRequestSearchFor: text, inSource: page.entry.sourceID)
            }
            cell.pageView?.onEnhanceDarkModeStrengthChanged = { newStrength in
                environment.annotations.setEnhanceStrength(newStrength, forSource: page.entry.sourceID)
            }
            cell.pageView?.onBookmarkTapped = { [weak self, weak cell] isCurrentlyBookmarked in
                guard let self else { return }
                PageBookmarkActions.headerButtonTapped(
                    isCurrentlyBookmarked: isCurrentlyBookmarked, page: page, pageView: cell?.pageView,
                    presenter: self, strings: self.strings, annotations: environment.annotations)
            }
            cell.pageView?.onFindTapped = { [weak self, weak cell] in
                self?.dismissAllFindsExcept(cell)
            }
            cell.pageView?.onCloseTapped = { [weak self, weak cell] in
                guard let self, let cell,
                      let index = self.collectionView.indexPath(for: cell)?.item,
                      index < self.pages.count else { return }
                self.delegate?.pagePager(self, didClose: self.pages[index])
            }
        }

        return UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, pageID in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: pageID)
        }
    }

    // MARK: - Public API

    /// Shows `pages` with the one at `currentIndex` (clamped) in view. Page
    /// ids must be unique; a page appears at most once. Pages whose id was
    /// shown before keep their cell; a page whose content changed reloads
    /// in place. Works before the view loads.
    public func configure(pages: [PageItem], currentIndex: Int) {
        assert(PageItem.idsAreUnique(pages), "Page ids must be unique")
        let oldByID = pagesByID
        self.pages = pages
        self.pagesByID = Dictionary(pages.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })

        guard !pages.isEmpty else {
            showEmpty()
            return
        }

        showContent()

        // Build a snapshot of stable ids. Items present in both the shown and the new list keep their cell (and WKWebView); only new ids build a cell. Ids whose content changed (pending → loaded) are reconfigured in place so the same WKWebView reloads, without a teardown and rebuild.
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(pages.map { $0.id })
        let changedIDs = pages.compactMap { page -> String? in
            guard let old = oldByID[page.id], old.content != page.content else { return nil }
            return page.id
        }
        if !changedIDs.isEmpty {
            snapshot.reconfigureItems(changedIDs)
        }

        let safeIndex = max(0, min(currentIndex, pages.count - 1))
        currentPageIndex = safeIndex

        // Update page control
        pageControl.numberOfPages = pages.count
        pageControl.currentPage = safeIndex
        let showPager = pages.count > 1
        pageControl.isHidden = !showPager
        pageControlBackdrop.isHidden = !showPager

        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            // After the snapshot lands (and contentSize updates) jump to the
            // requested page.  viewDidLayoutSubviews also restores this on a
            // later bounds change, so a too-early call here is harmless.
            self?.scrollToPage(safeIndex, animated: false)
        }
    }

    /// Shows the page at `index` and tells the delegate; an index out of
    /// range does nothing.
    public func showPage(at index: Int, animated: Bool = false) {
        guard index >= 0, index < pages.count else { return }
        currentPageIndex = index
        pageControl.currentPage = index
        scrollToPage(index, animated: animated)
        delegate?.pagePager(self, didShowPageAt: index)
    }

    /// Scrolls the page at index 0 to the element with id `anchorID`, so
    /// place the page to scroll at index 0 first. When its cell is not laid
    /// out yet it tries once more on the next turn of the main queue. nil
    /// or empty does nothing.
    public func scroll(toAnchor anchorID: String?) {
        guard let anchor = anchorID, !anchor.isEmpty else { return }
        let indexPath = IndexPath(item: 0, section: 0)
        if let cell = collectionView.cellForItem(at: indexPath) as? PagerPageCell {
            cell.scroll(toAnchor: anchor)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let cell = self?.collectionView.cellForItem(at: indexPath) as? PagerPageCell else { return }
                cell.scroll(toAnchor: anchor)
            }
        }
    }

    // MARK: - Page Navigation

    /// Scroll to a page by setting the content offset directly.  Full-width
    /// cells mean `page * width` is exactly the snapped paging position.
    private func scrollToPage(_ page: Int, animated: Bool) {
        guard page >= 0, page < pages.count else { return }
        let pageWidth = collectionView.bounds.width
        guard pageWidth > 0 else { return }  // not laid out yet; viewDidLayoutSubviews restores
        collectionView.setContentOffset(CGPoint(x: CGFloat(page) * pageWidth, y: 0), animated: animated)
    }

    @objc private func pageControlValueChanged(_ sender: UIPageControl) {
        showPage(at: sender.currentPage, animated: true)
    }

    /// Sync `currentPageIndex` + page control from the scroll position after a
    /// user-driven swipe, and notify the delegate of the page change.
    private func syncCurrentPageFromScroll() {
        let pageWidth = collectionView.bounds.width
        guard pageWidth > 0, !pages.isEmpty else { return }
        let page = Int(round(collectionView.contentOffset.x / pageWidth))
        let clamped = min(max(0, page), pages.count - 1)
        guard clamped != currentPageIndex else { return }
        currentPageIndex = clamped
        pageControl.currentPage = clamped
        delegate?.pagePager(self, didShowPageAt: clamped)
    }

    // MARK: - Show / Hide States

    private func showContent() {
        emptyView.isHidden = true
        collectionView.isHidden = false
    }

    private func showEmpty() {
        emptyView.isHidden = false
        collectionView.isHidden = true
        pageControl.isHidden = true
        pageControlBackdrop.isHidden = true
        pages = []
        pagesByID = [:]
        currentPageIndex = 0
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Annotation Refresh

    private func bookmarksDidChange() {
        for cell in collectionView.visibleCells {
            (cell as? PagerPageCell)?.refreshBookmarkState()
        }
    }

    private func openCountsDidChange() {
        for cell in collectionView.visibleCells {
            (cell as? PagerPageCell)?.refreshOpenCount()
        }
    }

    // MARK: - Zoom

    public func setZoomLevel(_ level: Int) {
        currentZoomLevel = level
        for cell in collectionView.visibleCells {
            (cell as? PagerPageCell)?.setZoomLevel(level)
        }
    }

    /// Applies each visible page's source enhance strength again, after `enhanceStrengthChanges` emits.
    func refreshDarkModeEnhance() {
        for cell in collectionView.visibleCells {
            guard let pageCell = cell as? PagerPageCell,
                  let indexPath = collectionView.indexPath(for: cell),
                  let id = dataSource.itemIdentifier(for: indexPath),
                  let page = pagesByID[id] else { continue }
            pageCell.setDarkModeEnhance(strength: environment.annotations.enhanceStrength(forSource: page.entry.sourceID))
        }
    }

    /// As the grid's method of the same name.
    public func refreshEnhanceDarkModeVisibility() {
        for cell in collectionView.visibleCells {
            (cell as? PagerPageCell)?.pageView?.updateEnhanceDarkModeButtonVisibility()
        }
    }

    // MARK: - Find

    private func dismissAllFindsExcept(_ excludeCell: PagerPageCell?) {
        guard #available(iOS 16.0, *) else { return }
        for cell in collectionView.visibleCells {
            if let pageCell = cell as? PagerPageCell, pageCell !== excludeCell {
                pageCell.dismissFind()
            }
        }
    }

    /// Shows or hides the find navigator on the current page.
    @available(iOS 16.0, *)
    public func toggleFind() {
        let indexPath = IndexPath(item: currentPageIndex, section: 0)
        guard let cell = collectionView.cellForItem(at: indexPath) as? PagerPageCell else { return }
        if cell.isFindNavigatorVisible {
            cell.dismissFind()
        } else {
            cell.presentFind()
        }
    }

    // MARK: - Init

    private let environment: any PageEnvironment
    private let strings: PageCollectionStrings
    private let symbols: PageCollectionSymbols
    private let collectionDelegate = PagerCollectionDelegate()

    public init(environment: any PageEnvironment,
                strings: PageCollectionStrings = .english,
                symbols: PageCollectionSymbols = .standard) {
        self.environment = environment
        self.strings = strings
        self.symbols = symbols
        super.init(nibName: nil, bundle: nil)
        collectionDelegate.pager = self
    }

    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Collection View Events

extension PagePagerViewController {

    func willDisplay(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
        // Apply the source's enhance strength to cells scrolling into view; the source's setting may have changed while the cell was off screen or pooled.
        guard let pageCell = cell as? PagerPageCell,
              let id = dataSource.itemIdentifier(for: indexPath),
              let page = pagesByID[id] else { return }
        pageCell.setDarkModeEnhance(strength: environment.annotations.enhanceStrength(forSource: page.entry.sourceID))
    }

    func scrollingDidEnd(in scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        syncCurrentPageFromScroll()
    }
}

// MARK: - Collection View Delegate

/// The pager's collection view delegate. It hands every call to the
/// pager, so no delegate method is part of the pager's own interface.
@MainActor
private final class PagerCollectionDelegate: NSObject, UICollectionViewDelegate {

    weak var pager: PagePagerViewController?

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        pager?.willDisplay(cell, at: indexPath)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        pager?.scrollingDidEnd(in: scrollView)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            pager?.scrollingDidEnd(in: scrollView)
        }
    }
}
#endif
