//
//  WorkIndicatorPresenter.swift
//  PadReaderUI
//
//  The work indicator a layout has up while a source is being added.
//
//  Why: what follows an added source waits until the indicator is gone, as
//  nothing new shows under a modal screen. Both layouts put it up and take
//  it away in the same way.
//

#if os(iOS)
import UIKit

/// Puts a work indicator over a controller and takes it away again.
@MainActor
final class WorkIndicatorPresenter {
    /// Weak: UIKit keeps an indicator that is up. One it refused to present
    /// counts as none.
    private weak var indicator: WorkIndicatorViewController?

    func show(_ message: String, over presenter: UIViewController) {
        let indicator = WorkIndicatorViewController(message: message)
        self.indicator = indicator
        presenter.present(indicator, animated: true)
    }

    /// Takes the indicator away, then calls `completion`. Without an
    /// indicator nothing happens, and `completion` is not called.
    func hide(completion: (() -> Void)? = nil) {
        indicator?.dismiss(animated: true, completion: completion)
        // At once, so that a second report waits for nothing.
        indicator = nil
    }
}
#endif
