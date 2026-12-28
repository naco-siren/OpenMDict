//
//  Notifications.swift
//  OpenMDict-iOS
//
//  App-wide notification names
//

import Foundation

extension Notification.Name {
    /// A passive nuclear reset completed on this device (triggered by
    /// another device's NuclearResetSignal).  Each scene should destroy
    /// extra windows and replace its rootViewController.
    static let passiveResetDidComplete = Notification.Name("passiveResetDidComplete")
}
