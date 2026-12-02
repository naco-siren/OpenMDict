//
//  EnhanceSliderViewController.swift
//  PadReaderUI
//
//  The popover a page's header opens to set how strongly the source's
//  pages are recoloured in dark appearance.
//

#if os(iOS)
import PadReaderCore
import UIKit

/// A compact popover for choosing how strongly a source's pages are
/// recoloured in dark appearance: an on/off switch and a tier slider in an
/// inset-grouped table.
///
///   ╭─ Dark Enhancements ─────────────────╮
///   │  Enabled                       [ON]  │
///   ╰──────────────────────────────────────╯
///   ╭──────────────────────────────────────╮
///   │  Adjustment              « Bright »  │
///   │  Dim ━━━━━━━━━━━●━━━━━━━━━ Bright    │
///   ╰──────────────────────────────────────╯
///
/// Switching off dims the slider and its labels but keeps them, so the
/// popover's height never changes. Moving the slider previews through
/// `onPreview`; dismissing the popover commits through `onCommit` when the
/// choice differs from the one it opened with.
@MainActor
public final class EnhanceSliderViewController: UITableViewController {

    private let initialStrength: EnhanceDarkModeStrength?
    private var currentStrength: EnhanceDarkModeStrength?
    private let strings: EnhanceSliderStrings
    private let onPreview: (EnhanceDarkModeStrength?) -> Void
    private let onCommit: (EnhanceDarkModeStrength?) -> Void
    private let popoverProxy = PopoverDelegate()

    // --- Reusable controls (stored to read/write state) ---
    let enabledSwitch = UISwitch()
    private weak var adjustmentDetailLabel: UILabel?
    let slider = UISlider()
    /// Stored for dimming when switch is off.
    private weak var adjustmentTextLabel: UILabel?
    private weak var dimLabel: UILabel?
    private weak var brightLabel: UILabel?

    private enum Section: Int, CaseIterable {
        case toggle = 0
        case adjustment = 1
    }
    private enum AdjustmentRow: Int, CaseIterable {
        case label = 0
        case slider = 1
    }

    private var isOn: Bool { currentStrength != nil }

    private static let popoverWidth: CGFloat = 300
    // Hardcoded — contentSize is unreliable before popover presentation.
    // navBar(44) + s0 header(12) + switch row(44) + s0 footer(~28 for description)
    // + s1 header(8) + label row(44) + slider row(44) + s1 footer(8) = 232.
    // Liquid Glass (iOS 26+) needs +16 for taller nav bar chrome.
    private static let popoverHeight: CGFloat = {
        if #available(iOS 26, *) { return 248 }
        return 232
    }()

    public init(current: EnhanceDarkModeStrength?,
                strings: EnhanceSliderStrings = .english,
                onPreview: @escaping (EnhanceDarkModeStrength?) -> Void,
                onCommit: @escaping (EnhanceDarkModeStrength?) -> Void) {
        self.initialStrength = current
        self.currentStrength = current
        self.strings = strings
        self.onPreview = onPreview
        self.onCommit = onCommit
        super.init(style: .insetGrouped)
        popoverProxy.owner = self
    }

    required init?(coder: NSCoder) { fatalError() }

    public var fittingSize: CGSize {
        CGSize(width: Self.popoverWidth, height: Self.popoverHeight)
    }

    /// The delegate the presenter gives the popover: it keeps the popover a
    /// popover in compact width and commits the choice on dismissal. It
    /// lives as long as the controller.
    public var popoverDelegate: any UIPopoverPresentationControllerDelegate {
        popoverProxy
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        title = strings.title

        tableView.isScrollEnabled = false
        tableView.cellLayoutMarginsFollowReadableWidth = false

        // --- Configure controls once ---
        enabledSwitch.isOn = isOn
        enabledSwitch.addTarget(self, action: #selector(switchToggled(_:)), for: .valueChanged)

        slider.minimumValue = 0
        slider.maximumValue = Float(EnhanceDarkModeStrength.allTiers.count - 1)
        if let s = currentStrength, let idx = EnhanceDarkModeStrength.allTiers.firstIndex(of: s) {
            slider.value = Float(idx)
        } else {
            slider.value = Float(EnhanceDarkModeStrength.allTiers.firstIndex(of: .standard) ?? 3)
        }
        slider.isEnabled = isOn
        slider.isContinuous = true
        slider.addTarget(self, action: #selector(sliderChanged(_:)), for: .valueChanged)
        slider.addTarget(self, action: #selector(sliderEnded(_:)), for: [.touchUpInside, .touchUpOutside])
    }

    // MARK: - UITableViewDataSource

    public override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count  // always 2
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .toggle:     return 1
        case .adjustment: return AdjustmentRow.allCases.count
        }
    }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section(rawValue: indexPath.section)! {
        case .toggle:
            let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
            cell.textLabel?.text = strings.enabled
            cell.accessoryView = enabledSwitch
            cell.selectionStyle = .none
            return cell

        case .adjustment:
            switch AdjustmentRow(rawValue: indexPath.row)! {
            case .label:
                let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
                cell.textLabel?.text = strings.adjustment
                cell.selectionStyle = .none
                adjustmentTextLabel = cell.textLabel
                adjustmentDetailLabel = cell.detailTextLabel
                updateAdjustmentLabel()
                updateSliderEnabledAppearance()
                return cell

            case .slider:
                let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
                cell.selectionStyle = .none

                let dim = UILabel()
                dim.text = strings.minimumLabel
                dim.font = .preferredFont(forTextStyle: .caption1)
                dim.textColor = .tertiaryLabel
                dim.setContentHuggingPriority(.required, for: .horizontal)
                self.dimLabel = dim

                let bright = UILabel()
                bright.text = strings.maximumLabel
                bright.font = .preferredFont(forTextStyle: .caption1)
                bright.textColor = .tertiaryLabel
                bright.setContentHuggingPriority(.required, for: .horizontal)
                self.brightLabel = bright

                let stack = UIStackView(arrangedSubviews: [dim, slider, bright])
                stack.axis = .horizontal
                stack.spacing = 8
                stack.alignment = .center
                stack.translatesAutoresizingMaskIntoConstraints = false

                cell.contentView.addSubview(stack)
                NSLayoutConstraint.activate([
                    stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 6),
                    stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -6),
                    stack.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
                    stack.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
                ])
                updateSliderEnabledAppearance()
                return cell
            }
        }
    }

    // MARK: - Section spacing (compact popover, minimize "chin")

    public override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 0 ? 12 : 8
    }

    public override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section == 0 ? UITableView.automaticDimension : 8
    }

    public override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? { UIView() }

    public override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == 0 else { return UIView() }
        // Section 0 footer: explains the purpose of the enhancement.
        let footer = UITableViewHeaderFooterView()
        var config = footer.defaultContentConfiguration()
        config.text = strings.footer
        config.textProperties.font = .preferredFont(forTextStyle: .caption1)
        config.textProperties.color = .secondaryLabel
        config.textProperties.transform = .none  // suppress insetGrouped default uppercase
        footer.contentConfiguration = config
        return footer
    }

    // MARK: - Actions

    @objc func switchToggled(_ sender: UISwitch) {
        if sender.isOn {
            // Slider position is the source of truth — it never moves on toggle.
            let idx = Int(slider.value.rounded())
            let clamped = min(max(idx, 0), EnhanceDarkModeStrength.allTiers.count - 1)
            currentStrength = EnhanceDarkModeStrength.allTiers[clamped]
        } else {
            currentStrength = nil
        }
        updateAdjustmentLabel()
        updateSliderEnabledAppearance()
        onPreview(currentStrength)
    }

    @objc func sliderChanged(_ sender: UISlider) {
        let idx = Int(sender.value.rounded())
        let clamped = min(max(idx, 0), EnhanceDarkModeStrength.allTiers.count - 1)
        let strength = EnhanceDarkModeStrength.allTiers[clamped]
        guard strength != currentStrength else { return }
        currentStrength = strength
        updateAdjustmentLabel()
        onPreview(strength)
    }

    @objc func sliderEnded(_ sender: UISlider) {
        let idx = Int(sender.value.rounded())
        let clamped = Float(min(max(idx, 0), EnhanceDarkModeStrength.allTiers.count - 1))
        UIView.animate(withDuration: 0.15) {
            sender.setValue(clamped, animated: true)
        }
    }

    private func updateAdjustmentLabel() {
        let idx = Int(slider.value.rounded())
        let clamped = min(max(idx, 0), EnhanceDarkModeStrength.allTiers.count - 1)
        adjustmentDetailLabel?.text = strings.tierName(EnhanceDarkModeStrength.allTiers[clamped])
    }

    /// Dim/undim the adjustment section based on the enabled switch.
    private func updateSliderEnabledAppearance() {
        let enabled = isOn
        slider.isEnabled = enabled
        let textColor: UIColor = enabled ? .label : .tertiaryLabel
        let detailColor: UIColor = enabled ? .secondaryLabel : .tertiaryLabel
        adjustmentTextLabel?.textColor = textColor
        adjustmentDetailLabel?.textColor = detailColor
        dimLabel?.textColor = enabled ? .tertiaryLabel : .quaternaryLabel
        brightLabel?.textColor = enabled ? .tertiaryLabel : .quaternaryLabel
    }

    // MARK: - Popover dismissal

    /// Reports the choice through `onCommit` when it differs from the one
    /// the popover opened with.
    func commitIfChanged() {
        if currentStrength != initialStrength {
            onCommit(currentStrength)
        }
    }
}

/// Keeps the popover delegate methods off the controller's public surface.
@MainActor
private final class PopoverDelegate: NSObject, UIPopoverPresentationControllerDelegate {

    weak var owner: EnhanceSliderViewController?

    func adaptivePresentationStyle(for controller: UIPresentationController,
                                   traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        .none
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        owner?.commitIfChanged()
    }
}
#endif
