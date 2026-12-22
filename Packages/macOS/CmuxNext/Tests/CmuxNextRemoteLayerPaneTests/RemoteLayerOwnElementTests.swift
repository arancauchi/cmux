import AppKit
@testable import CmuxNextRemoteLayerPane
import CmuxNextWakeupsTestSupport
import CmuxRemoteLayerWire
import Darwin
import Testing

/// When assistive apps get the helper's own elements in the pane, and when cmux's copy of them: a build in Preview is
/// read and never acted on, and a helper that hangs must not keep the app that reads cmux waiting.
@MainActor @Suite(.serialized)
struct RemoteLayerOwnElementTests {
    typealias Session = RemoteLayerPaneSessionTests

    /// The stand-in helper runs in this process, so an element of it is one of ours.
    private let view = NSView()

    private func element(of pid: pid_t = getpid()) throws -> RemoteLayerMessage {
        var token = try #require(RemoteLayerRemoteElement.token(for: view))
        withUnsafeBytes(of: pid) { token.replaceSubrange(token.startIndex..<token.startIndex + 4, with: $0) }
        return .accessibilityElement(.init(token: token))
    }

    private func isOwn(_ session: RemoteLayerPaneSession) -> Bool {
        let children = session.view.accessibilityChildren() ?? []
        return children.count == 1 && (children[0] as? NSObject)?.className == "NSAccessibilityRemoteUIElement"
    }

    /// A running helper with one button in the tree it sends.
    private func running(_ launcher: Session.StandInLauncher = .init(), clock: any Clock<Duration> = ContinuousClock())
        async throws -> (RemoteLayerPaneSession, Session.StandInHelper, NSWindow) {
        let (session, helper, window) = try await Session.running(launcher, clock: clock)
        helper.send(.accessibilityTree(.init(nodes: [.init(id: 1, parent: -1, role: "AXGroup", x: 0, y: 0, width: 480, height: 320),
                                                     .init(id: 2, parent: 1, role: "AXButton", label: "Add", x: 0, y: 0, width: 80, height: 30, actions: [.press])],
                                             stableIDs: true)))
        try await Session.until { session.view.accessibility.count == 2 }
        return (session, helper, window)
    }

    @Test func aHelperThatGivesItsElementIsReadDirectly() async throws {
        let (session, helper, window) = try await running()
        defer { window.close() }
        try await Session.until { helper.messages.contains { $0.type == "axHost" } }
        // An older helper never answers: cmux's copy stays.
        #expect(!isOwn(session) && (session.view.accessibilityChildren()?.first as? RemoteLayerAccessibilityElement)?.node.id == 2)
        helper.send(try element())
        try await Session.until { isOwn(session) }
        #expect(session.report["ax_own_elements"] as? Bool == true)
        // `cmux helper tree` reads the copy, which goes on.
        #expect(session.view.accessibility.treeReport.count == 2)
        // The helper's picture goes, and its elements with it.
        helper.send(.context(.init(id: 0)))
        try await Session.until { !isOwn(session) }
    }

    @Test func anElementOfAThirdProcessIsNotShown() async throws {
        let (session, helper, window) = try await running()
        defer { window.close() }
        helper.send(try element(of: getppid()))
        helper.send(.title(.init(text: "after")))
        try await Session.until { session.tabTitle == "after" }
        #expect(session.view.helperElement == nil && !isOwn(session))
    }

    @Test func aBuildInPreviewIsReadAsACopyAndGetsNoKeyboard() async throws {
        let (session, helper, window) = try await running(.init(preview: RemoteLayerPanePreviewTests.build))
        defer { window.close() }
        helper.send(try element())
        helper.send(.accessibilityFocus)
        try await Session.until { session.view.helperElement != nil }
        #expect(!isOwn(session) && window.firstResponder !== session.view)
        session.usePreviewedBuild()
        #expect(isOwn(session))
    }

    @Test func aFocusedElementBringsTheKeyboardToThePane() async throws {
        let (session, helper, window) = try await running()
        defer { window.close() }
        let terminal = NSTextView(frame: NSRect(x: 0, y: 0, width: 50, height: 50))
        window.contentView?.addSubview(terminal)
        window.makeFirstResponder(terminal)
        // Only for elements an assistive app got from this pane.
        helper.send(.accessibilityFocus)
        helper.send(try element())
        try await Session.until { isOwn(session) }
        #expect(window.firstResponder === terminal)
        helper.send(.accessibilityFocus)
        try await Session.until { window.firstResponder === session.view }
        #expect((session.view.accessibilityFocusedUIElement as? NSObject)?.className == "NSAccessibilityRemoteUIElement")
        try await Session.until { helper.messages.contains(.focus(.init(focused: true))) }
    }

    /// A client's requests go to the helper, past cmux: only the read of the pane shows cmux that one is coming.
    @Test func aReadFindsAHelperThatHangsAndTheCopyTakesOver() async throws {
        let clock = ManualClock()
        let (session, helper, window) = try await running(clock: clock)
        defer { window.close() }
        helper.send(try element())
        try await Session.until { session.view.helperElement != nil }
        try await Session.until { helper.messages.contains { $0.type == "ping" } }
        helper.send(.ack(.init(seq: session.sentSeq)))
        try await Session.until { session.ackedSeq == session.sentSeq }
        let sent = session.sentSeq
        #expect(isOwn(session) && isOwn(session))
        #expect(session.sentSeq == sent + 1, "one ping for reads close together")
        try await clock.waitForSleeper()
        clock.advance(by: RemoteLayerPaneSession.hangTimeout)
        try await Session.until { session.phase == .notResponding }
        #expect(!isOwn(session) && session.view.accessibilityChildren()?.count == 1)
        helper.send(.ack(.init(seq: session.sentSeq)))
        try await Session.until { isOwn(session) }
    }
}
