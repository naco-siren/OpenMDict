//
//  OpenMDictSidebarLibrary.swift
//  OpenMDict-iOS
//
//  OpenMDict's dictionaries and their iCloud records in the terms the
//  sidebar shows them in: how far a dictionary has loaded, and how the sync
//  of its files goes.
//

import CloudKit
import OpenMDictKit
import PadReaderCore

extension SourcePhase {
    nonisolated init(_ state: MDictLoadState) {
        switch state {
        case .unloaded: self = .unloaded
        case .loading: self = .loading
        case .metadataLoaded: self = .described
        case .loaded: self = .ready
        case .error: self = .failed
        }
    }
}

extension SourceSyncState {
    /// The state in a dictionary's record, or nil when the record holds a
    /// value this version does not know.
    nonisolated init?(recorded rawValue: Int16) {
        switch CloudSyncStatus(rawValue: rawValue) {
        case .pending?: self = .pending
        case .synced?: self = .synced
        case .tooLarge?: self = .tooLarge
        case .error?: self = .failed
        case nil: return nil
        }
    }
}

extension SyncHealth {
    /// What the iCloud account alone says about syncing.
    nonisolated init(account status: CKAccountStatus) {
        switch status {
        case .available: self = .healthy
        case .noAccount, .restricted: self = .failed
        case .temporarilyUnavailable, .couldNotDetermine: self = .interrupted
        @unknown default: self = .interrupted
        }
    }
}
