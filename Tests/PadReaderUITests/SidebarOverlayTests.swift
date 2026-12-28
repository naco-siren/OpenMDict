#if os(iOS)
import Testing
import UIKit
@testable import PadReaderUI

/// Pins the panel that slides over a view: where it lies, and what each
/// slide does before, during and after the animation.
@MainActor
@Suite(.serialized)
struct SidebarOverlayTests {

    /// A panel whose slides wait for the test.
    private final class Panel: SidebarOverlay {
        struct Slide {
            let duration: TimeInterval
            let options: UIView.AnimationOptions
            let changes: () -> Void
            let completion: ((Bool) -> Void)?
        }
        var slides: [Slide] = []
        override func slide(_ duration: TimeInterval, _ options: UIView.AnimationOptions,
                            _ changes: @escaping () -> Void, completion: ((Bool) -> Void)?) {
            slides.append(Slide(duration: duration, options: options, changes: changes, completion: completion))
        }
    }

    /// What the panel shows; it counts how editing ends in it.
    private final class Drawer: UIViewController {
        private(set) var editingEnded: [Bool] = []
        override func setEditing(_ editing: Bool, animated: Bool) {
            super.setEditing(editing, animated: animated)
            if !editing { editingEnded.append(animated) }
        }
    }

    /// In a window, which lays the constraints out again when they change.
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
    private let host = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
    private let drawer = Drawer()

    init() {
        window.addSubview(host)
    }

    @Test("From back to front: the dimming, the strip above the panel, the panel, which is out of sight")
    func layout() {
        // As under a status bar.
        let screen = UIViewController()
        screen.additionalSafeAreaInsets.top = 50
        window.rootViewController = screen
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let host = screen.view!
        let below = UIView()
        host.addSubview(below)
        let panel = Panel(content: drawer, over: host)
        host.layoutIfNeeded()
        let top = host.safeAreaInsets.top
        #expect(top >= 50)
        #expect(host.subviews.count == 4)
        #expect(host.subviews.first === below)
        let (dimming, strip, sheet) = (host.subviews[1], host.subviews[2], host.subviews[3])
        #expect(dimming.isHidden)
        #expect(dimming.alpha == 0)
        #expect(dimming.frame == host.bounds)
        #expect(dimming.gestureRecognizers?.count == 1)
        #expect(sheet.frame == CGRect(x: -320, y: top, width: 320, height: 800 - top))
        #expect(strip.frame == CGRect(x: -320, y: 0, width: 320, height: top))
        #expect(sheet === drawer.navigationController?.view)
        #expect(drawer.navigationController?.parent == nil)
        #expect(!panel.isVisible)
    }

    @Test("It slides in and out with its dimming, which goes away only when the slide has ended")
    func slides() throws {
        let panel = Panel(content: drawer, over: host)
        host.layoutIfNeeded()
        let dimming = host.subviews[0], sheet = host.subviews[2]
        panel.show()
        #expect(panel.isVisible)
        #expect(!dimming.isHidden)
        #expect(dimming.alpha == 0)
        #expect(sheet.frame.minX == -320)
        let slidingIn = try #require(panel.slides.first)
        #expect(slidingIn.duration == 0.3)
        #expect(slidingIn.options == .curveEaseOut)
        #expect(slidingIn.completion == nil)
        slidingIn.changes()
        #expect(dimming.alpha == 1)
        #expect(sheet.frame.minX == 0)
        panel.show()
        #expect(panel.slides.count == 1)

        var completed = 0
        panel.hide { completed += 1 }
        #expect(!panel.isVisible)
        let slidingOut = try #require(panel.slides.last)
        #expect(slidingOut.duration == 0.25)
        #expect(slidingOut.options == .curveEaseIn)
        slidingOut.changes()
        #expect(dimming.alpha == 0)
        #expect(sheet.frame.minX == -320)
        #expect(!dimming.isHidden)
        #expect(completed == 0)
        // Also when the slide was cut short.
        slidingOut.completion?(false)
        #expect(dimming.isHidden)
        #expect(completed == 1)
    }

    @Test("A real slide calls back once, when it has ended")
    func realSlide() async throws {
        window.isHidden = false
        defer { window.isHidden = true }
        let panel = SidebarOverlay(content: drawer, over: host)
        host.layoutIfNeeded()
        let dimming = host.subviews[0]
        panel.show()
        var completed = 0
        panel.hide { completed += 1 }
        #expect(completed == 0)
        #expect(!dimming.isHidden)
        for _ in 0..<100 where completed == 0 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(completed == 1)
        #expect(dimming.isHidden)
    }

    @Test("Hidden already, it calls back at once")
    func hiddenAlready() {
        let panel = Panel(content: drawer, over: host)
        var completed = 0
        panel.hide { completed += 1 }
        #expect(completed == 1)
        #expect(panel.slides.isEmpty)
    }

    @Test("Hiding ends editing, without animation; a tap beside the panel hides it")
    func endingEditing() throws {
        let panel = Panel(content: drawer, over: host)
        panel.show()
        panel.hide()
        #expect(drawer.editingEnded.isEmpty)
        panel.show()
        drawer.setEditing(true, animated: false)
        _ = panel.perform(Selector(("dimmingTapped")))
        #expect(!panel.isVisible)
        #expect(drawer.editingEnded == [false])
    }
}
#endif
