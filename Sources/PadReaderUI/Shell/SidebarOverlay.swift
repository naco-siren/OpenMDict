//
//  SidebarOverlay.swift
//  PadReaderUI
//
//  A panel that slides over a view from its leading edge, with the rest of
//  the view dimmed; a tap beside the panel closes it.
//
//  Why: a tab bar controller takes every child for one more tab, so the
//  panel's navigation controller cannot be its child. Only its view is in
//  the hierarchy, and what a parent would do for it is done here.
//

#if os(iOS)
import UIKit

/// Slides `content`, in a navigation controller of its own, over a view.
@MainActor
class SidebarOverlay: NSObject {
    /// The width of the panel.
    static let width: CGFloat = 320

    private(set) var isVisible = false

    private let content: UIViewController
    private let navigation: UINavigationController
    private let dimming = UIView()
    private let host: UIView
    /// The panel's distance from the leading edge: none, or minus its
    /// width.
    private var leading: NSLayoutConstraint!

    /// Adds the panel to `host`, out of sight at its leading edge.
    init(content: UIViewController, over host: UIView) {
        self.content = content
        self.host = host
        navigation = UINavigationController(rootViewController: content)
        super.init()
        layOut()
    }

    /// From back to front: the dimming, the strip above the panel in the
    /// panel's colour, the panel.
    private func layOut() {
        dimming.backgroundColor = UIColor.black.withAlphaComponent(0.3)
        dimming.alpha = 0
        dimming.isHidden = true
        dimming.translatesAutoresizingMaskIntoConstraints = false
        dimming.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dimmingTapped)))
        host.addSubview(dimming)

        // Below the top of the safe area: the panel gets no safe area from
        // a parent. A strip fills the status bar's place above it.
        let panel = navigation.view!
        panel.backgroundColor = .systemGroupedBackground
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.25
        panel.layer.shadowRadius = 10
        panel.layer.shadowOffset = CGSize(width: 2, height: 0)
        host.addSubview(panel)

        let strip = UIView()
        strip.backgroundColor = .systemGroupedBackground
        strip.translatesAutoresizingMaskIntoConstraints = false
        host.insertSubview(strip, belowSubview: panel)

        leading = panel.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: -Self.width)
        NSLayoutConstraint.activate([
            dimming.topAnchor.constraint(equalTo: host.topAnchor),
            dimming.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            dimming.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            dimming.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            panel.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor),
            panel.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            panel.widthAnchor.constraint(equalToConstant: Self.width),
            leading,
            strip.topAnchor.constraint(equalTo: host.topAnchor),
            strip.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor),
            strip.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            strip.widthAnchor.constraint(equalTo: panel.widthAnchor),
        ])
    }

    @objc private func dimmingTapped() { hide() }

    /// Slides the panel in; does nothing when it is visible.
    func show() {
        guard !isVisible else { return }
        isVisible = true
        dimming.isHidden = false
        host.layoutIfNeeded()
        leading.constant = 0
        slide(0.3, .curveEaseOut, {
            self.dimming.alpha = 1
            self.host.layoutIfNeeded()
        }, completion: nil)
    }

    /// Slides the panel away and calls `completion` when it is gone; at
    /// once when it is not visible. It counts as not visible from this call
    /// on, and what is being edited in it is not any more.
    func hide(completion: (() -> Void)? = nil) {
        guard isVisible else { completion?(); return }
        isVisible = false
        if content.isEditing {
            content.setEditing(false, animated: false)
        }
        leading.constant = -Self.width
        slide(0.25, .curveEaseIn, {
            self.dimming.alpha = 0
            self.host.layoutIfNeeded()
        }, completion: { _ in
            self.dimming.isHidden = true
            completion?()
        })
    }

    /// Animates `changes`. Package tests end the slide themselves.
    func slide(_ duration: TimeInterval, _ options: UIView.AnimationOptions,
               _ changes: @escaping () -> Void, completion: ((Bool) -> Void)?) {
        UIView.animate(withDuration: duration, delay: 0, options: options, animations: changes, completion: completion)
    }
}
#endif
