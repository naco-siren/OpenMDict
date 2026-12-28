//
//  DictMetadataService.swift
//  OpenMDict-iOS
//
//  CoreData-backed persistence for imported dictionary metadata.
//
//  Storage is `PadReaderData.SourceMetadataStore` on this app's existing
//  `DictionaryMetadataRecord` entity: a dictionary is a source. The store
//  handles what every source has (id, names, dates, size, sync status);
//  what only a dictionary has — its resource counts and the dark-mode
//  enhancement — is read and written here, on the same record.
//
//  Write-through, no cache: DictionaryService.allDictionaries already owns
//  the runtime state.
//

import Combine
import CoreData
import Foundation
import PadReaderCore
import PadReaderData

// MARK: - DTO

/// Lightweight value type for passing dictionary metadata across layers.
struct DictMetadata {
    let dictId: String
    var displayName: String
    let originalFileName: String
    let importedAt: Date
    var updatedAt: Date
    var totalSizeKB: Int64
    var mddCount: Int32
    var cssCount: Int32
    var jsCount: Int32
    var fontsCount: Int32
    var cloudSyncStatus: Int16
    var enhanceDarkMode: Bool
    var enhanceDarkModeStrength: Int16
}

// MARK: - Service

typealias DictMetadataService = SourceMetadataStore

extension SourceMetadataSchema {
    /// The `DictionaryMetadataRecord` entity of `OpenMDict_iOS.xcdatamodeld`.
    /// These names are also the CloudKit record type and field names, so
    /// they must never change.
    nonisolated static let openMDict = SourceMetadataSchema(
        entityName: "DictionaryMetadataRecord",
        idAttribute: "dictId",
        displayNameAttribute: "displayName",
        originalFileNameAttribute: "originalFileName",
        importedAtAttribute: "importedAt",
        updatedAtAttribute: "updatedAt",
        sizeAttribute: "totalSizeKB",
        syncStatusAttribute: "cloudSyncStatus"
    )
}

/// The record as this app's model class. The store returns plain managed
/// objects; if one ever were not a `DictionaryMetadataRecord`, the
/// dictionary-only fields would be skipped without a trace, so say so.
private func dictionaryRecord(_ record: NSManagedObject) -> DictionaryMetadataRecord? {
    guard let typed = record as? DictionaryMetadataRecord else {
        assertionFailure("\(record.entity.name ?? "?") is not a DictionaryMetadataRecord")
        return nil
    }
    return typed
}

extension SourceMetadataStore {

    static let shared = SourceMetadataStore(schema: .openMDict, persistence: CoreDataStack.shared)

    // MARK: - Read

    /// Load all dictionary metadata records, ordered by importedAt ascending.
    ///
    /// Rows arrive from other devices through CloudKit, and a row's id
    /// names a folder on disk. A row whose id cannot name a dictionary's
    /// folder (empty, "..", containing "/", …) is left out: with such an id
    /// "the dictionary's folder" would be the library root or something
    /// outside it, and code that removes or fills that folder must never
    /// see it.
    func loadAll() -> [DictMetadata] {
        records().compactMap { ($0 as? DictionaryMetadataRecord)?.toDTO() }
            .filter { SourcePathRules.isUsableSourceID($0.dictId) }
    }

    /// Find a single record by dictId.
    func find(dictId: String) -> DictMetadata? {
        (record(id: dictId) as? DictionaryMetadataRecord)?.toDTO()
    }

    /// Find a single record by original filename.
    func find(originalFileName: String) -> DictMetadata? {
        (record(originalFileName: originalFileName) as? DictionaryMetadataRecord)?.toDTO()
    }

    /// Check if any records exist (used for first-install detection).
    var hasAnyDictionaries: Bool { !isEmpty }

    /// Get all imported dictionary IDs.
    var importedDictionaryIds: [String] {
        all().map(\.id)
    }

    /// Dictionaries currently downloading from CloudKit.
    var downloadingDictIds: Set<String> { downloadingIDs }

    // MARK: - Write

    /// Insert a new dictionary metadata record.
    func insert(_ metadata: DictMetadata) {
        insert(
            SourceMetadata(
                id: metadata.dictId,
                displayName: metadata.displayName,
                originalFileName: metadata.originalFileName,
                importedAt: metadata.importedAt,
                updatedAt: metadata.updatedAt,
                sizeInKilobytes: metadata.totalSizeKB
            )
        ) { record in
            guard let record = dictionaryRecord(record) else { return }
            record.mddCount = metadata.mddCount
            record.cssCount = metadata.cssCount
            record.jsCount = metadata.jsCount
            record.fontsCount = metadata.fontsCount
        }
    }

    /// Delete a dictionary metadata record by dictId.
    func delete(dictId: String) {
        remove(id: dictId)
    }

    /// Update the display name for a dictionary.
    func updateDisplayName(dictId: String, newName: String) {
        rename(id: dictId, to: newName)
    }

    /// Sync resource counts from a per-dict manifest.
    /// Called after resource CRUD operations (add/remove MDD, CSS, JS).
    ///
    /// Updates resource counts in metadata.  Does NOT change cloudSyncStatus —
    /// incremental per-file sync (uploadSingleFile / deleteSingleFile) is
    /// handled by the caller (DictionaryService.syncAfterResourceAdd/Remove).
    func syncResourceCounts(dictId: String, mddCount: Int, cssCount: Int,
                            jsCount: Int, fontsCount: Int, totalSizeKB: Int64) {
        update(id: dictId, notifying: false) { record in
            guard let record = dictionaryRecord(record) else { return }
            record.mddCount = Int32(mddCount)
            record.cssCount = Int32(cssCount)
            record.jsCount = Int32(jsCount)
            record.fontsCount = Int32(fontsCount)
            record.totalSizeKB = totalSizeKB
        }
    }

    /// Set dark mode enhancement strength for a dictionary.
    /// `nil` turns off enhancement; a tier value turns it on with that gamma.
    /// Both `enhanceDarkMode` (Bool, for CloudKit compat) and
    /// `enhanceDarkModeStrength` (Int16 signed tier) are written together.
    func updateEnhanceDarkModeStrength(dictId: String, strength: EnhanceDarkModeStrength?) {
        update(id: dictId) { record in
            guard let record = dictionaryRecord(record) else { return }
            record.enhanceDarkMode = strength != nil
            if let tier = strength {
                record.enhanceDarkModeStrength = tier.rawValue
            }
        }
    }
}

// MARK: - Record → DTO

extension DictionaryMetadataRecord {
    fileprivate func toDTO() -> DictMetadata {
        DictMetadata(
            dictId: dictId,
            displayName: displayName,
            originalFileName: originalFileName,
            importedAt: importedAt ?? Date(),
            updatedAt: updatedAt ?? Date(),
            totalSizeKB: totalSizeKB,
            mddCount: mddCount,
            cssCount: cssCount,
            jsCount: jsCount,
            fontsCount: fontsCount,
            cloudSyncStatus: cloudSyncStatus,
            enhanceDarkMode: enhanceDarkMode,
            enhanceDarkModeStrength: enhanceDarkModeStrength
        )
    }
}
