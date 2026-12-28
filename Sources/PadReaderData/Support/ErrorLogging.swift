//
//  ErrorLogging.swift
//  PadReaderData
//
//  How store failures are written to the unified log.
//
//  A Core Data error's description can include the managed object it is
//  about, attribute values and all — which here means what the user looked
//  up or bookmarked. Only the error's domain and code are logged in the
//  clear; the full description is marked private, so the system redacts it
//  unless the device is set up for debugging.
//

import Foundation
import os

extension Logger {

    /// Logs a failed operation: `<operation> failed: <domain> <code>` plus
    /// the redacted full description.
    func failure(_ operation: String, _ error: any Error) {
        let nsError = error as NSError
        self.error("""
            \(operation, privacy: .public) failed: \
            \(nsError.domain, privacy: .public) \(nsError.code, privacy: .public) \
            \(String(describing: error), privacy: .private)
            """)
    }
}
