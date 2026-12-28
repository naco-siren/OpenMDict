//
//  FlowReport.swift
//  PadReaderUI
//
//  A flow outcome with its kind and its payload side by side.
//
//  Why: some compiler versions crash when they optimize a main-actor
//  method that takes payloads out of an enumeration in place. A shell
//  switches over the kind, which has none, and reads the payload next to
//  it.
//

import PadReaderCore

/// What a management screen reported.
struct FlowReport: Sendable {

    enum Kind: Sendable {
        case sourceAdded, sourceEdited, sourceDeleted
        case collectionCreated, collectionChanged, collectionDeleted
        case prepareSecondary, showSecondary
        case workStarted, workFailed
        case dismissed
    }

    let kind: Kind
    /// The source or collection the report is about; empty when it names
    /// none.
    let id: String
    /// What the other column is to show, if the report says so.
    let slot: FlowSlot?
    /// What the user reads while work goes on, or why it failed.
    let message: String?

    private init(kind: Kind, id: String = "", slot: FlowSlot? = nil, message: String? = nil) {
        self.kind = kind
        self.id = id
        self.slot = slot
        self.message = message
    }

    init(_ outcome: FlowOutcome) {
        self = switch outcome {
        case .sourceAdded(let id): .init(kind: .sourceAdded, id: id)
        case .sourceEdited(let id): .init(kind: .sourceEdited, id: id)
        case .sourceDeleted(let id): .init(kind: .sourceDeleted, id: id)
        case .collectionCreated(let id): .init(kind: .collectionCreated, id: id)
        case .collectionChanged(let id): .init(kind: .collectionChanged, id: id)
        case .collectionDeleted(let id): .init(kind: .collectionDeleted, id: id)
        case .prepareSecondary(let slot): .init(kind: .prepareSecondary, slot: slot)
        case .showSecondary(let slot): .init(kind: .showSecondary, slot: slot)
        case .workStarted(let message): .init(kind: .workStarted, message: message)
        case .workFailed(let message): .init(kind: .workFailed, message: message)
        case .dismissed: .init(kind: .dismissed)
        }
    }
}
