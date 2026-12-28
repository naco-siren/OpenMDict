import Foundation

extension FakeReferenceDomain {

    /// A paper as a complete HTML document, the way a source that supplies
    /// whole pages hands one over.
    ///
    /// It is shaped to catch a renderer that treats it as a fragment or
    /// matches tags loosely: the head has an attribute and content of its
    /// own, the body holds a `<header>` element, and the part to search is
    /// picked by an attribute value in single quotes.
    static let samplePageDocument = """
    <!DOCTYPE html>
    <html lang="en">
    <head data-box="box-letters">
    <meta charset="utf-8">
    <title>From the Harbour Office</title>
    <style>.paper p { margin: 0; }</style>
    </head>
    <body class="paper">
    <header><h1>From the Harbour Office</h1></header>
    <main data-part='text'>
    <p>The papers for <a href="1931/01/02-reply.txt#p2">the reply</a> arrived.</p>
    <img src="scans/folio-1.png" alt="Folio 1">
    </main>
    </body>
    </html>
    """

    /// Selects the part of `samplePageDocument` that holds the paper's text.
    static let samplePageRootSelector = "main[data-part='text']"

    /// Points the sample's scan addresses at the archive's own scheme, the
    /// way an app's transform rewrites resource addresses.
    static let archiveAddresses: @Sendable (String) -> String = { markup in
        markup.replacingOccurrences(of: #"src="scans/"#, with: #"src="archive://box-letters/scans/"#)
    }
}
