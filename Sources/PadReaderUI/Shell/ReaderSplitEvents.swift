//
//  ReaderSplitEvents.swift
//  PadReaderUI
//
//  Receives what UIKit reports to the split shell's delegate.
//
//  Why: conforming the open shell itself would make every delegate method
//  part of its interface, for each app's subclass to see and collide with.
//

#if os(iOS)
import UIKit

/// The delegate of the split shell. UIKit holds it weakly, the shell
/// strongly, and it holds the shell weakly.
@MainActor
final class ReaderSplitEvents: NSObject, UISplitViewControllerDelegate {
    weak var shell: ReaderSplitViewController?

    /// UIKit does not report this to a split view with a compact column,
    /// whose change of width reaches the shell as a change of traits. The
    /// shell hands over once, whichever comes.
    func splitViewControllerDidExpand(_ svc: UISplitViewController) {
        shell?.didExpand()
    }
}
#endif
