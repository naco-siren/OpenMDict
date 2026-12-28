#if os(iOS)
import UIKit

/// A menu system on paper: notes each change a menu asks for, in order.
///
/// A menu is written as its title and identifier with its children indented
/// below, a line as "---", and a command as its keys, title, symbol and
/// action.
@MainActor
final class FakeMenuBuilder: UIMenuBuilder {
    private(set) var notes: [String] = []
    /// What was inserted, to look into.
    private(set) var inserted: [UIMenuElement] = []
    /// The menus of the system that it has to begin with.
    var systemMenus: [UIMenu.Identifier: UIMenu] = [.help: UIMenu(title: "Help", identifier: .help)]

    let system: UIMenuSystem
    init(system: UIMenuSystem = .main) { self.system = system }

    /// Every command that was inserted, in order.
    var commands: [UIKeyCommand] {
        func all(in element: UIMenuElement) -> [UIKeyCommand] {
            if let menu = element as? UIMenu { return menu.children.flatMap(all) }
            return [element as? UIKeyCommand].compactMap { $0 }
        }
        return inserted.flatMap(all)
    }

    private func name(_ identifier: UIMenu.Identifier) -> String {
        // iOS 26 gives this menu the name of the New menu it belongs to.
        if identifier == .newScene { return "new-scene" }
        return identifier.rawValue.replacingOccurrences(of: "com.apple.menu.", with: "")
    }

    private func insert(_ elements: [UIMenuElement], _ place: String, _ identifier: UIMenu.Identifier) {
        notes.append("\(place) \(name(identifier)):")
        elements.forEach { note($0, depth: 1) }
        inserted += elements
    }

    private func note(_ element: UIMenuElement, depth: Int) {
        let indent = String(repeating: "  ", count: depth)
        if let menu = element as? UIMenu {
            let isLine = menu.options == .displayInline && menu.title.isEmpty
            notes.append(indent + (isLine ? "---" : "\(menu.title) [\(name(menu.identifier))] \(menu.options.rawValue)"))
            menu.children.forEach { note($0, depth: depth + 1) }
        } else if let command = element as? UIKeyCommand {
            notes.append(indent + "\(Self.keys(of: command)) \(command.title)\(symbol(of: command.image)) > \(command.action.map(NSStringFromSelector) ?? "?")")
        } else {
            notes.append(indent + element.title)
        }
    }

    static func keys(of command: UIKeyCommand) -> String {
        let modifiers: [(UIKeyModifierFlags, String)] = [
            (.control, "ctrl-"), (.alternate, "opt-"), (.shift, "shift-"), (.command, "cmd-"),
        ]
        let input = command.input == UIKeyCommand.inputEscape ? "esc" : command.input ?? "?"
        return modifiers.filter { command.modifierFlags.contains($0.0) }.map(\.1).joined() + input
    }

    private func symbol(of image: UIImage?) -> String {
        image.map { " (\(PageInspection.symbolName($0) ?? "?"))" } ?? ""
    }

    // MARK: UIMenuBuilder

    func menu(for identifier: UIMenu.Identifier) -> UIMenu? { systemMenus[identifier] }
    func action(for identifier: UIAction.Identifier) -> UIAction? { nil }
    func __command(forAction action: Selector, propertyList: Any?) -> UICommand? { nil }

    func remove(menu identifier: UIMenu.Identifier) { notes.append("remove \(name(identifier))") }
    func insertSibling(_ sibling: UIMenu, afterMenu identifier: UIMenu.Identifier) {
        insert([sibling], "after", identifier)
    }
    func insertSibling(_ sibling: UIMenu, beforeMenu identifier: UIMenu.Identifier) {
        insert([sibling], "before", identifier)
    }
    func insertChild(_ child: UIMenu, atStartOfMenu identifier: UIMenu.Identifier) {
        insert([child], "at the start of", identifier)
    }
    func insertChild(_ child: UIMenu, atEndOfMenu identifier: UIMenu.Identifier) {
        insert([child], "at the end of", identifier)
    }
    func replace(menu identifier: UIMenu.Identifier, with menu: UIMenu) { insert([menu], "in place of", identifier) }
    func replaceChildren(ofMenu identifier: UIMenu.Identifier,
                         from childrenBlock: ([UIMenuElement]) -> [UIMenuElement]) {
        insert(childrenBlock([]), "children of", identifier)
    }

    // iOS 26 has more ways to change a menu. None is used.
    func replace(menu identifier: UIMenu.Identifier, with elements: [UIMenuElement]) { unused() }
    func replace(action identifier: UIAction.Identifier, with elements: [UIMenuElement]) { unused() }
    func insertElements(_ elements: [UIMenuElement], beforeMenu identifier: UIMenu.Identifier) { unused() }
    func insertElements(_ elements: [UIMenuElement], afterMenu identifier: UIMenu.Identifier) { unused() }
    func insertElements(_ elements: [UIMenuElement], atStartOfMenu identifier: UIMenu.Identifier) { unused() }
    func insertElements(_ elements: [UIMenuElement], atEndOfMenu identifier: UIMenu.Identifier) { unused() }
    func insertElements(_ elements: [UIMenuElement], beforeAction identifier: UIAction.Identifier) { unused() }
    func insertElements(_ elements: [UIMenuElement], afterAction identifier: UIAction.Identifier) { unused() }
    func remove(action identifier: UIAction.Identifier) { unused() }
    func __replaceCommand(forAction action: Selector, propertyList: Any?, with elements: [UIMenuElement]) { unused() }
    func __insert(_ elements: [UIMenuElement], beforeCommandForAction action: Selector, propertyList: Any?) { unused() }
    func __insert(_ elements: [UIMenuElement], afterCommandForAction action: Selector, propertyList: Any?) { unused() }
    func __removeCommand(forAction action: Selector, propertyList: Any?) { unused() }
    private func unused() { notes.append("an unexpected change") }
}
#endif
