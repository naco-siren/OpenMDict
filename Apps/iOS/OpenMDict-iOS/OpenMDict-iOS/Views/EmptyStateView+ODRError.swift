//
//  EmptyStateView+ODRError.swift
//  OpenMDict-iOS
//
//  The app's error preset for `EmptyStateView`, bound to an `ODRError`.
//

import UIKit
import PadReaderUI

extension EmptyStateView.Configuration {

    /// Error presentation bound directly to an `ODRError`. Orange tint
    /// + prominent (filled systemBlue) Retry button. Caller supplies
    /// the retry closure.
    static func error(
        _ odrError: ODRError,
        retryTitle: String,
        retry: @escaping () -> Void
    ) -> Self {
        var c = Self()
        c.iconSystemName = odrError.sfSymbol
        c.iconTint = .systemOrange
        c.title = odrError.localizedTitle
        c.message = odrError.localizedMessage
        c.actionTitle = retryTitle
        c.actionImageSystemName = "arrow.clockwise"
        c.actionStyle = .prominent
        c.actionHandler = retry
        return c
    }
}
