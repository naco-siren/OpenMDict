#if os(iOS)
import Testing
import UIKit
import PadReaderCore
import PadReaderUI

/// Hosts the collection screens alone, in a compact sheet or in a split
/// view, and reads what they show the way a user sees it: rows, headers,
/// accessories, bar buttons, alerts.
@MainActor
enum CollectionScreenInspection {

    /// One row as drawn: its text, or the text of its name field, and its
    /// symbol.
    struct Row: Equatable, CustomStringConvertible {
        let text: String
        var symbol: String? = nil
        var isField = false

        var description: String { (isField ? "field " : "") + text + (symbol.map { " [\($0)]" } ?? "") }
    }

    /// Shows `screen` in a navigation controller, regular width.
    static func host(_ screen: UIViewController) -> UIWindow {
        hostNavigation(screen, width: .regular, size: CGSize(width: 700, height: 1000))
    }

    /// Shows `screen` in a navigation controller whose width is compact
    /// and that is in no split view, as in a sheet.
    static func hostCompact(_ screen: UIViewController) -> UIWindow {
        hostNavigation(screen, width: .compact, size: CGSize(width: 400, height: 1000))
    }

    /// Shows `screen` in a navigation controller of the given width, in no
    /// split view, whatever the device's own width.
    private static func hostNavigation(_ screen: UIViewController, width: UIUserInterfaceSizeClass,
                                       size: CGSize) -> UIWindow {
        let nav = UINavigationController(rootViewController: screen)
        let container = UIViewController()
        container.addChild(nav)
        container.view.addSubview(nav.view)
        nav.view.frame = container.view.bounds
        nav.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        nav.didMove(toParent: container)
        setWidth(width, of: nav, in: container)
        let window = PageInspection.hostController(container, size: size)
        layOut(screen)
        return window
    }

    /// A split view that notes each column it is asked to show.
    final class RecordingSplitViewController: UISplitViewController {
        private(set) var shownColumns: [UISplitViewController.Column] = []

        override func show(_ column: UISplitViewController.Column) {
            shownColumns.append(column)
            super.show(column)
        }
    }

    /// Shows `screen` in a two-column split view: pushed in the compact
    /// column of a collapsed one, as a shell in compact width does, or in
    /// the secondary column of an expanded one.
    static func hostInSplit(_ screen: UIViewController, collapsed: Bool)
        -> (window: UIWindow, split: RecordingSplitViewController) {
        let split = RecordingSplitViewController(style: .doubleColumn)
        split.setViewController(UIViewController(), for: .primary)
        if collapsed {
            split.setViewController(UIViewController(), for: .secondary)
            let nav = UINavigationController(rootViewController: UIViewController())
            nav.pushViewController(screen, animated: false)
            split.setViewController(nav, for: .compact)
        } else {
            split.setViewController(UINavigationController(rootViewController: screen), for: .secondary)
            split.preferredDisplayMode = .oneBesideSecondary
        }
        let container = UIViewController()
        container.addChild(split)
        container.view.addSubview(split.view)
        split.view.frame = container.view.bounds
        split.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        split.didMove(toParent: container)
        setWidth(collapsed ? .compact : .regular, of: split, in: container)
        let window = PageInspection.hostController(container, size: CGSize(width: 1000, height: 1000))
        layOut(screen)
        return (window, split)
    }

    /// Gives `child` of `container` the horizontal size class `width`.
    static func setWidth(_ width: UIUserInterfaceSizeClass, of child: UIViewController, in container: UIViewController) {
        if #available(iOS 17, *) {
            child.traitOverrides.horizontalSizeClass = width
        } else {
            container.setOverrideTraitCollection(UITraitCollection(horizontalSizeClass: width), forChild: child)
        }
    }

    static func unhost(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    static func layOut(_ screen: UIViewController) {
        screen.view.setNeedsLayout()
        screen.view.layoutIfNeeded()
        collectionView(screen)?.layoutIfNeeded()
    }

    static func collectionView(_ screen: UIViewController) -> UICollectionView? {
        screen.view.subviews.lazy.compactMap { $0 as? UICollectionView }.first
    }

    /// The index paths of the drawn rows, in order.
    static func indexPaths(_ screen: UIViewController) -> [IndexPath] {
        layOut(screen)
        guard let list = collectionView(screen), !list.isHidden else { return [] }
        return list.indexPathsForVisibleItems.sorted()
    }

    /// The drawn rows, section by section.
    static func rows(_ screen: UIViewController) -> [[Row]] {
        guard let list = collectionView(screen) else { return [] }
        var sections: [[Row]] = []
        for indexPath in indexPaths(screen) {
            guard let cell = list.cellForItem(at: indexPath) else { continue }
            while sections.count <= indexPath.section { sections.append([]) }
            sections[indexPath.section].append(row(cell))
        }
        return sections
    }

    static func row(_ cell: UICollectionViewCell) -> Row {
        if let field = PageInspection.descendants(of: cell.contentView).lazy.compactMap({ $0 as? UITextView }).first {
            return Row(text: field.text ?? "", isField: true)
        }
        let content = (cell as? UICollectionViewListCell)?.contentConfiguration as? UIListContentConfiguration
        let text = [content?.text, content?.secondaryText].compactMap { $0 }.joined(separator: " | ")
        return Row(text: text, symbol: PageInspection.symbolName(content?.image))
    }

    /// The kinds of a cell's accessories, in order, such as `reorder` or
    /// `customView`.
    static func accessories(_ cell: UICollectionViewListCell) -> [String] {
        cell.accessories.map { String(String(describing: $0.accessoryType).prefix { $0 != "(" }) }
    }

    static func cell(_ screen: UIViewController, _ section: Int, _ item: Int) throws -> UICollectionViewListCell {
        layOut(screen)
        let list = try #require(collectionView(screen))
        return try #require(list.cellForItem(at: IndexPath(item: item, section: section)) as? UICollectionViewListCell)
    }

    static func content(_ screen: UIViewController, _ section: Int, _ item: Int) throws -> UIListContentConfiguration {
        try #require(try cell(screen, section, item).contentConfiguration as? UIListContentConfiguration)
    }

    /// The headers' texts, section by section; nil for a section without
    /// one drawn.
    static func headers(_ screen: UIViewController) -> [String?] {
        layOut(screen)
        guard let list = collectionView(screen) else { return [] }
        return (0..<list.numberOfSections).map { section in
            let view = list.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader,
                                              at: IndexPath(item: 0, section: section))
            return ((view as? UICollectionViewListCell)?.contentConfiguration as? UIListContentConfiguration)?.text
        }
    }

    static func header(_ screen: UIViewController, _ section: Int) throws -> UIListContentConfiguration {
        layOut(screen)
        let list = try #require(collectionView(screen))
        let view = try #require(list.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader,
                                                       at: IndexPath(item: 0, section: section)))
        return try #require((view as? UICollectionViewListCell)?.contentConfiguration as? UIListContentConfiguration)
    }

    /// Taps a row as UIKit reports a tap.
    static func tap(_ screen: UIViewController, _ section: Int, _ item: Int) throws {
        layOut(screen)
        let list = try #require(collectionView(screen))
        list.delegate?.collectionView?(list, didSelectItemAt: IndexPath(item: item, section: section))
    }

    /// The bar buttons as the names of their actions: left, then right.
    static func bar(_ screen: UIViewController) -> [String?] {
        [screen.navigationItem.leftBarButtonItem, screen.navigationItem.rightBarButtonItem].map {
            $0?.action.map(NSStringFromSelector)
        }
    }

    /// Taps a bar button as UIKit does.
    static func tap(_ item: UIBarButtonItem?) throws {
        let item = try #require(item)
        let action = try #require(item.action)
        _ = (try #require(item.target) as AnyObject).perform(action, with: item)
    }

    /// The name field, once it is drawn.
    static func nameField(_ screen: UIViewController) throws -> UITextView {
        layOut(screen)
        let list = try #require(collectionView(screen))
        return try #require(PageInspection.descendants(of: list).lazy.compactMap { $0 as? UITextView }.first)
    }

    /// Types `text` into the name field as a user who selects all and types
    /// does, when the field takes it.
    @discardableResult
    static func type(_ text: String, into screen: UIViewController) throws -> Bool {
        let field = try nameField(screen)
        let delegate = try #require(field.delegate)
        let range = NSRange(location: 0, length: (field.text as NSString? ?? "").length)
        guard delegate.textView?(field, shouldChangeTextIn: range, replacementText: text) ?? true else { return false }
        field.text = text
        delegate.textViewDidChange?(field)
        return true
    }

    static func alert(_ screen: UIViewController) throws -> UIAlertController {
        try #require(screen.presentedViewController as? UIAlertController)
    }

    /// Runs an alert action as a tap on it would: the alert goes, then the
    /// action's handler, if it has one, runs. It keeps its handler under the
    /// key `handler`.
    static func run(_ title: String, in alert: UIAlertController) throws {
        let action = try #require(alert.actions.first { $0.title == title })
        alert.dismiss(animated: false)
        guard let handler = action.value(forKey: "handler") as AnyObject? else { return }
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        unsafeBitCast(handler, to: Handler.self)(action)
    }
}
#endif
