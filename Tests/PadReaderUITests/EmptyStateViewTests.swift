#if os(iOS)
import Testing
import UIKit
@testable import PadReaderUI

/// Pins the look of each `EmptyStateView` preset, so screens that use them
/// keep their appearance.
@MainActor
@Suite
struct EmptyStateViewTests {

    @Test("placeholder: 60pt thin tertiaryLabel icon, title2 and subheadline copy")
    func placeholderPreset() {
        let handler: () -> Void = {}
        let c = EmptyStateView.Configuration.placeholder(
            icon: "tray",
            title: "Title",
            message: "Message",
            actionTitle: "Act",
            actionImage: "plus",
            actionHandler: handler
        )
        #expect(c.iconSystemName == "tray")
        #expect(c.iconPointSize == 60)
        #expect(c.iconWeight == .thin)
        #expect(c.iconTint == .tertiaryLabel)
        #expect(c.title == "Title")
        #expect(c.titleColor == .secondaryLabel)
        #expect(c.titleFont == .preferredFont(forTextStyle: .title2))
        #expect(c.message == "Message")
        #expect(c.messageColor == .tertiaryLabel)
        #expect(c.messageFont == .preferredFont(forTextStyle: .subheadline))
        #expect(c.showsSpinner == false)
        #expect(c.actionTitle == "Act")
        #expect(c.actionImageSystemName == "plus")
        #expect(c.actionStyle == .plain)
        #expect(c.actionHandler != nil)
        #expect(c.stackSpacing == 16)
        #expect(c.spacingAfterIcon == 24)
    }

    @Test("compact: 40pt regular secondaryLabel icon, semibold 17 title, spacing 8/12")
    func compactPreset() {
        let c = EmptyStateView.Configuration.compact(
            icon: "magnifyingglass", title: "Title", message: "Message"
        )
        #expect(c.iconSystemName == "magnifyingglass")
        #expect(c.iconPointSize == 40)
        #expect(c.iconWeight == .regular)
        #expect(c.iconTint == .secondaryLabel)
        #expect(c.titleFont == .systemFont(ofSize: 17, weight: .semibold))
        #expect(c.titleColor == .label)
        #expect(c.messageFont == .systemFont(ofSize: 15))
        #expect(c.messageColor == .secondaryLabel)
        #expect(c.showsSpinner == false)
        #expect(c.stackSpacing == 8)
        #expect(c.spacingAfterIcon == 12)
        #expect(c.actionTitle == nil)
    }

    @Test("loading: the compact look with the spinner running")
    func loadingPreset() {
        let c = EmptyStateView.Configuration.loading(icon: nil, title: "Working")
        #expect(c.showsSpinner)
        #expect(c.iconSystemName == nil)
        #expect(c.iconPointSize == 40)
        #expect(c.iconWeight == .regular)
        #expect(c.title == "Working")
        #expect(c.stackSpacing == 8)
        #expect(c.spacingAfterIcon == 12)
        #expect(c.actionTitle == nil)
    }

    @Test("warning: the placeholder look with an orange triangle")
    func warningPreset() {
        let c = EmptyStateView.Configuration.warning(
            title: "Title", message: "Message", actionTitle: "Close"
        )
        #expect(c.iconSystemName == "exclamationmark.triangle")
        #expect(c.iconTint == .systemOrange)
        #expect(c.iconPointSize == 60)
        #expect(c.iconWeight == .thin)
        #expect(c.titleColor == .secondaryLabel)
        #expect(c.messageColor == .tertiaryLabel)
        #expect(c.showsSpinner == false)
        #expect(c.title == "Title")
        #expect(c.message == "Message")
        #expect(c.actionTitle == "Close")
        #expect(c.actionStyle == .plain)
        #expect(c.stackSpacing == 16)
        #expect(c.spacingAfterIcon == 24)
    }

    @Test("A configuration built from the public initializer has the placeholder defaults")
    func publicInitializerDefaults() {
        let c = EmptyStateView.Configuration()
        #expect(c.iconSystemName == nil)
        #expect(c.iconPointSize == 60)
        #expect(c.iconWeight == .thin)
        #expect(c.iconTint == .tertiaryLabel)
        #expect(c.actionStyle == .plain)
        #expect(c.actionHandler == nil)
    }

    @Test("The view accepts every preset in turn")
    func reconfigures() {
        let view = EmptyStateView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        view.configure(.loading(icon: "hourglass", title: "Working"))
        view.configure(.warning(title: "Title", actionTitle: "Close", actionHandler: {}))
        view.configure(.placeholder(icon: nil, title: "Empty"))
        view.configure(.compact(icon: "tray", title: "None"))
    }

    @Test("entryList: 48pt tertiaryLabel icon of unspecified weight, one-line semibold 17 title in its own row, 12pt spacing, 32pt sides")
    func entryListPreset() throws {
        let c = EmptyStateView.Configuration.entryList(icon: "tray", title: "T", message: "M")
        #expect(c.iconSystemName == "tray")
        #expect(c.iconPointSize == 48)
        #expect(c.iconWeight == .unspecified)
        #expect(c.iconTint == .tertiaryLabel)
        #expect(c.title == "T")
        #expect(c.titleFont == .systemFont(ofSize: 17, weight: .semibold))
        #expect(c.titleColor == .secondaryLabel)
        #expect(c.message == "M")
        #expect(c.messageFont == .systemFont(ofSize: 14))
        #expect(c.messageColor == .tertiaryLabel)
        #expect(c.showsSpinner == false)
        #expect(c.stackSpacing == 12)
        #expect(c.spacingAfterIcon == 12)
        #expect(c.sideInset == 32)
        #expect(c.titleLineLimit == 1)
        #expect(c.titleBesideSpinner == false)
        #expect(c.actionTitle == nil)
        #expect(c.actionHandler == nil)

        // A message too long for one line widens the content to the insets.
        let message = String(repeating: "A message long enough to wrap. ", count: 6)
        let view = EmptyStateView(frame: .zero)
        view.configure(.entryList(icon: "tray", title: "T", message: message))
        let window = PageInspection.host(view, style: .light)
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: 240, height: 600)
        view.frame = window.bounds
        window.layoutIfNeeded()

        let labels = PageInspection.descendants(of: view).compactMap { $0 as? UILabel }
        let messageLabel = try #require(labels.first { $0.text == message })
        let titleLabel = try #require(labels.first { $0.text == "T" })
        let messageFrame = messageLabel.convert(messageLabel.bounds, to: window)
        #expect(messageFrame.minX >= 32)
        #expect(messageFrame.minX < 40)
        #expect(titleLabel.numberOfLines == 1)
        // The title is a row of the vertical stack, like the message, and
        // keeps a plain label's alignment.
        let stack = try #require(messageLabel.superview as? UIStackView)
        #expect(titleLabel.superview === stack)
        #expect(stack.arrangedSubviews.firstIndex(of: titleLabel) == stack.arrangedSubviews.firstIndex(of: messageLabel).map { $0 - 1 })
        #expect(titleLabel.textAlignment == .natural)

        // Another preset puts the title back beside the spinner, centered.
        view.configure(.compact(icon: "tray", title: "T"))
        window.layoutIfNeeded()
        #expect(titleLabel.superview !== stack)
        #expect((titleLabel.superview as? UIStackView)?.axis == .horizontal)
        #expect(titleLabel.textAlignment == .center)

        let placeholder = EmptyStateView.Configuration.placeholder(icon: "tray", title: "T")
        #expect(placeholder.sideInset == 40)
        #expect(placeholder.titleLineLimit == 0)
        #expect(placeholder.titleBesideSpinner)
    }
}
#endif
