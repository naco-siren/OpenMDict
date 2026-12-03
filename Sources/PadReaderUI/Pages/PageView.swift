//
//  PageView.swift
//  PadReaderUI
//
//  One page: a header row (bookmark, title, subtitle, an optional
//  open-count row and toolbar buttons) over a web view showing the page's
//  HTML. Features are chosen when the view is built, so each screen turns
//  on only the controls it needs. Links in the page go through the
//  configuration's link policy and router, so the app gives its own
//  schemes their meaning.
//

#if os(iOS)
import PadReaderCore
import UIKit
import WebKit

// MARK: - PageView

@MainActor
public final class PageView: UIView {

    // MARK: - Callbacks

    /// A link the router routed to `.openEntry`. `fragment` carries the
    /// part of the link after `#`, so the caller can scroll the opened page
    /// to that element once it loads; nil when the link has none.
    public var onOpenEntry: ((_ key: String, _ fragment: String?) -> Void)?
    /// A link the router routed to `.notify`, with its scheme.
    public var onInterceptedLink: ((_ url: URL, _ scheme: String) -> Void)?

    /// Callbacks of optional controls, called only when the matching
    /// feature is on.
    public var onBookmarkTapped: ((_ isCurrentlyBookmarked: Bool) -> Void)?    // .bookmark
    public var onFindTapped: (() -> Void)?                                      // .findInPage
    public var onNewWindowTapped: (() -> Void)?                                 // .newWindowButton
    public var onCloseTapped: (() -> Void)?                                     // .closeButton
    public var onEnhanceDarkModeStrengthChanged: ((_ newStrength: EnhanceDarkModeStrength?) -> Void)? // .enhanceDarkMode
    public var onDragItemRequested: (() -> UIDragItem?)?                        // .dragInteraction
    public var onJumpSearch: ((_ selectedText: String) -> Void)?                // .jumpSearch

    // MARK: - State (read-only)

    public private(set) var isBookmarked: Bool = false
    /// The shown page's source, `""` when none.
    private(set) var currentSourceID: String = ""
    /// The markup of the page being shown.
    private(set) var currentMarkup: PageMarkup

    /// Keyword to highlight once the web view finishes loading. Set by
    /// `highlightKeyword(_:)`; applied when the load finishes.
    private(set) var pendingHighlightKeyword: String?

    /// Anchor id (from a link with a fragment) to scroll into view once
    /// the web view finishes loading. Set by `scroll(toAnchor:)` while the
    /// page is loading; consumed when the load finishes.
    private var pendingScrollAnchorId: String?

    /// Most recently applied anchor id. Repeated `scroll(toAnchor:)` calls
    /// with the same id (cell reuse, repeated configuration) are ignored,
    /// so the page does not jump on every render.
    private var lastAppliedAnchorId: String?

    /// True once the current load has finished. Reset to `false` in
    /// `loadHTMLContent` and `prepareForReuse()`. Decides whether
    /// `scroll(toAnchor:)` scrolls now or keeps the anchor until the load
    /// finishes.
    private var didFinishLoading = false

    // MARK: - Find Highlight
    //
    // The colour filter recolours the content element; the find layer sits
    // outside it, so highlights keep their colours. The page's find script
    // draws the dim overlay and the positioned highlights with copied font
    // metrics. The view only calls the script and uses a generation
    // counter to discard stale callbacks.

    /// Generation counter: callbacks from older find calls are discarded.
    private var findGeneration: UInt = 0

    // MARK: - Views

    private let containerView = UIView()
    public let headerView = UIView()
    private var bookmarkButton: UIButton?
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    private var openCountLabel: UILabel?
    private var infoRowView: UIView?
    public private(set) var webView: WKWebView!

    // Trailing toolbar buttons (optional)
    private var enhanceDarkModeButton: UIButton?
    private var findButton: UIButton?
    private var newWindowButton: UIButton?
    private var closeButton: UIButton?

    // MARK: - Configuration

    private let features: Features
    private let linkPolicy: PageLinkPolicy
    let linkRouting: (any PageLinkRouting)?
    private let strings: PageViewStrings
    private let domIDs: PageDOMIDs
    private let configuredMarkup: PageMarkup
    private let colorPreservingSelectors: [String]
    private let showsEnhanceControl: @MainActor () -> Bool
    private let openCountColor: @MainActor (Int) -> UIColor

    // MARK: - Private State

    /// The zoom step last set by `setZoomLevel(_:)`, applied again after
    /// each load.
    private(set) var currentZoomLevel: Int = ZoomLevel.defaultLevel
    private var enhanceStrength: EnhanceDarkModeStrength?
    private var isGridLayout: Bool = false
    private static let pendingOverlayTag = 9876
    /// Uniform size for all header toolbar buttons (bookmark, find, new-window, close).
    private static let headerButtonSize: CGFloat = 44

    /// The web view's navigation delegate and the header's drag delegate.
    /// They are separate objects, so no delegate method is part of the
    /// view's own interface.
    private let navigationDelegate = NavigationDelegate()
    private let dragDelegate = DragDelegate()

    // MARK: - Init

    public init(configuration: Configuration) {
        self.features = configuration.features
        self.linkPolicy = configuration.linkPolicy
        self.linkRouting = configuration.linkRouting
        self.strings = configuration.strings
        self.domIDs = configuration.domIDs
        self.configuredMarkup = configuration.markup
        self.currentMarkup = configuration.markup
        self.colorPreservingSelectors = configuration.colorPreservingSelectors
        self.showsEnhanceControl = configuration.showsEnhanceControl
        self.openCountColor = configuration.openCountColor
        super.init(frame: .zero)
        #if DEBUG
        // The scripts write each selector into a selector list as given, so
        // a top-level comma would apply the reverse filter outside the
        // recoloured element.
        for selector in colorPreservingSelectors where !PageViewScripts.isSingleComplexSelector(selector) {
            assertionFailure("Not one complex selector: \(selector)")
        }
        #endif
        navigationDelegate.view = self
        dragDelegate.view = self
        buildUI(configuration: configuration)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Colors

    /// Resolve a dynamic color at the **base** user-interface level.
    ///
    /// A page shown in an elevated presentation such as a sheet would
    /// otherwise get the *elevated* dark-mode variant of the system
    /// background (e.g. `#2C2C2E` instead of `#1C1C1E`). The colour filter
    /// maps a white page background to a fixed floor tone
    /// (`EnhanceDarkModeStrength.floorGrayLevel`, `#1C1C1C` at the standard
    /// tier) that is calibrated against the base-level color, so an
    /// elevated container shows through the 12 px body margin as a visibly
    /// lighter frame around the page. Pinning the level keeps the page
    /// looking the same wherever it is presented.
    private static func baseLevelColor(_ color: UIColor) -> UIColor {
        UIColor { traits in
            let base = UITraitCollection(traitsFrom: [
                traits, UITraitCollection(userInterfaceLevel: .base)
            ])
            return color.resolvedColor(with: base)
        }
    }

    // MARK: - Build UI

    private func buildUI(configuration: Configuration) {
        // Container
        containerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.layer.cornerRadius = configuration.cornerRadius
        containerView.layer.masksToBounds = configuration.cornerRadius > 0
        containerView.backgroundColor = Self.baseLevelColor(configuration.backgroundColor)
        addSubview(containerView)

        // Header
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.backgroundColor = Self.baseLevelColor(configuration.headerBackgroundColor)
        containerView.addSubview(headerView)

        // Bookmark button (leading) — added to headerStack below, not headerView directly
        if features.contains(.bookmark) {
            let btn = Self.makeHeaderButton(systemName: "bookmark")
            btn.addTarget(self, action: #selector(bookmarkButtonTapped), for: .touchUpInside)
            bookmarkButton = btn
        }

        // Title stack
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = configuration.titleFont
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = configuration.subtitleFont
        subtitleLabel.textColor = .secondaryLabel

        let titleStackViews: [UIView] = [titleLabel, subtitleLabel]

        // The open-count label is created here but added to a separate info row below
        if features.contains(.openCount) {
            let lbl = UILabel()
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.font = .italicSystemFont(ofSize: 11)
            lbl.isHidden = true
            openCountLabel = lbl
        }

        let titleStack = UIStackView(arrangedSubviews: titleStackViews)
        titleStack.axis = .vertical
        titleStack.spacing = 3
        titleStack.translatesAutoresizingMaskIntoConstraints = false

        // Trailing toolbar (optional)
        var toolbarButtons: [UIView] = []

        if features.contains(.enhanceDarkMode) {
            let btn = Self.makeHeaderButton(systemName: "moon.stars")
            btn.addTarget(self, action: #selector(enhanceButtonTapped(_:)), for: .touchUpInside)
            enhanceDarkModeButton = btn
            toolbarButtons.append(btn)
        }

        if features.contains(.findInPage) {
            if #available(iOS 16, *) {
                let btn = Self.makeHeaderButton(systemName: "magnifyingglass")
                btn.addTarget(self, action: #selector(findButtonTapped), for: .touchUpInside)
                findButton = btn
                toolbarButtons.append(btn)
            }
        }

        if features.contains(.newWindowButton) {
            let btn = Self.makeHeaderButton(systemName: "rectangle.badge.plus")
            btn.addTarget(self, action: #selector(newWindowButtonTapped), for: .touchUpInside)
            newWindowButton = btn
            toolbarButtons.append(btn)
        }

        if features.contains(.closeButton) {
            let btn = Self.makeHeaderButton(systemName: "xmark.circle.fill")
            btn.configurationUpdateHandler = { button in
                var config = button.configuration
                config?.baseForegroundColor = button.isHighlighted ? .systemRed : .secondaryLabel
                button.configuration = config
            }
            btn.addTarget(self, action: #selector(closeButtonTapped), for: .touchUpInside)
            closeButton = btn
            toolbarButtons.append(btn)
        }

        // Drag interaction on header
        if features.contains(.dragInteraction) {
            let drag = UIDragInteraction(delegate: dragDelegate)
            headerView.addInteraction(drag)
            headerView.isUserInteractionEnabled = true
        }

        // WebView
        let wv = WKWebView(frame: .zero, configuration: configuration.webViewConfiguration)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.navigationDelegate = navigationDelegate
        if features.contains(.findInPage) {
            if #available(iOS 16.0, *) {
                wv.isFindInteractionEnabled = true
            }
        }
        containerView.addSubview(wv)
        webView = wv

        // ── Header Row Layout ──
        // Compose-style:
        //   { 8, Bookmark, 8, Column{Title,Subtitle}, 8, Spacer, 8, Find, 8, NewWin, 8, Close, 8 }
        // Implemented as a single horizontal UIStackView(spacing: 8, margins: 8).
        // The open-count row is a separate strip below the header (see the info row below).
        // Title column keeps default compression resistance (750) so it displays
        // at full intrinsic width; the spacer fills whatever space remains.

        // Flexible spacer between title column and trailing buttons
        let spacer = UIView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        // Assemble header items in order
        var headerItems: [UIView] = []
        if let btn = bookmarkButton { headerItems.append(btn) }
        headerItems.append(titleStack)
        headerItems.append(spacer)
        headerItems.append(contentsOf: toolbarButtons)

        let headerStack = UIStackView(arrangedSubviews: headerItems)
        headerStack.axis = .horizontal
        headerStack.spacing = 8
        headerStack.alignment = .center
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.isLayoutMarginsRelativeArrangement = true
        headerStack.layoutMargins = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        headerView.addSubview(headerStack)

        // Info row (open count) — thin strip below header, hidden by default
        if features.contains(.openCount), let lbl = openCountLabel {
            let infoRow = UIView()
            infoRow.translatesAutoresizingMaskIntoConstraints = false
            infoRow.backgroundColor = .quaternarySystemFill
            infoRow.isHidden = true
            containerView.addSubview(infoRow)

            infoRow.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.leadingAnchor.constraint(equalTo: infoRow.leadingAnchor, constant: 60),
                lbl.trailingAnchor.constraint(lessThanOrEqualTo: infoRow.trailingAnchor, constant: -16),
                lbl.centerYAnchor.constraint(equalTo: infoRow.centerYAnchor),
            ])

            infoRowView = infoRow
        }

        // Constraints
        let webViewTopAnchor = infoRowView?.bottomAnchor ?? headerView.bottomAnchor

        NSLayoutConstraint.activate([
            // Self → containerView
            containerView.topAnchor.constraint(equalTo: self.topAnchor),
            containerView.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: self.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: self.bottomAnchor),

            // Header
            headerView.topAnchor.constraint(equalTo: containerView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: configuration.headerHeight),

            // Header stack fills headerView
            headerStack.topAnchor.constraint(equalTo: headerView.topAnchor),
            headerStack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            headerStack.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            headerStack.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),

            // WebView
            webView.topAnchor.constraint(equalTo: webViewTopAnchor),
            webView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])

        // Info row constraints (if present)
        if let infoRow = infoRowView {
            NSLayoutConstraint.activate([
                infoRow.topAnchor.constraint(equalTo: headerView.bottomAnchor),
                infoRow.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
                infoRow.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
                infoRow.heightAnchor.constraint(equalToConstant: 22),
            ])
        }
    }

    // MARK: - Public: Configure

    public func configure(title: String, sourceTitle: String, sourceID: String, isBookmarked: Bool) {
        titleLabel.text = title
        subtitleLabel.text = sourceTitle
        currentSourceID = sourceID
        self.isBookmarked = isBookmarked
        updateBookmarkAppearance()
    }

    public func prepareForReuse() {
        onOpenEntry = nil
        onInterceptedLink = nil
        onBookmarkTapped = nil
        onFindTapped = nil
        onNewWindowTapped = nil
        onCloseTapped = nil
        onDragItemRequested = nil
        onJumpSearch = nil
        onEnhanceDarkModeStrengthChanged = nil
        isBookmarked = false
        enhanceStrength = nil
        filtersInjected = false
        isGridLayout = false
        currentSourceID = ""
        pendingHighlightKeyword = nil
        pendingScrollAnchorId = nil
        lastAppliedAnchorId = nil
        didFinishLoading = false
        clearFindHighlights()
        updateBookmarkAppearance()
        updateEnhanceDarkModeButtonAppearance()
        openCountLabel?.isHidden = true
        infoRowView?.isHidden = true
        removePendingOverlay()
    }

    // MARK: - Public: State

    public func setBookmarked(_ flag: Bool) {
        isBookmarked = flag
        updateBookmarkAppearance()
    }

    /// Shows the open-count row with `count`, or hides it when `count` is
    /// nil. Does nothing without the `.openCount` feature.
    public func setOpenCount(_ count: Int?) {
        guard let label = openCountLabel else { return }
        if let count {
            label.text = strings.openCount(count)
            label.textColor = openCountColor(count)
            label.isHidden = false
            infoRowView?.isHidden = false
        } else {
            label.isHidden = true
            infoRowView?.isHidden = true
        }
    }

    public func setZoomLevel(_ level: Int) {
        currentZoomLevel = level
        let js = PageViewScripts.bodyFontSize(percent: level)
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    public func setGridLayout(_ grid: Bool) {
        isGridLayout = grid
        updateEnhanceDarkModeButtonVisibility()
    }

    public func setDarkModeEnhance(strength: EnhanceDarkModeStrength?) {
        enhanceStrength = strength
        webView.overrideUserInterfaceStyle = strength != nil ? .light : .unspecified
        applyDarkModeFilter()
        updateEnhanceDarkModeButtonAppearance()
        updateEnhanceDarkModeButtonVisibility()
    }

    // MARK: - Colour Filter
    //
    // In dark appearance with a strength set, the page's content is
    // inverted through a gamma-aware transfer table (an inline SVG
    // `feComponentTransfer`), so background levels stay distinguishable in
    // the dark end where a plain `invert(1)` flattens them along the sRGB
    // gamma curve, and its hue is rotated back. Images, video, pictures and
    // inline SVG get the reverse filter, which restores their own colours,
    // and so do the elements the configuration's colour-preserving
    // selectors name. The scripts come from `PageViewScripts`.

    /// Whether the full set of SVG filters has been injected into the current page.
    private var filtersInjected = false

    /// Injects the filters of every tier with their CSS rules and activates
    /// `tier`, all in one `evaluateJavaScript` call, so nothing runs between
    /// injection and activation. Later tier switches only need
    /// `applyDarkModeTier(_:)`.
    private func injectAllDarkModeFilters(activating tier: EnhanceDarkModeStrength) {
        let js = PageViewScripts.injectColorFilter(
            activating: tier,
            markup: currentMarkup,
            ids: domIDs,
            colorPreservingSelectors: colorPreservingSelectors
        )
        webView.evaluateJavaScript(js, completionHandler: nil)
        filtersInjected = true
    }

    /// Sets or removes the tier attribute on the `html` element.
    private func applyDarkModeTier(_ strength: EnhanceDarkModeStrength?) {
        webView.evaluateJavaScript(PageViewScripts.setFilterTier(strength), completionHandler: nil)
    }

    private func applyDarkModeFilter() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        if let strength = enhanceStrength, isDark {
            if !filtersInjected {
                // First time — inject all filters AND activate tier in one JS call.
                injectAllDarkModeFilters(activating: strength)
            } else {
                // Filters already present — just switch the data attribute.
                applyDarkModeTier(strength)
            }
        } else {
            let js = PageViewScripts.removeColorFilter(markup: currentMarkup, ids: domIDs)
            webView.evaluateJavaScript(js, completionHandler: nil)
            filtersInjected = false
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            if enhanceStrength != nil {
                applyDarkModeFilter()
            }
            updateEnhanceDarkModeButtonVisibility()
        }
    }

    // MARK: - Public: Content

    /// Loads a page. `markup` is the markup the page was rendered with;
    /// without one, the configuration's is used.
    public func loadHTMLContent(_ html: String, baseURL: URL? = nil, markup: PageMarkup? = nil) {
        currentMarkup = markup ?? configuredMarkup
        didFinishLoading = false  // set again once this load finishes
        // `loadPage` uses `load(_:mimeType:characterEncodingName:baseURL:)`
        // rather than `loadHTMLString`, which on iOS does not reliably honor
        // `<meta charset>` and decodes the bytes as Latin-1: text such as a
        // middle dot arrived as two Latin-1 characters. The explicit
        // encoding tells WebKit to decode as UTF-8.
        webView.loadPage(html: html, baseURL: baseURL)
    }

    /// Scrolls to the element with the id `anchorID`, now when the page has
    /// finished loading, or once it does. Nil clears a pending scroll
    /// without moving the page. Repeating the last id does nothing, so cell
    /// reuse does not scroll the page again.
    public func scroll(toAnchor anchorID: String?) {
        guard let anchorID, !anchorID.isEmpty else {
            pendingScrollAnchorId = nil
            return
        }
        guard anchorID != lastAppliedAnchorId else { return }

        if didFinishLoading {
            applyScrollAnchorJS(anchorID)
            lastAppliedAnchorId = anchorID
        } else {
            pendingScrollAnchorId = anchorID
        }
    }

    /// Anchor ids can hold `#`, dots, quotes and slashes, so the script
    /// receives the id as an encoded JSON string, never by concatenation.
    private func applyScrollAnchorJS(_ anchorId: String) {
        guard let js = PageViewScripts.scrollToAnchor(anchorId) else { return }
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// Covers the page with the loading placeholder while it waits for its
    /// source. Does nothing without `.pendingOverlay` or while an overlay
    /// is shown.
    public func showPendingOverlay(title: String, sourceTitle: String) {
        guard features.contains(.pendingOverlay) else { return }
        guard containerView.viewWithTag(Self.pendingOverlayTag) == nil else { return }
        addOverlay(PagePlaceholderView.loading(
            title: strings.loadingTitle(title),
            message: strings.loadingMessage(sourceTitle)
        ))
    }

    /// Covers the page with a status placeholder (an SF Symbol, a title and a
    /// line of detail), replacing any overlay already shown.
    public func showStatusOverlay(symbol: String, title: String, message: String) {
        guard features.contains(.pendingOverlay) else { return }
        removePendingOverlay()
        addOverlay(PagePlaceholderView.status(symbol: symbol, title: title, message: message))
    }

    private func addOverlay(_ overlay: PagePlaceholderView) {
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.tag = Self.pendingOverlayTag
        overlay.backgroundColor = containerView.backgroundColor == .clear
            ? .systemBackground
            : containerView.backgroundColor
        containerView.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: webView.topAnchor),
            overlay.leadingAnchor.constraint(equalTo: webView.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: webView.trailingAnchor),
            overlay.bottomAnchor.constraint(equalTo: webView.bottomAnchor),
        ])
    }

    public func removePendingOverlay() {
        containerView.viewWithTag(Self.pendingOverlayTag)?.removeFromSuperview()
    }

    // MARK: - Public: Interaction

    public func setWebViewInteractive(_ interactive: Bool) {
        webView.isUserInteractionEnabled = interactive
        containerView.alpha = interactive ? 1.0 : 0.95
    }

    /// Hides or shows the header's find button, for layouts where finding
    /// in the page does not apply.
    public func setFindInPageHidden(_ hidden: Bool) {
        findButton?.isHidden = hidden
    }

    public func isPointInHeader(_ point: CGPoint) -> Bool {
        let pointInContainer = convert(point, to: containerView)
        return headerView.frame.contains(pointInContainer)
    }

    @available(iOS 16.0, *)
    public func presentFind() {
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    @available(iOS 16.0, *)
    public func dismissFind() {
        webView.findInteraction?.dismissFindNavigator()
    }

    public var isFindNavigatorVisible: Bool {
        guard #available(iOS 16.0, *) else { return false }
        return webView.findInteraction?.isFindNavigatorVisible ?? false
    }

    public func highlightKeyword(_ keyword: String?) {
        pendingHighlightKeyword = keyword
        clearFindHighlights()

        guard let keyword, !keyword.isEmpty else { return }

        findGeneration &+= 1
        let gen = findGeneration

        let js = PageViewScripts.highlight(keyword)
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            // Discard a stale callback (the query changed before the script answered).
            guard let self, self.findGeneration == gen else { return }
            // The script draws the dim overlay and the highlights itself.
            // It returns the highlight rects as JSON, which the view does not need.
            _ = result
        }
    }

    /// Removes the find script's dim overlay, highlights and marks.
    private func clearFindHighlights() {
        findGeneration &+= 1  // invalidate any in-flight JS callbacks
        webView?.evaluateJavaScript(PageViewScripts.clearHighlights, completionHandler: nil)
    }

    // MARK: - Static: Jump Search Menu

    /// Registers the "Jump Search" edit-menu item for every page view.
    /// Before iOS 26 it is a `UIMenuItem`, which cannot show an icon; from
    /// iOS 26 `buildMenu(with:)` adds it with an SF Symbol instead.
    public static func registerJumpSearchMenuItem(title: String) {
        if #available(iOS 26, *) {
            // Jump Search is provided via buildMenu(with:) override below
        } else {
            let item = UIMenuItem(title: title, action: #selector(jumpSearchAction(_:)))
            UIMenuController.shared.menuItems = [item]
        }
    }

    // MARK: - Private: Header Button Factory

    /// Create a uniformly-sized header toolbar button (44×44 touch target).
    private static func makeHeaderButton(systemName: String) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: systemName)
        config.baseForegroundColor = .secondaryLabel
        let btn = UIButton(configuration: config)
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: headerButtonSize),
            btn.heightAnchor.constraint(equalToConstant: headerButtonSize),
        ])
        return btn
    }

    // MARK: - Private: Bookmark Appearance

    private func updateBookmarkAppearance() {
        guard let btn = bookmarkButton else { return }
        var config = btn.configuration
        let imageName = isBookmarked ? "bookmark.fill" : "bookmark"
        config?.image = UIImage(systemName: imageName)
        config?.baseForegroundColor = isBookmarked ? nil : .secondaryLabel
        btn.configuration = config
    }

    // MARK: - Private: Button Actions

    @objc private func bookmarkButtonTapped() {
        onBookmarkTapped?(isBookmarked)
    }

    @objc private func findButtonTapped() {
        onFindTapped?()  // Notify consumer (e.g. dismiss other finds)
        if #available(iOS 16.0, *) {
            presentFind()
        }
    }

    @objc private func newWindowButtonTapped() {
        onNewWindowTapped?()
    }

    @objc private func closeButtonTapped() {
        onCloseTapped?()
    }

    @objc private func enhanceButtonTapped(_ sender: UIButton) {
        guard let parentVC = sequence(first: self as UIResponder, next: { $0.next })
                .compactMap({ $0 as? UIViewController }).first else { return }

        let sliderVC = EnhanceSliderViewController(
            current: enhanceStrength,
            strings: strings.enhanceSlider,
            onPreview: { [weak self] strength in
                // Real-time preview while dragging — apply filter without persisting.
                // On iOS 17 this updates the WebView in real time; on iOS 16/18/26,
                // WKWebView defers evaluateJavaScript during UITrackingRunLoopMode,
                // so the visual update happens on finger lift (sliderEnded fallback).
                guard let self else { return }
                self.enhanceStrength = strength
                let desired: UIUserInterfaceStyle = strength != nil ? .light : .unspecified
                if self.webView.overrideUserInterfaceStyle != desired {
                    self.webView.overrideUserInterfaceStyle = desired
                }
                self.applyDarkModeFilter()
                self.updateEnhanceDarkModeButtonAppearance()
            },
            onCommit: { [weak self] strength in
                // Persist final value on popover dismiss.
                self?.onEnhanceDarkModeStrengthChanged?(strength)
            }
        )

        // Wrap in UINavigationController for a centered title bar.
        let nav = UINavigationController(rootViewController: sliderVC)
        nav.modalPresentationStyle = .popover
        nav.preferredContentSize = sliderVC.fittingSize
        if let popover = nav.popoverPresentationController {
            popover.sourceView = sender
            popover.sourceRect = sender.bounds
            popover.permittedArrowDirections = [.up, .down]
            popover.delegate = sliderVC.popoverDelegate
        }
        parentVC.present(nav, animated: true)
    }

    private func updateEnhanceDarkModeButtonAppearance() {
        guard let btn = enhanceDarkModeButton else { return }
        var config = btn.configuration
        let isOn = enhanceStrength != nil
        config?.image = UIImage(systemName: isOn ? "moon.stars.fill" : "moon.stars")
        config?.baseForegroundColor = isOn ? .systemYellow : .secondaryLabel
        btn.configuration = config
    }

    /// Shows the enhance button only in dark appearance, outside the grid
    /// layout, and while `showsEnhanceControl` allows it.
    public func updateEnhanceDarkModeButtonVisibility() {
        guard let btn = enhanceDarkModeButton else { return }
        let isDark = traitCollection.userInterfaceStyle == .dark
        btn.isHidden = isGridLayout || !isDark || !showsEnhanceControl()
    }

    /// Whether the configuration allows the enhance control now. The page
    /// grid's context menu reads it, so its enhance item and the header's
    /// button follow one setting.
    var allowsEnhanceControl: Bool { showsEnhanceControl() }
}

// MARK: - Navigation

extension PageView {

    /// The decision for one navigation of the web view. A link the router
    /// sends to a callback calls it before the decision is returned.
    func navigationPolicy(for url: URL?, isOtherNavigation: Bool) -> WKNavigationActionPolicy {
        let outcome = PageNavigation.outcome(
            for: url,
            isOtherNavigation: isOtherNavigation,
            documentURL: webView.url,
            policy: linkPolicy,
            routing: linkRouting,
            context: PageLinkContext(
                sourceID: currentSourceID.isEmpty ? nil : currentSourceID,
                documentURL: webView.url
            )
        )
        switch outcome {
        case .allow:
            return .allow
        case .cancel:
            return .cancel
        case .openEntry(let key, let fragment):
            onOpenEntry?(key, fragment)
            return .cancel
        case .notify(let url, let scheme):
            onInterceptedLink?(url, scheme)
            return .cancel
        }
    }

    /// Re-applies the view's state to a page that has just loaded: the
    /// zoom, the colour filter, a pending highlight and a pending anchor.
    func webViewDidFinishNavigation() {
        didFinishLoading = true

        // Apply zoom to this page if non-default
        if currentZoomLevel != ZoomLevel.defaultLevel {
            let js = PageViewScripts.bodyFontSize(percent: currentZoomLevel)
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        // Apply the colour filter if it is on for this page's source.
        // Reset filtersInjected so the full SVG+CSS payload is re-injected
        // into this freshly loaded page.
        filtersInjected = false
        if enhanceStrength != nil {
            applyDarkModeFilter()
        }

        // Apply pending highlight keyword (set before WebView finished loading)
        if let keyword = pendingHighlightKeyword, !keyword.isEmpty {
            highlightKeyword(keyword)
        }

        // Apply a pending anchor scroll, set by `scroll(toAnchor:)` before
        // this load finished (for example a link with a fragment that
        // opened a new page).
        if let anchorId = pendingScrollAnchorId {
            pendingScrollAnchorId = nil
            applyScrollAnchorJS(anchorId)
            lastAppliedAnchorId = anchorId
        }
    }
}

// MARK: - Drag

extension PageView {

    /// The items a drag of the header carries.
    func dragItemsForBeginning() -> [UIDragItem] {
        guard let item = onDragItemRequested?() else { return [] }
        return [item]
    }

    /// The preview a drag of the header lifts: the whole page, with its corners.
    func dragLiftingPreview() -> UITargetedDragPreview? {
        let params = UIDragPreviewParameters()
        params.visiblePath = UIBezierPath(roundedRect: containerView.bounds, cornerRadius: containerView.layer.cornerRadius)
        return UITargetedDragPreview(view: containerView, parameters: params)
    }
}

// MARK: - Jump Search (edit menu, responder chain)

extension PageView {
    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(jumpSearchAction(_:)) {
            // On iOS 26+, Jump Search is injected via buildMenu — suppress UIMenuItem path
            if #available(iOS 26, *) { return false }
            return features.contains(.jumpSearch) && onJumpSearch != nil
        }
        return super.canPerformAction(action, withSender: sender)
    }

    @objc func jumpSearchAction(_ sender: Any?) {
        webView.evaluateJavaScript(PageViewScripts.selectedText) { [weak self] result, _ in
            if let text = result as? String, !text.isEmpty {
                self?.onJumpSearch?(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    // MARK: - iOS 26+ Context Menu (with icon)

    public override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard #available(iOS 26, *),
              builder.system == .context,
              features.contains(.jumpSearch),
              onJumpSearch != nil else { return }
        let action = UIAction(
            title: strings.jumpSearch,
            image: UIImage(systemName: "sparkle.magnifyingglass")
        ) { [weak self] _ in
            self?.jumpSearchAction(nil)
        }
        builder.insertChild(
            UIMenu(options: .displayInline, children: [action]),
            atEndOfMenu: .root
        )
    }
}

// MARK: - Delegate proxies

/// The web view's navigation delegate. It hands each decision and each
/// finished load to the page view.
@MainActor
private final class NavigationDelegate: NSObject, WKNavigationDelegate {

    weak var view: PageView?

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(view?.navigationPolicy(
            for: navigationAction.request.url,
            isOtherNavigation: navigationAction.navigationType == .other
        ) ?? .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        view?.webViewDidFinishNavigation()
    }
}

/// The header's drag delegate. It asks the page view for the items and the
/// lifting preview.
@MainActor
private final class DragDelegate: NSObject, UIDragInteractionDelegate {

    weak var view: PageView?

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        view?.dragItemsForBeginning() ?? []
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        view?.dragLiftingPreview()
    }
}
#endif
