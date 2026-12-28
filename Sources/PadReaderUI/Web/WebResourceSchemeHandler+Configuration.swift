//
//  WebResourceSchemeHandler+Configuration.swift
//  PadReaderUI
//
//  Builds the web view configuration that pages of content sources are
//  shown with.
//
//  Why this lives next to the handler. A custom scheme can only be attached
//  to a configuration before the first web view is created from it, and it
//  has to be attached under exactly the name the handler answers to. Here
//  the handler registers itself under its own `scheme`, so the two cannot
//  drift apart.
//
//  Data detectors are switched off: numbers, dates and addresses in a page
//  stay plain text instead of becoming links that open other apps.
//

import Foundation
import WebKit

extension WebResourceSchemeHandler {

    /// A new configuration whose web views load `<scheme>://…` URLs through
    /// this handler.
    ///
    /// The steps, in order:
    ///
    /// 1. Creates a `WKWebViewConfiguration` with the system's defaults.
    /// 2. On iOS, sets `dataDetectorTypes` to the empty set. macOS has no
    ///    such property and the step is compiled out there.
    /// 3. Registers this handler for `scheme`.
    ///
    /// Nothing else is changed. Every call returns a separate configuration
    /// object; to create several web views from the same one, call this
    /// once and keep the result.
    ///
    /// WebKit raises an exception when `scheme` is not a valid scheme name
    /// or is one it handles itself (`http`, `https`, `file`, `about`, …).
    @MainActor
    public func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        #if os(iOS)
        configuration.dataDetectorTypes = []
        #endif
        configuration.setURLSchemeHandler(self, forURLScheme: scheme)
        return configuration
    }
}
