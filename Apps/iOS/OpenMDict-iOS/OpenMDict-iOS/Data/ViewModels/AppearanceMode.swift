//
//  AppearanceMode.swift
//  OpenMDict-iOS
//
//  Appearance mode UIKit mapping, menus and persistence. The mode itself is
//  `AppearanceMode` in PadReaderCore.
//

import PadReaderCore
import PadReaderUI
import UIKit

// MARK: - Appearance Mode

extension AppearanceMode {
    var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light: return .light
        case .system: return .unspecified
        case .dark: return .dark
        }
    }
}

// MARK: - UI Factories

extension AppearanceMode {

    /// SF Symbol icon for the current mode.
    var icon: UIImage {
        UIImage(systemName: DisplayMenus.symbolName(for: self))!
    }

    /// Pull-down menu showing all three modes with a checkmark on the current one.
    /// - Parameter handler: Called with the selected mode.
    func menu(handler: @escaping (AppearanceMode) -> Void) -> UIMenu {
        DisplayMenus.makeAppearanceMenu(current: self, strings: .openMDict, handler: handler)
    }

    /// Three-segment control (sun / half-circle / moon) with the current mode selected.
    func segmentedControl(target: AnyObject, action: Selector) -> UISegmentedControl {
        let seg = UISegmentedControl(items: AppearanceMode.allCases.map {
            UIImage(systemName: DisplayMenus.symbolName(for: $0))!
        })
        seg.selectedSegmentIndex = rawValue
        seg.addTarget(target, action: action, for: .valueChanged)
        return seg
    }
}

// MARK: - UserDefaults Extension

extension UserDefaults {
    /// App Group shared defaults visible to both main app and extensions.
    static let shared = UserDefaults(suiteName: AppIdentifiers.appGroupIdentifier)!

    private static let appearanceModeKey = "appearanceMode"
    private static let appearanceModeTimestampKey = "appearanceModeTimestamp"

    var appearanceMode: AppearanceMode {
        get { AppearanceMode(rawValue: integer(forKey: Self.appearanceModeKey)) ?? .system }
        set { set(newValue.rawValue, forKey: Self.appearanceModeKey) }
    }

    /// Timestamp of the last appearance mode write (only meaningful on shared suite).
    var appearanceModeTimestamp: Double {
        get { double(forKey: Self.appearanceModeTimestampKey) }
        set { set(newValue, forKey: Self.appearanceModeTimestampKey) }
    }

    /// Write appearance mode to this suite and stamp the current time.
    /// Use this instead of the raw setter when the write should be
    /// visible to the merge logic in AppDelegate.
    func setAppearanceModeStamped(_ mode: AppearanceMode) {
        appearanceMode = mode
        appearanceModeTimestamp = Date().timeIntervalSince1970
    }
}
