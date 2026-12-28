import Foundation
import PadReaderUI

// The fake domain's links. Its pages are served under `archive://<box id>/`
// and name other papers by their paths, so a fragment link to another paper
// of the same box is a link to open that paper, not a jump within the page.
// A `cite://` link is a citation the app shows elsewhere.

extension FakeReferenceDomain {

    /// The archive's link policy: `cite` is its own scheme, pages are
    /// served under `archive`, and only fragment links to the paper being
    /// shown are jumps within the page.
    static let archivePolicy = PageLinkPolicy(
        interceptedSchemes: ["cite"],
        resourceScheme: "archive",
        anchorRule: .sameDocument
    )
}

/// The archive's router. A link the policy left to it that points at
/// another paper of the box being shown opens that paper: the key is the
/// link's path, percent-decoded and without its leading slash, and the
/// fragment is kept apart from it. A citation goes to the app. Anything
/// else is refused.
struct FakeArchiveRouting: PageLinkRouting {
    func route(_ url: URL, link: RoutedLink, context: PageLinkContext) -> PageLinkRoute {
        switch link {
        case .intercepted(scheme: "cite"):
            return .notify
        case .intercepted:
            return .cancel
        case .unhandled:
            guard url.scheme?.lowercased() == "archive",
                  let host = url.host, host == context.documentURL?.host,
                  let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path else {
                return .cancel
            }
            let key = path.hasPrefix("/") ? String(path.dropFirst()) : path
            return key.isEmpty ? .cancel : .openEntry(key: key, fragment: url.fragment)
        }
    }
}
