//
//  DisplayMenus.swift
//  PadReaderUI
//
//  Pull-down menus for a page's zoom step and the app's appearance.
//
//  Each menu is built from a value; the caller rebuilds it when the value
//  changes, so the disabled and checked states match the value it holds.
//  The actions only report the choice; the caller applies and stores it.
//

#if os(iOS)
import PadReaderCore
import UIKit

@MainActor
public enum DisplayMenus {

    /// The SF Symbol that stands for an appearance mode in menus, buttons
    /// and segmented controls.
    nonisolated public static func symbolName(for mode: AppearanceMode) -> String {
        switch mode {
        case .light: return "sun.max"
        case .system: return "circle.lefthalf.filled"
        case .dark: return "moon"
        }
    }

    /// A menu with zoom-in, reset and zoom-out actions for `zoom`.
    ///
    /// An action is disabled when it would not change the step. On iOS 16
    /// and later the actions are small inline icon buttons, ordered out,
    /// reset, in so that the magnifying glasses read from smaller to
    /// larger; earlier systems list them as rows with zoom-in on top.
    public static func makeZoomMenu(
        for zoom: ZoomLevel,
        strings: DisplayMenuStrings = .english,
        onZoomIn: @escaping () -> Void,
        onReset: @escaping () -> Void,
        onZoomOut: @escaping () -> Void
    ) -> UIMenu {
        let title = strings.zoomTitle(zoom.displayString)

        let zoomInAction = UIAction(
            title: strings.zoomIn,
            image: UIImage(systemName: "plus.magnifyingglass"),
            attributes: zoom.canZoomIn ? [] : .disabled
        ) { _ in onZoomIn() }

        let resetAction = UIAction(
            title: strings.resetZoom,
            image: UIImage(systemName: "1.magnifyingglass"),
            attributes: zoom.isDefault ? .disabled : []
        ) { _ in onReset() }

        let zoomOutAction = UIAction(
            title: strings.zoomOut,
            image: UIImage(systemName: "minus.magnifyingglass"),
            attributes: zoom.canZoomOut ? [] : .disabled
        ) { _ in onZoomOut() }

        if #available(iOS 16.0, *) {
            return UIMenu(title: title, preferredElementSize: .small, children: [
                zoomOutAction, resetAction, zoomInAction
            ])
        } else {
            return UIMenu(title: title, children: [
                zoomInAction, resetAction, zoomOutAction
            ])
        }
    }

    /// A menu listing the three appearance modes with a checkmark on
    /// `current`.
    /// - Parameter handler: Called with the chosen mode.
    public static func makeAppearanceMenu(
        current: AppearanceMode,
        strings: DisplayMenuStrings = .english,
        handler: @escaping (AppearanceMode) -> Void
    ) -> UIMenu {
        UIMenu(title: strings.appearanceTitle, children: [
            UIAction(title: strings.light, image: UIImage(systemName: symbolName(for: .light)),
                     state: current == .light ? .on : .off) { _ in handler(.light) },
            UIAction(title: strings.system, image: UIImage(systemName: symbolName(for: .system)),
                     state: current == .system ? .on : .off) { _ in handler(.system) },
            UIAction(title: strings.dark, image: UIImage(systemName: symbolName(for: .dark)),
                     state: current == .dark ? .on : .off) { _ in handler(.dark) },
        ])
    }
}
#endif
