//
//  LoadingViewController.swift
//  OpenMDict-iOS
//
//  Shows and hides PadReader's work indicator, a loading modal the user
//  cannot dismiss, over any of the app's screens.
//

import PadReaderUI
import UIKit

extension UIViewController {

    /// Show a non-dismissable loading modal
    func showLoadingModal(message: String) -> WorkIndicatorViewController {
        let indicator = WorkIndicatorViewController(message: message)
        present(indicator, animated: true)
        return indicator
    }

    /// Hide the loading modal
    func hideLoadingModal(_ indicator: WorkIndicatorViewController?, completion: (() -> Void)? = nil) {
        indicator?.dismiss(animated: true, completion: completion)
    }
}
