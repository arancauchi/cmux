import AppKit
import CmuxRemoteLayerWire

/// The pane's part of the helper window: it holds the app's view and has the pane's size. It tells the helper when
/// anything inside laid out, so the text state and the accessibility tree follow the view without polling. With a
/// ``host`` it is also an element of cmux's accessibility tree, below the pane, and everything in it with it.
final class RemoteLayerContentView: NSView {
    var onChange: (() -> Void)?
    /// An assistive app focused an element in it.
    var onClientFocus: (() -> Void)?
    /// cmux's pane, the parent of this element. Nil: the helper's elements are its own window's.
    var host: RemoteLayerRemoteElement?
    private var searching = false

    override func layout() {
        super.layout()
        onChange?()
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        onChange?()
    }

    override func isAccessibilityElement() -> Bool { host != nil || super.isAccessibilityElement() }
    override func accessibilityRole() -> NSAccessibility.Role? { host == nil ? super.accessibilityRole() : .group }
    override func accessibilityParent() -> Any? { host?.object ?? super.accessibilityParent() }

    /// The element at a point on screen. The search begins in cmux's window and comes here, where the helper's window
    /// goes on with it as it does for its own.
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard host != nil, let window, !searching else { return super.accessibilityHitTest(point) }
        // The window asks the view under the point, which is this one where there is no other.
        searching = true
        defer { searching = false }
        return window.accessibilityHitTest(point) ?? self
    }

    /// The element with the helper's focus, for cmux's "what has the keyboard" while the pane does.
    override var accessibilityFocusedUIElement: Any? {
        guard host != nil, let window, !searching else { return super.accessibilityFocusedUIElement }
        searching = true
        defer { searching = false }
        return window.accessibilityFocusedUIElement ?? self
    }
}

extension RemoteLayerSurface {
    /// Puts the view's elements in cmux's tree, below the pane `host` names, and gives cmux the element for it. A macOS
    /// without the means answers nothing, and cmux shows its copy of the tree (``contentChanged()`` sends it either way:
    /// `cmux helper tree` reads it).
    func standInHost(_ host: RemoteLayerMessage.AccessibilityHost) {
        guard let pid = hostPID?(), RemoteLayerAccessibilityRequests.listening, RemoteLayerRemoteElement.serveRemotely(),
              let pane = RemoteLayerRemoteElement(token: host.parent, of: pid),
              let cmuxWindow = RemoteLayerRemoteElement(token: host.window, of: pid),
              let token = RemoteLayerRemoteElement.token(for: stage) else { return }
        pane.setWindow(cmuxWindow)
        stage.host = pane
        send(.accessibilityElement(.init(token: token)))
    }

    /// An assistive app focused an element here: the keys it types next go to cmux, so the pane needs cmux's keyboard
    /// too. The app is answered only once the pane has it, or its first keys would go to the terminal beside the pane;
    /// 0.3 s at most (cmux refuses for a build in Preview or a pane not on screen).
    func takeHostKeyboard() {
        guard stage.host != nil, !drawingPaused, !window.hostFocused, !takingKeyboard else { return }
        takingKeyboard = true
        defer { takingKeyboard = false }
        send(.accessibilityFocus)
        let deadline = Date(timeIntervalSinceNow: 0.3)
        while !window.hostFocused, Date.now < deadline, RunLoop.main.run(mode: .default, before: deadline) {}
    }
}
