//
//  PagePlaceholderView.swift
//  PadReaderUI
//
//  ContentUnavailableView-style placeholder for the states a page area
//  shows instead of a page: nothing chosen, a page still waiting for its
//  source, and a page that ends without content.
//

#if os(iOS)
import UIKit

/// A lightweight view in the manner of ContentUnavailableView (iOS 17+),
/// available on every supported OS.
///
/// It is the page area's own placeholder, sized for a page view or a
/// detail column; other screens use `EmptyStateView`.
///
/// Each factory takes finished text, so the caller owns the wording and
/// its localization. The background is transparent; callers set
/// `backgroundColor` when they need one.
@MainActor
public final class PagePlaceholderView: UIView {

    // MARK: - Factory Methods

    /// The empty state of a page area: a large symbol over one line of
    /// prompt text.
    public static func empty(symbol: String, message: String) -> PagePlaceholderView {
        let view = PagePlaceholderView()
        view.configureEmpty(symbol: symbol, message: message)
        return view
    }

    /// The state of a page that waits for its source: a symbol, a row with
    /// a spinner and the title, and one line of detail.
    ///
    /// ```
    /// Column {
    ///     Icon(cup.and.saucer)
    ///     Row { Spinner, Title }
    ///     Message
    /// }
    /// ```
    public static func loading(title: String, message: String) -> PagePlaceholderView {
        let view = PagePlaceholderView()
        view.configureLoading(title: title, message: message)
        return view
    }

    /// A page that ends without content: an SF Symbol, a title and one line
    /// of detail, laid out like the loading state without its spinner.
    public static func status(symbol: String, title: String, message: String) -> PagePlaceholderView {
        let view = PagePlaceholderView()
        view.configureStatus(symbol: symbol, title: title, message: message)
        return view
    }

    // MARK: - Empty Layout

    private func configureEmpty(symbol: String, message: String) {
        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16

        let img = UIImageView(image: UIImage(systemName: symbol))
        img.tintColor = .tertiaryLabel
        img.preferredSymbolConfiguration = .init(pointSize: 64)
        stack.addArrangedSubview(img)

        let lbl = UILabel()
        lbl.text = message
        lbl.textColor = .secondaryLabel
        lbl.textAlignment = .center
        stack.addArrangedSubview(lbl)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -32),
        ])
    }

    // MARK: - Loading Layout

    private func configureLoading(title: String, message: String) {
        // Outer vertical stack
        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12

        // Icon
        let icon = UIImageView(image: UIImage(systemName: "cup.and.saucer"))
        icon.tintColor = .tertiaryLabel
        icon.preferredSymbolConfiguration = .init(pointSize: 36)
        stack.addArrangedSubview(icon)

        // Spinner + Title row
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8

        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        row.addArrangedSubview(spinner)

        let titleLbl = UILabel()
        titleLbl.text = title
        titleLbl.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLbl.textColor = .label
        titleLbl.numberOfLines = 0
        row.addArrangedSubview(titleLbl)

        stack.addArrangedSubview(row)

        // Message
        let msgLbl = UILabel()
        msgLbl.text = message
        msgLbl.font = .systemFont(ofSize: 13)
        msgLbl.textColor = .secondaryLabel
        msgLbl.textAlignment = .center
        msgLbl.numberOfLines = 0
        stack.addArrangedSubview(msgLbl)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 200),
        ])
    }

    // MARK: - Status Layout

    private func configureStatus(symbol: String, title: String, message: String) {
        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12

        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = .tertiaryLabel
        icon.preferredSymbolConfiguration = .init(pointSize: 36)
        stack.addArrangedSubview(icon)

        let titleLbl = UILabel()
        titleLbl.text = title
        titleLbl.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLbl.textColor = .label
        titleLbl.textAlignment = .center
        titleLbl.numberOfLines = 0
        stack.addArrangedSubview(titleLbl)

        let msgLbl = UILabel()
        msgLbl.text = message
        msgLbl.font = .systemFont(ofSize: 13)
        msgLbl.textColor = .secondaryLabel
        msgLbl.textAlignment = .center
        msgLbl.numberOfLines = 0
        stack.addArrangedSubview(msgLbl)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 240),
        ])
    }
}
#endif
