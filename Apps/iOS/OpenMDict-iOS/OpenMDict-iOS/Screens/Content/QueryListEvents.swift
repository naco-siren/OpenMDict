//
//  QueryListEvents.swift
//  OpenMDict-iOS
//
//  Receives what UIKit reports to the query list: the table's questions
//  and taps, the field's text and activity, taps on a scope, and dropped
//  text.
//
//  Why: conforming the open list itself would make every delegate method
//  part of its interface, for each app's subclass to see and collide with.
//

#if os(iOS)
import UIKit

/// The delegate of everything the query list shows. UIKit holds it weakly,
/// the list strongly, and it holds the list weakly.
@MainActor
final class QueryListEvents: NSObject {
    weak var list: QueryListViewController?
}

extension QueryListEvents: UITableViewDataSource {
    func numberOfSections(in tableView: UITableView) -> Int {
        list?.numberOfSections() ?? 0
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        list?.numberOfRows(inSection: section) ?? 0
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        list?.heading(ofSection: section)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        list?.cell(at: indexPath) ?? UITableViewCell()
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        list?.canRemoveRow(at: indexPath) ?? false
    }

    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle,
                   forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        list?.removeRow(at: indexPath)
    }
}

extension QueryListEvents: UITableViewDelegate {
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        list?.selectRow(at: indexPath)
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                   point: CGPoint) -> UIContextMenuConfiguration? {
        list?.contextMenu(at: indexPath)
    }
}

extension QueryListEvents: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        list?.fieldDidChange()
    }
}

extension QueryListEvents: UISearchControllerDelegate {
    func willPresentSearchController(_ searchController: UISearchController) {
        list?.fieldWillActivate()
    }

    func willDismissSearchController(_ searchController: UISearchController) {
        list?.fieldWillDeactivate()
    }
}

extension QueryListEvents: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
        list?.scopeButtonTapped(at: selectedScope)
    }
}

extension QueryListEvents: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
        session.canLoadObjects(ofClass: NSString.self)
    }

    func dropInteraction(_ interaction: UIDropInteraction,
                         sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
        session.loadObjects(ofClass: NSString.self) { [weak list] items in
            list?.textDropped(items.first as? String)
        }
    }
}
#endif
