import SwiftUI
import AppKit

extension CALayer {
    /// Lets the layer come up (or go) by itself: the render server plays it, so it stays smooth while the main thread
    /// builds the next view, and it only starts once that view is ready. One that is running is taken over where it is.
    func playFade(appearing: Bool, from away: CATransform3D) {
        let now = animation(forKey: Self.fadeKey) == nil ? nil : presentation()
        let fade = CABasicAnimation(keyPath: "opacity"), move = CABasicAnimation(keyPath: "transform")
        fade.fromValue = now?.opacity ?? (appearing ? 0 : 1)
        fade.toValue = appearing ? 1 : 0
        move.fromValue = now?.transform ?? (appearing ? away : CATransform3DIdentity)
        move.toValue = appearing ? CATransform3DIdentity : away
        let both = CAAnimationGroup()
        both.animations = [fade, move]
        both.duration = appearing ? PopMotion.appearDuration : PopMotion.leaveDuration
        both.timingFunction = appearing ? CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1) : CAMediaTimingFunction(name: .easeOut)
        if !appearing { // the layer itself is untouched, so it has to stay away until its window is gone
            both.isRemovedOnCompletion = false
            both.fillMode = .forwards
        }
        add(both, forKey: Self.fadeKey)
    }

    static let fadeKey = "popFade"
}

/// A floating window that grows a little out of the place the pointer is at, and fades when it closes.
///
/// For everybody else it is closed at once: `isVisible` is false, clicks go through, and the keyboard is back with the
/// app underneath, which writing into a selection relies on. Only its picture stays for `leaveDuration`. AppKit's own
/// `.utilityWindow` fade does the same, but shown again halfway it first fades out and then pops up.
/// `animationBehavior = .none` turns all of it off.
class FadingPanel: NSPanel {
    /// Closed, but its picture is still on the screen: screenshots have to leave it out.
    private(set) var isLeaving = false
    private var releasesContent = false
    private var ignoredMouse = false
    private var leaving = 0

    override var isVisible: Bool { super.isVisible && !isLeaving }

    override func orderFrontRegardless() {
        appear { super.orderFrontRegardless() }
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        appear { super.makeKeyAndOrderFront(sender) }
    }

    override func orderOut(_ sender: Any?) {
        guard !isLeaving else { return }
        leaving += 1
        guard isVisible, isAnimated else {
            super.orderOut(sender)
            // Deferred: closing often runs inside an action of the very view that is let go.
            DispatchQueue.main.async { [self, leaving] in if leaving == self.leaving, !isVisible { releaseContent() } }
            return
        }
        isLeaving = true
        ignoredMouse = ignoresMouseEvents
        ignoresMouseEvents = true
        if isKeyWindow { // gives the keyboard back now; both orders reach the screen together
            super.orderOut(sender)
            super.orderFrontRegardless()
        }
        play(appearing: false)
        // Not the animation's own end: that never comes while the display sleeps.
        DispatchQueue.main.asyncAfter(deadline: .now() + PopMotion.leaveDuration) { [self, leaving] in
            if isLeaving, leaving == self.leaving { leave() }
        }
    }

    private func leave() {
        super.orderOut(nil)
        stay()
        contentView?.layer?.removeAnimation(forKey: CALayer.fadeKey)
        if hasShadow { alphaValue = 1 }
        releaseContent()
    }

    /// Closes it and then drops its view: a hidden SwiftUI tree goes on observing and rendering.
    func orderOutReleasingContent() {
        releasesContent = true
        orderOut(nil)
    }

    /// Other content in a window that may be open: the old one fades out on top of it. Not a `CATransition`, which keeps
    /// the old picture at the bottom left when the height changes.
    func replaceContent(with view: NSView, frame: CGRect) {
        let old = isVisible && isAnimated ? contentView : nil, size = self.frame.size
        setFrame(frame, display: true)
        contentView = view
        guard let old, let frameView = view.superview else { return }
        old.autoresizingMask = []
        old.frame = CGRect(origin: CGPoint(x: 0, y: frameView.bounds.height - size.height), size: size) // its top edge stays in place
        frameView.addSubview(old)
        old.layer?.playFade(appearing: false, from: CATransform3DIdentity)
        DispatchQueue.main.asyncAfter(deadline: .now() + PopMotion.leaveDuration) { old.removeFromSuperview() }
    }

    private func releaseContent() {
        if releasesContent { contentView = nil }
        releasesContent = false
    }

    private func stay() {
        guard isLeaving else { return }
        isLeaving = false
        ignoresMouseEvents = ignoredMouse
    }

    private func appear(_ order: () -> Void) {
        let isNew = !isVisible
        stay()
        releasesContent = false
        if isNew, isAnimated { play(appearing: true) }
        order()
    }

    private var isAnimated: Bool { animationBehavior != .none && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func play(appearing: Bool) {
        guard !hasShadow else { // the shadow is the window server's, and only the window's alpha takes it along
            if appearing, !super.isVisible { alphaValue = 0 }
            NSAnimationContext.runAnimationGroup {
                $0.duration = appearing ? PopMotion.appearDuration : PopMotion.leaveDuration
                $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = appearing ? 1 : 0
            }
            return
        }
        contentView?.wantsLayer = true
        guard let layer = contentView?.layer else { return }
        let pointer = NSEvent.mouseLocation, size = frame.size
        let x = min(max(pointer.x - frame.minX, 0), size.width) - layer.position.x, y = min(max(pointer.y - frame.minY, 0), size.height) - layer.position.y
        let scale = max(0.94, 1 - 16 / max(size.width, size.height, 1)) // the far edge moves 16 pt at most, however large it is
        layer.playFade(appearing: appearing, from: CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0))
    }
}

/// Behind the content of a scroll view: when `page` changes, what has just been put there comes up.
/// A SwiftUI transition would keep and lay out both pages, and its first frames are lost while the new one is built.
struct PageEntrance<Page: Equatable>: NSViewRepresentable {
    let page: Page

    final class Marker: NSView {
        var page: Page?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        marker.page = page
        return marker
    }

    func updateNSView(_ marker: Marker, context: Context) {
        guard marker.page != page else { return }
        marker.page = page
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = marker.enclosingScrollView?.documentView?.layer else { return }
        layer.removeAnimation(forKey: CALayer.fadeKey) // another page, so nothing to go on from
        layer.playFade(appearing: true, from: CATransform3DMakeTranslation(0, 10, 0))
    }
}
