//
//  TutorialLookupHistory.swift
//  OpenMDict-iOS
//
//  The lookup history the Lookup Basics tutorial's word list shows: a few
//  made-up words from today and yesterday, in place of the user's own.
//

import Combine
import Foundation
import PadReaderCore
import PadReaderUI

@MainActor
final class TutorialLookupHistory: QueryHistoryProvider {

    /// The history never changes.
    let changes: AnyPublisher<Void, Never> = Empty(completeImmediately: false).eraseToAnyPublisher()

    func entries(openedIn scope: LookupScope?) -> [EntryRow] {
        let today = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        return [
            row("never", dictId: "__tutorial_sample_a__", dictName: "Sample Dictionary A", date: today),
            row("gonna", dictId: "__tutorial_sample_b__", dictName: "Sample Dictionary B", date: today),
            row("make", dictId: "__tutorial_sample_c__", dictName: "Sample Dictionary C", date: yesterday),
            row("you", dictId: "__tutorial_sample_d__", dictName: "Sample Dictionary D", date: yesterday),
            row("cry", dictId: "__tutorial_wordnet__", dictName: "WordNet", date: yesterday),
        ]
    }

    /// The rows stand for no records, so there is nothing to remove.
    func remove(_ row: EntryRow) {}

    private func row(_ word: String, dictId: String, dictName: String, date: Date) -> EntryRow {
        EntryRow(entry: EntryReference(sourceID: dictId, key: word), date: date,
                 sourceTitle: dictName, isSourceAvailable: true)
    }
}
