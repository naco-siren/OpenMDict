//
//  OpenMDictMenu.swift
//  OpenMDict-iOS
//
//  What OpenMDict puts in the reader's main menu: its titles, and the
//  commands that open a window, close an article or the window, manage the
//  presets and open the settings.
//

import PadReaderUI
import UIKit

extension ReaderMainMenu {

    /// The menu bar and the list of keyboard shortcuts.
    static var openMDict: ReaderMainMenu {
        ReaderMainMenu(
            identifiers: Identifiers(
                query: .init("com.openmdict.query"),
                savedEntries: .init("com.openmdict.bookmarks"),
                history: .init("com.openmdict.history")
            ),
            strings: .openMDict,
            symbols: ReaderMainMenuSymbols(
                firstCollection: "books.vertical",
                collection: "folder",
                source: "book.closed"
            ),
            windowItems: [
                command(L10n.Shortcuts.newWindow, image: "plus.rectangle",
                        action: #selector(MainSplitViewController.newWindowShortcut), input: "n"),
                command(L10n.Shortcuts.closeArticle, image: "xmark",
                        action: #selector(MainSplitViewController.closeArticleShortcut), input: "w"),
            ],
            applicationItems: applicationItems
        )
    }

    private static var applicationItems: [UIMenuElement] {
        let presets = command(L10n.Shortcuts.downloadPresets, image: "icloud.and.arrow.down",
                              action: #selector(MainSplitViewController.importPresetsShortcut),
                              input: "i", flags: [.shift, .command])
        // On iOS 26+ the system auto-provides ⌘, for Settings.app; skip our own.
        if #available(iOS 26, *) { return [presets] }
        return [
            presets,
            command(L10n.Shortcuts.openSettings, image: "gearshape",
                    action: #selector(MainSplitViewController.openSettingsShortcut), input: ","),
        ]
    }

    private static func command(
        _ title: String, image: String, action: Selector, input: String, flags: UIKeyModifierFlags = .command
    ) -> UIKeyCommand {
        UIKeyCommand(title: title, image: UIImage(systemName: image),
                     action: action, input: input, modifierFlags: flags)
    }
}

private extension ReaderMainMenuStrings {
    static var openMDict: ReaderMainMenuStrings {
        ReaderMainMenuStrings(
            queryMenu: L10n.Shortcuts.categoryQuery,
            focusQueryField: L10n.Shortcuts.focusLookup,
            searchFirstCollection: L10n.Shortcuts.selectAllDictionaries,
            searchCollection: { L10n.Shortcuts.group($0) },
            searchSource: { L10n.Shortcuts.dictionary($0) },
            columnsLayout: L10n.Shortcuts.columnsLayout,
            gridLayout: L10n.Shortcuts.gridLayout,
            listLayout: L10n.Shortcuts.listLayout,
            toggleAppearance: L10n.Shortcuts.toggleAppearance,
            zoomOut: L10n.Shortcuts.zoomOut,
            actualSize: L10n.Shortcuts.actualSize,
            zoomIn: L10n.Shortcuts.zoomIn,
            findInPage: L10n.Shortcuts.findInPage,
            savedEntriesMenu: L10n.Shortcuts.categoryBookmarks,
            showSavedEntries: L10n.Shortcuts.showBookmarks,
            historyMenu: L10n.Shortcuts.categoryHistory,
            showHistory: L10n.Shortcuts.showHistory,
            dismiss: L10n.Shortcuts.dismiss,
            previousPage: L10n.Shortcuts.previousPage,
            nextPage: L10n.Shortcuts.nextPage,
            previousScope: L10n.Shortcuts.previousSource,
            nextScope: L10n.Shortcuts.nextSource
        )
    }
}
