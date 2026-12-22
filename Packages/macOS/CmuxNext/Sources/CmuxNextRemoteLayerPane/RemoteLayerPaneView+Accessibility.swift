public import AppKit
import CmuxNextDesign
import CmuxRemoteLayerWire

/// The pane for assistive apps: a group holding the helper's controls. They are the helper's own elements
/// (``RemoteLayerRemoteElement``): an assistive app goes from the pane into the helper's process, as if the app were
/// not in cmux. Where that cannot be, they are cmux's copies (``RemoteLayerAccessibilityMirror``): a build in Preview,
/// which an assistive app may read and not act on; a helper that is not answering, which would keep the app waiting;
/// an older helper, or a macOS without the means.
extension RemoteLayerPaneView {
    /// The helper's own element for its view, while assistive apps get that one.
    var ownElement: NSObject? {
        guard let session, session.phase == .running, session.preview == nil, !session.surfaceHidden else { return nil }
        return helperElement?.object
    }

    /// The names of the pane and its window for the helper (``RemoteLayerMessage/AccessibilityHost``).
    func accessibilityHost() -> RemoteLayerMessage.AccessibilityHost? {
        guard let window, let pane = RemoteLayerRemoteElement.token(for: self),
              let window = RemoteLayerRemoteElement.token(for: window) else { return nil }
        return .init(parent: pane, window: window)
    }

    /// The helper gave an element for its view, or is gone (nil). `pid` is the process at the other end of its socket.
    func takeHelperElement(_ element: RemoteLayerMessage.AccessibilityElement?, of pid: pid_t?) {
        helperElement = element.flatMap { element in pid.flatMap { RemoteLayerRemoteElement(token: element.token, of: $0) } }
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    /// An assistive app focused one of the helper's own elements: what it types next is for that element, so the
    /// pane gets the keyboard, as when the app focuses one of cmux's copies.
    func focusForHelperElement() {
        guard ownElement != nil else { return }
        FocusRoute(.person, "an assistive app focused a control in an any-content pane").moveKeyboard(in: window, to: self)
    }

    public override func accessibilityChildren() -> [Any]? {
        guard let ownElement else { return accessibility.children(of: self) }
        session?.checkAnswering()
        return [ownElement]
    }

    public override func accessibilityLabel() -> String? {
        session?.tabTitle
    }

    /// The helper's control with its focus, while the pane has the keyboard: what is typed goes there.
    public override var accessibilityFocusedUIElement: Any? {
        guard window?.firstResponder === self else { return self }
        return ownElement ?? accessibility.focusedElement ?? self
    }

    /// The helper's control under a point on screen, unless cmux's own card or Preview strip covers it there. For the
    /// helper's own elements this is the one of its view: the assistive app asks it the rest.
    public override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let window else { return nil }
        let local = convert(window.convertPoint(fromScreen: point), from: nil)
        guard bounds.contains(local), !status.covers(convert(local, to: status)) else { return super.accessibilityHitTest(point) }
        return ownElement ?? accessibility.element(at: NSPoint(x: local.x, y: bounds.height - local.y)) ?? self
    }
}
