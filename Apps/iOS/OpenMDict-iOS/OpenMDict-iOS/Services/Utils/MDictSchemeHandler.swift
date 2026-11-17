//
//  MDictSchemeHandler.swift
//  OpenMDict-iOS
//
//  WKURLSchemeHandler for loading MDD resources (CSS, images, audio)
//  URL format: mdict://dictId/path/to/resource.css
//

import WebKit
import OpenMDictKit
import PadReaderCore
import PadReaderUI

/// The `mdict://` scheme as registered with every article web view.
/// The URL handling itself is `PadReaderUI.WebResourceSchemeHandler`; what is
/// specific to MDict — where a dictionary's files live — is
/// `MDictResourceProvider` below.
enum MDictSchemeHandler {

    static let scheme = AppIdentifiers.ResourceScheme.scheme
    static let shared = WebResourceSchemeHandler(scheme: scheme, provider: MDictResourceProvider())

    /// Rewrite resource paths in HTML to use mdict:// scheme.
    /// Delegates to `HTMLResourceRewriter` (shared with Action Extension).
    static func rewriteResourcePaths(in html: String, dictId: String) -> String {
        HTMLResourceRewriter.rewriteResourcePaths(in: html, dictId: dictId)
    }
}

/// Resolves `mdict://dictId/path/to/resource` to the dictionary's data.
final class MDictResourceProvider: WebResourceProvider {

    func resource(sourceID dictId: String, path filename: String) -> WebResourceResponse? {
        // Get dictionary from service
        guard let dict = DictionaryService.shared.dict(id: dictId) else {
            print("⚠️ MDictSchemeHandler: Dictionary not found: \(dictId)")
            return nil
        }

        // Load resource - try multiple sources in order
        // All dictionaries live in Library/Dictionaries/{sha256}/ (no bundled/imported distinction)
        var resourceData: Data?
        let fileExtension = (filename as NSString).pathExtension.lowercased()
        // Loose files in the dict's css/ js/ fonts/ storage dirs OVERRIDE the
        // MDD-embedded copy.  This matches the GoldenDict / Eudic(欧路)
        // convention: a dictionary ships loose .css/.js/.ttf next to the
        // .mdx/.mdd specifically to patch resources baked into the (often
        // huge) MDD without repacking it — "overhaul"/patch packages depend on
        // this, and fonts are *only* ever shipped loose (MDX/MDD almost never
        // embed them).  Images/audio keep MDD-first (steps 1–2); loose copies
        // of those are rare and the MDD is the canonical source.
        let isLooseOverridable = AppIdentifiers.ResourceExtension.looseOverridable.contains(fileExtension)

        // 0. CSS/JS/fonts: serve the loose storage-dir copy first.
        if isLooseOverridable {
            resourceData = Self.loadFromStorageDir(dictId: dictId, filename: filename, fileExtension: fileExtension)
        }

        // 1. Try MDD with multiple path variations
        if resourceData == nil {
            let pathsToTry = [
                "/" + filename,   // /1.png
                filename,         // 1.png (without leading /)
                "\\" + filename   // \1.png (MDD format)
            ]

            for path in pathsToTry {
                if let data = dict.resource(for: path) {
                    resourceData = data
                    break
                }
            }
        }

        // 2. Fall back to dictionary directory (Library/Dictionaries/{id}/)
        if resourceData == nil, let dictPath = dict.metadata?.path {
            let dictDir = (dictPath as NSString).deletingLastPathComponent
            let filePath = (dictDir as NSString).appendingPathComponent(filename)

            if FileManager.default.fileExists(atPath: filePath) {
                resourceData = try? Data(contentsOf: URL(fileURLWithPath: filePath))
                if resourceData != nil {
                    print("📄 MDictSchemeHandler: Loaded from directory: \(filename)")
                }
            }
        }

        guard var data = resourceData else {
            print("⚠️ MDictSchemeHandler: Resource not found: /\(filename) in \(dictId)")
            return nil
        }

        // For CSS, rewrite any `url(file://...)` font / image references inside
        // the file so they go through the same mdict:// scheme handler.  HTML
        // rewriting at load time only fixes `<link href="file://...">`; the
        // font URLs nested inside an MDX dict's CSS (e.g. `@font-face`)
        // need this second pass or they silently 404 against the mdict origin.
        if fileExtension == "css", let cssText = String(data: data, encoding: .utf8) {
            let rewritten = HTMLResourceRewriter.rewriteResourcePathsInCSS(cssText, dictId: dictId)
            if let rewrittenData = rewritten.data(using: .utf8) {
                data = rewrittenData
            }
        }

        return WebResourceResponse(data: data)
    }

    // MARK: - Loose CSS/JS/Font Override

    /// Load a CSS/JS/font resource from the dictionary's `css/`, `js/`, or
    /// `fonts/` storage directory — where loose files are copied at import.
    /// Tries an exact filename match first, then a case-insensitive match.
    /// Returns `nil` if the directory or file doesn't exist (caller then falls
    /// back to the MDD-embedded copy).
    ///
    /// Fonts are memory-mapped (`.mappedIfSafe`): they're large and read-only,
    /// so mmap keeps them as file-backed clean pages the kernel can evict for
    /// free under memory pressure — they don't count against the app's dirty
    /// footprint regardless of font size (e.g. a 15 MB CJK face).
    private static func loadFromStorageDir(dictId: String, filename: String, fileExtension: String) -> Data? {
        let storage = DictionaryStorageService.shared
        let dirURL: URL
        let options: Data.ReadingOptions
        if fileExtension == AppIdentifiers.ResourceExtension.css {
            dirURL = storage.cssDirectoryURL(id: dictId); options = []
        } else if fileExtension == AppIdentifiers.ResourceExtension.js {
            dirURL = storage.jsDirectoryURL(id: dictId); options = []
        } else if AppIdentifiers.ResourceExtension.fonts.contains(fileExtension) {
            // Fonts are large + read-only → memory-map.
            dirURL = storage.fontsDirectoryURL(id: dictId); options = [.mappedIfSafe]
        } else {
            return nil
        }

        guard let match = DirectoryFileLookup.read(filename, in: dirURL, options: options) else {
            return nil
        }
        if match.isExact {
            print("📄 MDictSchemeHandler: Loaded from storage [\(fileExtension)]: \(filename)")
        } else {
            print("📄 MDictSchemeHandler: Loaded from storage (case-insensitive) [\(fileExtension)]: \(match.fileName)")
        }
        return match.data
    }
}
