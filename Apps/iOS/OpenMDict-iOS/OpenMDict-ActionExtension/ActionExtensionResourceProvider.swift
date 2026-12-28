//
//  ActionExtensionResourceProvider.swift
//  OpenMDict-ActionExtension
//
//  Resolves `mdict://dictId/path/to/resource` for the Action Extension's
//  web views (the URL handling is `PadReaderUI.WebResourceSchemeHandler`).
//  Serves resources from disk: dictionary directory, MDD cache, and css/js subdirs.
//  MDD resources are pre-extracted by MDDResourceExtractor during the scan loop.
//

import Foundation
import PadReaderCore
import PadReaderUI

final class ActionExtensionResourceProvider: WebResourceProvider {

    nonisolated static let scheme = AppIdentifiers.ResourceScheme.scheme

    /// Root URL for dictionary storage in the App Group container.
    private let dictionariesRoot: URL

    /// Root URL for MDD resource cache: AppGroup/Library/Caches/MDD/
    private let mddCacheRoot: URL

    init(dictionariesRoot: URL, mddCacheRoot: URL) {
        self.dictionariesRoot = dictionariesRoot
        self.mddCacheRoot = mddCacheRoot
    }

    // MARK: - WebResourceProvider

    func resource(sourceID dictId: String, path filename: String) -> WebResourceResponse? {
        // The id is the host of a URL written by page content; it must name
        // a dictionary's folder, not the library root or a path out of it.
        guard SourcePathRules.isUsableSourceID(dictId) else { return nil }
        // Load resource data
        var resourceData: Data?
        let fileExtension = (filename as NSString).pathExtension.lowercased()
        let isLooseOverridable = AppIdentifiers.ResourceExtension.looseOverridable.contains(fileExtension)

        // 0. CSS/JS/fonts: a loose file in the dict's css/ js/ fonts/ subdir
        //    OVERRIDES the MDD-embedded copy (tier2 cache below).  Matches the
        //    GoldenDict/Eudic(欧路) convention where a dictionary ships loose
        //    .css/.js/.ttf to patch resources baked into the MDD without
        //    repacking it (fonts are *only* ever shipped loose).  Kept in sync
        //    with the main app's MDictResourceProvider.
        if isLooseOverridable {
            resourceData = loadFromLooseSubdir(dictId: dictId, filename: filename, fileExtension: fileExtension)
            if resourceData != nil {
                print("🌐 scheme[\(dictId)] HIT tier0 (loose \(fileExtension) override): '\(filename)'")
            }
        }

        // 1. Check dictionary directory on disk (e.g., extracted files at root level)
        if resourceData == nil {
            let dictDir = dictionariesRoot.appendingPathComponent(dictId)
            let filePath = dictDir.appendingPathComponent(filename).path

            if FileManager.default.fileExists(atPath: filePath) {
                resourceData = try? Data(contentsOf: URL(fileURLWithPath: filePath))
                if resourceData != nil {
                    print("🌐 scheme[\(dictId)] HIT tier1 (dictDir): '\(filename)'")
                }
            }
        }

        // 2. Check MDD cache (resources extracted during scan by MDDResourceExtractor)
        if resourceData == nil {
            let cachedPath = mddCacheRoot
                .appendingPathComponent(dictId)
                .appendingPathComponent(filename).path
            if FileManager.default.fileExists(atPath: cachedPath) {
                resourceData = try? Data(contentsOf: URL(fileURLWithPath: cachedPath))
                if resourceData != nil {
                    print("🌐 scheme[\(dictId)] HIT tier2 (cache): '\(filename)'")
                }
            }
        }

        guard var data = resourceData else {
            print("🌐 scheme[\(dictId)] MISS all tiers: '\(filename)'")
            return nil
        }

        // For CSS, rewrite any `url(file://...)` font / image references
        // inside the file (e.g. `@font-face` directives) so they
        // route through this same mdict:// scheme handler.  See the main
        // app's MDictResourceProvider for the matching write of this rewrite.
        if fileExtension == "css", let cssText = String(data: data, encoding: .utf8) {
            let rewritten = HTMLResourceRewriter.rewriteResourcePathsInCSS(cssText, dictId: dictId)
            if let rewrittenData = rewritten.data(using: .utf8) {
                data = rewrittenData
            }
        }

        return WebResourceResponse(data: data)
    }

    // MARK: - Loose CSS/JS Override

    /// Load a CSS/JS/font resource from the dict's `css/`, `js/`, or `fonts/`
    /// subdir (where loose files are copied at import).  Exact match first,
    /// then case-insensitive.  Returns `nil` if absent (caller falls back to
    /// the MDD-extracted cache copy).
    ///
    /// Fonts are memory-mapped (`.mappedIfSafe`) — large, read-only, so they
    /// stay file-backed clean pages off the dirty footprint.
    private func loadFromLooseSubdir(dictId: String, filename: String, fileExtension: String) -> Data? {
        let dictDir = dictionariesRoot.appendingPathComponent(dictId)
        let dirURL: URL
        let options: Data.ReadingOptions
        if fileExtension == AppIdentifiers.ResourceExtension.css {
            dirURL = dictDir.appendingPathComponent(AppIdentifiers.ResourceDirectory.css, isDirectory: true); options = []
        } else if fileExtension == AppIdentifiers.ResourceExtension.js {
            dirURL = dictDir.appendingPathComponent(AppIdentifiers.ResourceDirectory.js, isDirectory: true); options = []
        } else if AppIdentifiers.ResourceExtension.fonts.contains(fileExtension) {
            dirURL = dictDir.appendingPathComponent(AppIdentifiers.ResourceDirectory.fonts, isDirectory: true); options = [.mappedIfSafe]
        } else {
            return nil
        }

        return DirectoryFileLookup.read(filename, in: dirURL, options: options)?.data
    }
}
