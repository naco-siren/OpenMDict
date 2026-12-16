//
//  OpenMDictQueryList.swift
//  OpenMDict-iOS
//
//  What OpenMDict's lookup sessions find, as PadReaderUI's rows: the
//  sections of a search with their headings and symbols.
//

import OpenMDictKit
import PadReaderCore
import PadReaderUI

extension QuerySection {
    static let relatedFormsID = "relatedForms"
    static let spellingSuggestionsID = "spellingSuggestions"

    /// Words of a known dictionary; a tap opens the article.
    static func searchResults(_ words: [WordDisplayItem]) -> QuerySection {
        QuerySection(id: "searchResults", title: L10n.WordList.searchResultsHeader, rows: words.map { .word($0) })
    }

    /// Base forms and inflections of the query, and what the search
    /// fallbacks found.
    static func relatedForms(_ words: [WordDisplayItem]) -> QuerySection {
        QuerySection(id: relatedFormsID, title: L10n.WordList.relatedFormsHeader, rows: words.map { .word($0) })
    }

    /// Words spelled like the query; a tap looks the word up.
    static func spellingSuggestions(_ words: [String]) -> QuerySection {
        QuerySection(id: spellingSuggestionsID, title: L10n.WordList.spellingSuggestionsHeader,
                     rows: words.map { .suggestion($0, action: .search($0)) })
    }

    /// Words related in meaning, each listed once whichever dictionaries
    /// have it. The row sends a tap to the spelling scope, which shows each
    /// dictionary that has the word; in a single dictionary the list opens
    /// it there instead.
    static func semanticSuggestions(_ words: [WordDisplayItem]) -> QuerySection {
        QuerySection(id: "semanticSuggestions", title: L10n.WordList.semanticSuggestionsHeader,
                     rows: words.map { .suggestion($0.word, action: .search($0.word, scopeID: WordListViewController.spellingScopeID)) })
    }
}

extension QueryRow {
    fileprivate static func word(_ item: WordDisplayItem) -> QueryRow {
        let symbol: String
        if #available(iOS 18.0, *) {
            symbol = "richtext.page"
        } else {
            symbol = "menucard"
        }
        return QueryRow(title: item.word, sourceTitle: item.dictName, symbol: symbol,
                        action: .open(EntryReference(sourceID: item.dictId, key: item.word), fragment: nil))
    }

    fileprivate static func suggestion(_ word: String, action: QueryRowAction) -> QueryRow {
        let symbol: String
        if #available(iOS 18.0, *) {
            symbol = "questionmark.text.page"
        } else {
            symbol = "lightbulb"
        }
        return QueryRow(title: word, symbol: symbol, action: action)
    }
}

extension WordDisplayItem {
    /// The word a found row stands for, with the dictionary it opens in, or
    /// an empty one when it names none.
    init(row: QueryRow) {
        self.init(word: row.title, dictId: row.action.opened?.entry.sourceID ?? "", dictName: row.sourceTitle ?? "")
    }
}
