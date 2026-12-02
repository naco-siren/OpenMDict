#if os(iOS)
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the enhance slider popover: its table layout and copy, the
/// previews its switch and slider send, and the commit on dismissal.
///
/// SwiftPM test bundles on iOS run without a UIApplication, so
/// `sendActions` never reaches a target; the tests set a control's value
/// and call its handler directly, as the control would.
@MainActor
@Suite
struct EnhanceSliderViewControllerTests {

    private static let custom = EnhanceSliderStrings(
        title: "Recolour", enabled: "On", adjustment: "Level",
        footer: "Why recolour", minimumLabel: "Low", maximumLabel: "High",
        tierName: { "Tier \($0.rawValue)" }
    )

    /// Records what the controller reports.
    private final class Recorder {
        var previews: [EnhanceDarkModeStrength?] = []
        var commits: [EnhanceDarkModeStrength?] = []
    }

    private func makeController(
        current: EnhanceDarkModeStrength?,
        recorder: Recorder = Recorder()
    ) -> EnhanceSliderViewController {
        let vc = EnhanceSliderViewController(
            current: current, strings: Self.custom,
            onPreview: { recorder.previews.append($0) },
            onCommit: { recorder.commits.append($0) }
        )
        vc.loadViewIfNeeded()
        return vc
    }

    private func cell(_ vc: EnhanceSliderViewController, _ section: Int, _ row: Int) -> UITableViewCell {
        vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: row, section: section))
    }

    private func dismiss(_ vc: EnhanceSliderViewController) {
        vc.popoverDelegate.presentationControllerDidDismiss?(
            UIPresentationController(presentedViewController: vc, presenting: nil)
        )
    }

    @Test("The table has a switch section and a two-row adjustment section")
    func layout() {
        let vc = makeController(current: .standard)
        #expect(vc.numberOfSections(in: vc.tableView) == 2)
        #expect(vc.tableView(vc.tableView, numberOfRowsInSection: 0) == 1)
        #expect(vc.tableView(vc.tableView, numberOfRowsInSection: 1) == 2)
    }

    @Test("Every visible text comes from the injected strings")
    func copyFromStrings() throws {
        let vc = makeController(current: .bright)
        #expect(vc.title == "Recolour")

        let toggle = cell(vc, 0, 0)
        #expect(toggle.textLabel?.text == "On")
        #expect(toggle.accessoryView === vc.enabledSwitch)

        let adjustment = cell(vc, 1, 0)
        #expect(adjustment.textLabel?.text == "Level")
        #expect(adjustment.detailTextLabel?.text == "Tier 1")

        let sliderCell = cell(vc, 1, 1)
        let stack = try #require(sliderCell.contentView.subviews.compactMap { $0 as? UIStackView }.first)
        let labels = stack.arrangedSubviews.compactMap { $0 as? UILabel }
        #expect(labels.map(\.text) == ["Low", "High"])
        #expect(stack.arrangedSubviews.contains { $0 === vc.slider })

        let footer = try #require(
            vc.tableView(vc.tableView, viewForFooterInSection: 0) as? UITableViewHeaderFooterView
        )
        let config = try #require(footer.contentConfiguration as? UIListContentConfiguration)
        #expect(config.text == "Why recolour")
    }

    @Test("The controls open on the current strength")
    func initialState() {
        let on = makeController(current: .brighter)
        #expect(on.enabledSwitch.isOn)
        #expect(on.slider.isEnabled)
        #expect(on.slider.value == 5)

        let off = makeController(current: nil)
        #expect(!off.enabledSwitch.isOn)
        #expect(!off.slider.isEnabled)
        #expect(off.slider.value == 3)
    }

    @Test("The switch previews off and back on at the slider's tier")
    func switchPreviews() {
        let recorder = Recorder()
        let vc = makeController(current: .standard, recorder: recorder)
        let adjustment = cell(vc, 1, 0)

        vc.enabledSwitch.isOn = false
        vc.switchToggled(vc.enabledSwitch)
        #expect(recorder.previews == [nil])
        #expect(!vc.slider.isEnabled)
        #expect(adjustment.detailTextLabel?.text == "Tier 0")

        vc.enabledSwitch.isOn = true
        vc.switchToggled(vc.enabledSwitch)
        #expect(recorder.previews == [nil, .standard])
        #expect(vc.slider.isEnabled)
    }

    @Test("The slider previews a new tier once and names it")
    func sliderPreviews() {
        let recorder = Recorder()
        let vc = makeController(current: .standard, recorder: recorder)
        let adjustment = cell(vc, 1, 0)
        #expect(adjustment.detailTextLabel?.text == "Tier 0")

        vc.slider.value = 5
        vc.sliderChanged(vc.slider)
        #expect(recorder.previews == [.brighter])
        #expect(adjustment.detailTextLabel?.text == "Tier 2")

        vc.slider.value = 5
        vc.sliderChanged(vc.slider)
        #expect(recorder.previews == [.brighter])
    }

    @Test("Dismissing commits only a changed strength")
    func commitOnDismiss() {
        let unchanged = Recorder()
        let same = makeController(current: .standard, recorder: unchanged)
        dismiss(same)
        #expect(unchanged.commits.isEmpty)

        let changed = Recorder()
        let moved = makeController(current: .standard, recorder: changed)
        moved.slider.value = 5
        moved.sliderChanged(moved.slider)
        dismiss(moved)
        #expect(changed.commits == [.brighter])

        let switchedOff = Recorder()
        let off = makeController(current: .dim, recorder: switchedOff)
        off.enabledSwitch.isOn = false
        off.switchToggled(off.enabledSwitch)
        dismiss(off)
        #expect(switchedOff.commits == [nil])

        let backAgain = Recorder()
        let round = makeController(current: .standard, recorder: backAgain)
        round.slider.value = 5
        round.sliderChanged(round.slider)
        round.slider.value = 3
        round.sliderChanged(round.slider)
        dismiss(round)
        #expect(backAgain.commits.isEmpty)
    }

    @Test("The popover stays a popover in compact width")
    func adaptiveStyle() {
        let vc = makeController(current: nil)
        let controller = UIPresentationController(presentedViewController: vc, presenting: nil)
        let style = vc.popoverDelegate.adaptivePresentationStyle?(
            for: controller, traitCollection: UITraitCollection(horizontalSizeClass: .compact)
        )
        #expect(style == UIModalPresentationStyle.none)
    }

    @Test("The popover delegate is one object for the controller's life")
    func delegateIsStable() {
        let vc = makeController(current: nil)
        #expect(vc.popoverDelegate === vc.popoverDelegate)
    }

    @Test("The fitting size matches the table's fixed height")
    func fittingSize() {
        let vc = makeController(current: nil)
        if #available(iOS 26, *) {
            #expect(vc.fittingSize == CGSize(width: 300, height: 248))
        } else {
            #expect(vc.fittingSize == CGSize(width: 300, height: 232))
        }
    }
}
#endif
