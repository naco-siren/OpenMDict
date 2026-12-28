//
//  WorkIndicatorViewController.swift
//  PadReaderUI
//
//  Covers a window while long-running work goes on in it, such as adding
//  a source.
//
//  The user cannot dismiss it: who started the work presents it and
//  dismisses it when the work is done, whatever came of it.
//

#if os(iOS)
import UIKit

/// A spinner over a message, on a card in front of the dimmed window.
@MainActor
public final class WorkIndicatorViewController: UIViewController {

    private let cardView: UIView = {
        let view = UIView()
        view.backgroundColor = .secondarySystemBackground
        view.layer.cornerRadius = 16
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private let spinner: UIActivityIndicatorView = {
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        return spinner
    }()

    private let messageLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .body)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    /// - Parameter message: What is going on, in the user's language.
    public init(message: String) {
        super.init(nibName: nil, bundle: nil)
        messageLabel.text = message
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.4)

        view.addSubview(cardView)
        cardView.addSubview(spinner)
        cardView.addSubview(messageLabel)

        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            cardView.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            cardView.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.8),

            spinner.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 32),
            spinner.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),

            messageLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 16),
            messageLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 24),
            messageLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -24),
            messageLabel.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -24),
        ])
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        spinner.startAnimating()
    }
}
#endif
