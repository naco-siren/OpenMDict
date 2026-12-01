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
}
#endif
