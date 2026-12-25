//
//  ScopeSelection.swift
//  PadReaderUI
//
//  What a window searches in, as its shells pass it around: a scope, and
//  whatever the app keeps behind it.
//
//  Why: an id can outlive what it names. A collection the user has just
//  deleted, or a source that was added again as another object, is still
//  what the window shows until the user picks something else. A shell that
//  kept the id and asked the library again would lose the first and swap
//  the second. So the app makes the value once, when something is selected,
//  and every screen gets that same value.
//

import PadReaderCore

/// The scope a window searches in, with the app's own objects behind it.
///
/// A shell keeps the value for as long as it is selected, reads only
/// `scope`, and hands the value on as it is. An app that works by id needs
/// nothing but the scope in its type.
public protocol ScopeSelection {
    /// The source or collection searched.
    var scope: LookupScope { get }
}
