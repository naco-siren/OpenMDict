//
//  PagePreviewViewController.swift
//  PadReaderUI
//
//  The compact preview a page's context menu shows: its header only, so
//  the menu opens without loading a web view.
//

#if os(iOS)
import PadReaderCore
import UIKit

/// A context-menu preview of a page: a symbol, the page's title and its
/// source's title.
///
///   ╭──────────────────────────────╮
///   │  [symbol]  Title             │
///   │            Source title      │
///   ╰──────────────────────────────╯
///
/// The preview sizes itself to the wider of its two lines, so a short title
/// does not leave a wide empty card.
@MainActor
public final class PagePreviewViewController: UIViewController {

    /// - Parameters:
    ///   - page: The page to preview; it shows `displayTitle` and `sourceTitle`.
    ///   - symbol: The SF Symbol name for the leading icon.
    public init(page: PageItem, symbol: String) {
        super.init(nibName: nil, bundle: nil)

        view.backgroundColor = .systemFill

        // Leading icon
        let iconView = UIImageView(image: UIImage(systemName: symbol))
        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = .init(pointSize: 16, weight: .regular)

        // Title & subtitle
        let titleLabel = UILabel()
        titleLabel.text = page.displayTitle
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)

        let subtitleLabel = UILabel()
        subtitleLabel.text = page.sourceTitle
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = .secondaryLabel

        let titleStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        titleStack.axis = .vertical
        titleStack.spacing = 2

        // Main horizontal stack: icon + titles
        let mainStack = UIStackView(arrangedSubviews: [iconView, titleStack])
        mainStack.axis = .horizontal
        mainStack.spacing = 10
        mainStack.alignment = .center
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mainStack)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),
            mainStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            mainStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            mainStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])

        // Size based on content width: icon(24) + spacing(10) + title + padding(32)
        let titleWidth = max(titleLabel.intrinsicContentSize.width, subtitleLabel.intrinsicContentSize.width)
        let width = min(400, 24 + 10 + titleWidth + 32)
        preferredContentSize = CGSize(width: width, height: 72)
    }

    required init?(coder: NSCoder) { fatalError() }
}
#endif
