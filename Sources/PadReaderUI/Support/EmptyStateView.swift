//
//  EmptyStateView.swift
//  PadReaderUI
//
//  A UIKit counterpart of iOS 17's `ContentUnavailableView`, which the
//  deployment target cannot use. Screens show it when they have nothing to
//  show yet, while work is in progress, or when something went wrong.
//
//  Layout (top to bottom):
//
//    [ icon                ]      large SF Symbol; hidden when nil
//    [ spinner + title row ]      spinner hidesWhenStopped → collapses
//    [ title               ]      instead of beside the spinner (entryList)
//    [ message             ]      multi-line body copy; hidden when nil
//    [ action button       ]      hidden when title is nil
//
//  The subviews are built once in `init` and reconfigured by
//  `configure(_:)`, so one instance can switch between states (for
//  example from loading to a failure) without rebuilding its layout.
//
//  Presets:
//
//    .placeholder(icon:title:message:…)
//        Empty, no-selection or neutral "nothing to show" states that fill
//        a screen. 60pt thin tertiaryLabel icon, title2 secondaryLabel
//        title, subheadline tertiaryLabel message.
//
//    .compact(icon:title:message:showsSpinner:…)
//        Status embedded in a list. 40pt regular icon, semibold 17 title
//        with an optional spinner beside it, regular 15 secondaryLabel
//        message, tighter spacing.
//
//    .loading(icon:title:message:)
//        In-progress states: `.compact` with the spinner running.
//
//    .warning(title:message:…)
//        The placeholder look with an orange warning triangle, for states
//        the user should notice.
//
//    .entryList(icon:title:message:)   (internal)
//        The empty state of a list of entries: a 48pt icon of unspecified
//        weight, a one-line semibold 17 title in its own row of the stack,
//        and a 14pt message, 12pt apart, at least 32pt from the view's
//        sides.
//
//  Apps add their own presets in extensions of `Configuration`, from its
//  public fields, each of which has a default and is mutable: the texts,
//  the icon's symbol, tint and weight, the title's font and the action.
//  The other fields (the icon's size, the text colours, the message's
//  font, the title's line limit and row, the spinner and the spacing) are
//  set only by the framework's own presets.
//

#if os(iOS)
import UIKit

@MainActor
public final class EmptyStateView: UIView {

    // MARK: - Configuration

    /// Visual prominence of the action button.
    public enum ActionStyle: Sendable {
        /// Transparent background, system-blue text and icon. For
        /// lightweight secondary actions that read like an inline link.
        case plain
        /// Solid systemBlue background with white text and icon. For the
        /// primary action of a surface, such as retrying a failed
        /// download. It carries imagePadding so a leading icon does not
        /// touch the title.
        case prominent
    }

    @MainActor
    public struct Configuration {
        // Icon
        public var iconSystemName: String?
        public var iconTint: UIColor = .tertiaryLabel
        public var iconWeight: UIImage.SymbolWeight = .thin
        /// Set only by the framework's presets.
        var iconPointSize: CGFloat = 60

        // Title (+ optional spinner on the same row)
        public var title: String?
        public var titleFont: UIFont = .preferredFont(forTextStyle: .title2)
        /// Set only by the framework's presets.
        var titleColor: UIColor = .secondaryLabel
        /// Set by the `.compact` and `.loading` presets.
        var showsSpinner: Bool = false

        // Message body
        public var message: String?
        /// Set only by the framework's presets.
        var messageColor: UIColor = .tertiaryLabel
        /// Set only by the framework's presets.
        var messageFont: UIFont = .preferredFont(forTextStyle: .subheadline)

        // Action button
        public var actionTitle: String?
        public var actionImageSystemName: String?
        public var actionStyle: ActionStyle = .plain
        public var actionHandler: (() -> Void)?

        // Layout spacing
        /// The distance between the rows. Set only by the framework's
        /// presets.
        var stackSpacing: CGFloat = 16
        /// The distance from the icon to the row below it. Set only by the
        /// framework's presets.
        var spacingAfterIcon: CGFloat = 24
        /// The least distance from the content to the view's leading and
        /// trailing edges. Set only by the framework's presets.
        var sideInset: CGFloat = 40
        /// The most lines the title takes; 0 lets it wrap. Set only by the
        /// framework's presets.
        var titleLineLimit: Int = 0
        /// Whether the title sits in a row beside the spinner, centered.
        /// When false it is a row of its own, aligned like a plain label,
        /// and the spinner's row shows only while the spinner runs. Set
        /// only by the framework's presets.
        var titleBesideSpinner: Bool = true

        /// The placeholder look with no content. Presets, including the
        /// ones apps declare in extensions, start from this.
        public init() {}
    }

    // MARK: - Subviews

    private let containerStack: UIStackView = {
        let s = UIStackView()
        s.translatesAutoresizingMaskIntoConstraints = false
        s.axis = .vertical
        s.alignment = .center
        return s
    }()

    private let iconView: UIImageView = {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFit
        return iv
    }()

    private let titleRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        return s
    }()

    private let spinner: UIActivityIndicatorView = {
        let s = UIActivityIndicatorView(style: .medium)
        // hidesWhenStopped lets the stack collapse the slot when no
        // loading state is shown, with no separate isHidden bookkeeping.
        s.hidesWhenStopped = true
        s.color = .secondaryLabel
        return s
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.textAlignment = .center
        l.numberOfLines = 0
        return l
    }()

    private let messageLabel: UILabel = {
        let l = UILabel()
        l.textAlignment = .center
        l.numberOfLines = 0
        return l
    }()

    /// Starts in the `.plain` style; `configure(_:)` replaces its
    /// configuration with the style each configuration asks for.
    private let actionButton: UIButton = UIButton(
        configuration: EmptyStateView.makeButtonConfig(style: .plain)
    )

    /// Builds a fresh UIButton.Configuration for a style. Both the initial
    /// button and `configure(_:)` use it, so each style always gets the
    /// same padding and insets.
    private static func makeButtonConfig(style: ActionStyle) -> UIButton.Configuration {
        switch style {
        case .plain:
            // Transparent background, system-blue text and icon, with
            // modest imagePadding so a leading icon does not touch the title.
            var cfg = UIButton.Configuration.plain()
            cfg.imagePadding = 6
            cfg.imagePlacement = .leading
            return cfg
        case .prominent:
            // Solid systemBlue; UIButton gives the title and icon a
            // contrasting white. Larger contentInsets give the primary
            // action its visual weight.
            var cfg = UIButton.Configuration.filled()
            cfg.imagePadding = 8
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18)
            cfg.cornerStyle = .medium
            cfg.imagePlacement = .leading
            return cfg
        }
    }

    /// Held here so the button's target can call it without the closure
    /// retaining `self`.
    private var actionHandler: (() -> Void)?

    /// Keep the content off the view's sides; `configure(_:)` sets how far.
    private lazy var leadingInset = containerStack.leadingAnchor.constraint(
        greaterThanOrEqualTo: leadingAnchor, constant: 40)
    private lazy var trailingInset = containerStack.trailingAnchor.constraint(
        lessThanOrEqualTo: trailingAnchor, constant: -40)

    // MARK: - Init

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupLayout()
        actionButton.addTarget(self, action: #selector(actionButtonTapped), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    private func setupLayout() {
        titleRow.addArrangedSubview(spinner)
        titleRow.addArrangedSubview(titleLabel)

        containerStack.addArrangedSubview(iconView)
        containerStack.addArrangedSubview(titleRow)
        containerStack.addArrangedSubview(messageLabel)
        containerStack.addArrangedSubview(actionButton)

        addSubview(containerStack)
        NSLayoutConstraint.activate([
            containerStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            containerStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            leadingInset,
            trailingInset,
        ])
    }

    // MARK: - Public API

    /// Applies a configuration. It can be called any number of times, so
    /// one instance switches between configurations (for example from
    /// loading to a failure) without recreating its subviews.
    public func configure(_ configuration: Configuration) {
        // Icon
        if let name = configuration.iconSystemName {
            iconView.image = UIImage(
                systemName: name,
                withConfiguration: UIImage.SymbolConfiguration(
                    pointSize: configuration.iconPointSize,
                    weight: configuration.iconWeight
                )
            )
            iconView.tintColor = configuration.iconTint
            iconView.isHidden = false
        } else {
            iconView.isHidden = true
            iconView.image = nil
        }

        // Spinner
        if configuration.showsSpinner {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }

        // Title
        placeTitle(besideSpinner: configuration.titleBesideSpinner, showsSpinner: configuration.showsSpinner)
        titleLabel.text = configuration.title
        titleLabel.textColor = configuration.titleColor
        titleLabel.font = configuration.titleFont
        titleLabel.numberOfLines = configuration.titleLineLimit
        // Beside the spinner, the title row stays visible while the title
        // or a running spinner has content: with the spinner
        // hidesWhenStopped and the label hidden when empty, the row
        // collapses by itself. In a row of its own, the title hides when
        // empty and placeTitle hides the spinner's row while it is stopped.
        titleLabel.isHidden = (configuration.title?.isEmpty ?? true)

        // Message
        messageLabel.text = configuration.message
        messageLabel.textColor = configuration.messageColor
        messageLabel.font = configuration.messageFont
        messageLabel.isHidden = (configuration.message?.isEmpty ?? true)

        // Action button. A fresh `UIButton.Configuration` for the requested
        // `actionStyle` replaces the whole background treatment (filled or
        // plain) on every call, because one instance may switch from a
        // plain action to a prominent one between configurations.
        if let actionTitle = configuration.actionTitle {
            var btnConfig = Self.makeButtonConfig(style: configuration.actionStyle)
            btnConfig.title = actionTitle
            if let imageName = configuration.actionImageSystemName {
                btnConfig.image = UIImage(systemName: imageName)
            } else {
                btnConfig.image = nil
            }
            actionButton.configuration = btnConfig
            actionButton.isHidden = false
            actionHandler = configuration.actionHandler
        } else {
            actionButton.isHidden = true
            actionHandler = nil
        }

        // Spacing
        containerStack.spacing = configuration.stackSpacing
        containerStack.setCustomSpacing(configuration.spacingAfterIcon, after: iconView)
        leadingInset.constant = configuration.sideInset
        trailingInset.constant = -configuration.sideInset
    }

    /// Puts the title in the spinner's row, or in a row of its own just
    /// below it.
    private func placeTitle(besideSpinner: Bool, showsSpinner: Bool) {
        if besideSpinner {
            if titleLabel.superview !== titleRow {
                titleLabel.removeFromSuperview()
                titleRow.addArrangedSubview(titleLabel)
            }
            titleLabel.textAlignment = .center
            titleRow.isHidden = false
        } else {
            if titleLabel.superview !== containerStack,
               let rowIndex = containerStack.arrangedSubviews.firstIndex(of: titleRow) {
                titleLabel.removeFromSuperview()
                containerStack.insertArrangedSubview(titleLabel, at: rowIndex + 1)
            }
            titleLabel.textAlignment = .natural
            // A row holding only a stopped spinner would still take the
            // stack's spacing.
            titleRow.isHidden = !showsSpinner
        }
    }

    // MARK: - Actions

    @objc private func actionButtonTapped() {
        actionHandler?()
    }
}

// MARK: - Configuration Presets

extension EmptyStateView.Configuration {

    /// "Nothing to show / no selection" presentation that fills a screen.
    /// Large thin icon, title2 and subheadline copy in tertiary tones.
    /// Callers may change any field before passing it to `configure(_:)`.
    public static func placeholder(
        icon: String?,
        title: String,
        message: String? = nil,
        actionTitle: String? = nil,
        actionImage: String? = nil,
        actionHandler: (() -> Void)? = nil
    ) -> Self {
        var c = Self()
        c.iconSystemName = icon
        c.title = title
        c.message = message
        c.actionTitle = actionTitle
        c.actionImageSystemName = actionImage
        c.actionHandler = actionHandler
        return c
    }

    /// Status presentation embedded in a scrollable list. Smaller icon
    /// (40pt regular), semibold 17 title with an optional spinner beside
    /// it, regular 15 secondary-color message. `.placeholder` is the
    /// larger look for a whole screen.
    public static func compact(
        icon: String?,
        title: String,
        message: String? = nil,
        showsSpinner: Bool = false,
        actionTitle: String? = nil,
        actionHandler: (() -> Void)? = nil
    ) -> Self {
        var c = Self()
        c.iconSystemName = icon
        c.iconPointSize = 40
        c.iconWeight = .regular
        c.iconTint = .secondaryLabel
        c.title = title
        c.titleFont = .systemFont(ofSize: 17, weight: .semibold)
        c.titleColor = .label
        c.showsSpinner = showsSpinner
        c.message = message
        c.messageFont = .systemFont(ofSize: 15)
        c.messageColor = .secondaryLabel
        c.stackSpacing = 8
        c.spacingAfterIcon = 12
        c.actionTitle = actionTitle
        c.actionHandler = actionHandler
        return c
    }

    /// In-progress presentation: `.compact` with the spinner running. A
    /// named preset, so call sites state that they show a loading state.
    public static func loading(
        icon: String?,
        title: String,
        message: String? = nil
    ) -> Self {
        compact(icon: icon, title: title, message: message, showsSpinner: true)
    }

    /// Presentation for a state the user should notice: the `.placeholder`
    /// look with an orange warning triangle.
    public static func warning(
        title: String,
        message: String? = nil,
        actionTitle: String? = nil,
        actionImage: String? = nil,
        actionHandler: (() -> Void)? = nil
    ) -> Self {
        var c = placeholder(
            icon: "exclamationmark.triangle",
            title: title,
            message: message,
            actionTitle: actionTitle,
            actionImage: actionImage,
            actionHandler: actionHandler
        )
        c.iconTint = .systemOrange
        return c
    }

    /// The empty state of a list of entries: a 48pt icon of unspecified
    /// weight, a one-line semibold 17pt title in its own row and a 14pt
    /// message, 12pt apart, kept 32pt from the list's sides.
    static func entryList(icon: String, title: String, message: String) -> Self {
        var c = Self()
        c.iconSystemName = icon
        c.iconPointSize = 48
        c.iconWeight = .unspecified
        c.iconTint = .tertiaryLabel
        c.title = title
        c.titleFont = .systemFont(ofSize: 17, weight: .semibold)
        c.titleColor = .secondaryLabel
        c.titleLineLimit = 1
        c.titleBesideSpinner = false
        c.message = message
        c.messageFont = .systemFont(ofSize: 14)
        c.messageColor = .tertiaryLabel
        c.stackSpacing = 12
        c.spacingAfterIcon = 12
        c.sideInset = 32
        return c
    }
}
#endif
