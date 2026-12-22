// An ordinary AppKit app (no cmux code) that logs every event it really receives.
import AppKit
let env = ProcessInfo.processInfo.environment
let args = CommandLine.arguments
func opt(_ k: String, _ d: String) -> String { if let i = args.firstIndex(of: "--\(k)"), i + 1 < args.count { return args[i + 1] }; return d }
let logFile: UnsafeMutablePointer<FILE> = fopen(opt("log", "/tmp/targetkit.log"), "a")
func log(_ e: String, _ d: [String: Any] = [:]) {
    var o = d; o["e"] = e; o["t"] = DispatchTime.now().uptimeNanoseconds
    let j = try! JSONSerialization.data(withJSONObject: o); fwrite([UInt8](j), 1, j.count, logFile); fputs("\n", logFile); fflush(logFile)
}
final class Flip: NSView {
    var on = false
    override func draw(_ r: NSRect) { (on ? NSColor.white : NSColor.black).setFill(); bounds.fill() }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways], owner: self)); super.updateTrackingAreas()
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { opt("firstmouse", "1") == "1" }
    override func mouseDown(with e: NSEvent) { on.toggle(); needsDisplay = true; log("flip.down", ["clicks": e.clickCount]) }
    override func mouseDragged(with e: NSEvent) { log("flip.drag") }
    override func mouseUp(with e: NSEvent) { log("flip.up") }
    override func mouseEntered(with e: NSEvent) { log("hover.enter") }
    override func mouseMoved(with e: NSEvent) { log("hover.move") }
    override func magnify(with e: NSEvent) { log("pinch", ["m": e.magnification, "ph": e.phase.rawValue]) }
}
final class Ctx: NSView {
    override func draw(_ r: NSRect) { NSColor.systemTeal.setFill(); bounds.fill() }
    override func rightMouseDown(with e: NSEvent) { log("ctx.down"); super.rightMouseDown(with: e) }
    override func menu(for e: NSEvent) -> NSMenu? {
        let m = NSMenu(); for t in ["Alpha", "Beta", "Gamma"] { let i = m.addItem(withTitle: t, action: #selector(App.pick(_:)), keyEquivalent: ""); i.target = NSApp.delegate }
        log("menu.open"); return m
    }
}
final class Src: NSView, NSDraggingSource {
    override func draw(_ r: NSRect) { NSColor.systemOrange.setFill(); bounds.fill() }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation o: NSDragOperation) { log("drag.end", ["op": o.rawValue]) }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { log("src.down") }
    override func mouseDragged(with e: NSEvent) {
        let i = NSDraggingItem(pasteboardWriter: "payload" as NSString); i.setDraggingFrame(bounds, contents: NSImage(size: bounds.size))
        log("drag.begin"); beginDraggingSession(with: [i], event: e, source: self)
    }
}
final class Dst: NSView {
    override init(frame f: NSRect) { super.init(frame: f); registerForDraggedTypes([.string, .fileURL]) }
    required init?(coder: NSCoder) { nil }
    override func draw(_ r: NSRect) { NSColor.systemPurple.setFill(); bounds.fill() }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { log("drop.enter"); return .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool { log("drop.done"); return true }
}
final class Scroll: NSScrollView {
    override func scrollWheel(with e: NSEvent) { super.scrollWheel(with: e); log("scroll", ["dy": e.scrollingDeltaY, "ph": e.phase.rawValue, "mo": e.momentumPhase.rawValue, "y": contentView.bounds.origin.y]) }
}
final class Strip: NSView {
    var x: CGFloat = 0, link: CADisplayLink?
    override func viewDidMoveToWindow() { layer?.backgroundColor = NSColor.darkGray.cgColor; bar.backgroundColor = NSColor.systemRed.cgColor; bar.frame = CGRect(x: 0, y: 0, width: 40, height: 20); layer?.addSublayer(bar)
        if opt("animate", "0") == "1" { let l = displayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l } }
    let bar = CALayer(); var ticks = 0
    @objc func tick() { ticks += 1; CATransaction.begin(); CATransaction.setDisableActions(true); x = (x + 4).truncatingRemainder(dividingBy: 600); bar.frame.origin.x = x; CATransaction.commit(); if ticks % 60 == 0 { log("tick", ["n": ticks]) } }
}
final class Flipped: NSView { override var isFlipped: Bool { true } }
final class App: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    var w: NSWindow!, tv: NSTextView!, pop: NSPopover?
    func r(_ cx: CGFloat, _ cy: CGFloat, _ wd: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: cx - wd / 2, y: cy - h / 2, width: wd, height: h) }
    @objc func pick(_ s: NSMenuItem) { log("menu.pick", ["v": s.title]) }
    @objc func press() { log("button.click"); if opt("sound", "0") == "1" { log("sound", ["ok": NSSound(contentsOfFile: "/System/Library/Sounds/Submarine.aiff", byReference: true)?.play() ?? false]) } }
    @objc func slide(_ s: NSSlider) { log("slider", ["v": s.doubleValue]) }
    @objc func popup(_ s: NSPopUpButton) { log("popup.pick", ["v": s.titleOfSelectedItem ?? ""]) }
    @objc func shortcut() { log("shortcut") }
    @objc func popover(_ b: NSButton) { let p = NSPopover(); let v = NSViewController(); v.view = NSTextField(labelWithString: "  Popover content  "); p.contentViewController = v; p.contentSize = NSSize(width: 160, height: 60); p.behavior = .transient; p.show(relativeTo: b.bounds, of: b, preferredEdge: .maxY); pop = p; log("popover.open") }
    @objc func sheet() { let a = NSAlert(); a.messageText = "Sheet from the target"; a.addButton(withTitle: "OK"); a.beginSheetModal(for: w) { _ in log("sheet.close") }; log("sheet.open") }
    func textDidChange(_ n: Notification) { log("text", ["v": tv.string]) }
    func applicationDidBecomeActive(_ n: Notification) { log("app.active") }
    func applicationDidResignActive(_ n: Notification) { log("app.inactive") }
    func windowDidBecomeKey(_ n: Notification) { log("win.key") }
    func windowDidResignKey(_ n: Notification) { log("win.notkey") }
    func windowDidResize(_ n: Notification) { log("win.size", ["w": w.frame.width, "h": w.frame.height]) }
    func windowDidChangeOcclusionState(_ n: Notification) { log("win.occl", ["visible": w.occlusionState.contains(.visible)]) }
    func applicationDidFinishLaunching(_ n: Notification) {
        let main = NSMenu(); let ai = main.addItem(withTitle: "", action: nil, keyEquivalent: ""); let am = NSMenu(); ai.submenu = am
        am.addItem(withTitle: "Shortcut", action: #selector(shortcut), keyEquivalent: "k").target = self
        let ei = main.addItem(withTitle: "Edit", action: nil, keyEquivalent: ""); let em = NSMenu(title: "Edit"); ei.submenu = em
        em.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"); em.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"); NSApp.mainMenu = main
        let pos = opt("at", "60,300").split(separator: ",").map { Double($0)! }
        w = NSWindow(contentRect: NSRect(x: pos[0], y: pos[1], width: 640, height: 440), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = opt("title", "TargetKit"); w.delegate = self; w.isReleasedWhenClosed = false
        if opt("sharing", "") == "none" { w.sharingType = .none }
        let c = Flipped(frame: NSRect(x: 0, y: 0, width: 640, height: 440)); c.wantsLayer = true; w.contentView = c
        if opt("glass", "0") == "1" { w.isOpaque = false; w.backgroundColor = .clear; w.titlebarAppearsTransparent = true; let v = NSVisualEffectView(frame: c.bounds); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; c.addSubview(v) }
        let b = NSButton(title: "Press", target: self, action: #selector(press)); b.frame = r(80, 30, 100, 30); c.addSubview(b)
        c.addSubview(Flip(frame: r(100, 120, 160, 80)))
        let ts = NSScrollView(frame: r(420, 60, 360, 80)); tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 80)); tv.delegate = self; tv.font = .systemFont(ofSize: 15); ts.documentView = tv; ts.borderType = .bezelBorder; c.addSubview(ts)
        let s = NSSlider(value: 0, minValue: 0, maxValue: 100, target: self, action: #selector(slide(_:))); s.frame = r(100, 200, 160, 24); c.addSubview(s)
        let sc = Scroll(frame: r(420, 210, 360, 180)); sc.hasVerticalScroller = true; let l = NSTextField(wrappingLabelWithString: (1...200).map { "Row \($0)" }.joined(separator: "\n")); l.frame = NSRect(x: 0, y: 0, width: 340, height: 3400); let doc = Flipped(frame: l.frame); doc.addSubview(l); sc.documentView = doc; c.addSubview(sc)
        c.addSubview(Ctx(frame: r(100, 270, 160, 60)))
        let p = NSPopUpButton(frame: r(100, 330, 160, 28)); p.addItems(withTitles: ["One", "Two", "Three"]); p.target = self; p.action = #selector(popup(_:)); c.addSubview(p)
        let pb = NSButton(title: "Popover", target: self, action: #selector(popover(_:))); pb.frame = r(320, 330, 90, 30); pb.toolTip = "A tooltip"; c.addSubview(pb)
        let sb = NSButton(title: "Sheet", target: self, action: #selector(sheet)); sb.frame = r(430, 330, 90, 30); c.addSubview(sb)
        c.addSubview(Src(frame: r(60, 390, 80, 40))); c.addSubview(Dst(frame: r(200, 390, 80, 40)))
        let st = Strip(frame: NSRect(x: 0, y: 420, width: 640, height: 20)); st.wantsLayer = true; c.addSubview(st)
        if opt("cover", "") == "1" { w.setFrame(NSScreen.main!.visibleFrame, display: true); w.makeFirstResponder(tv) }
        w.makeKeyAndOrderFront(nil); if opt("front", "0") == "1" { NSApp.activate(ignoringOtherApps: true) }
        CATransaction.flush()
        let ctx = (c.layer?.value(forKey: "context") as? NSObject)?.value(forKey: "contextId") as? Int ?? 0
        log("ready", ["ctx": ctx, "window": w.windowNumber, "pid": ProcessInfo.processInfo.processIdentifier, "titlebar": w.frame.height - 440])
    }
}
let app = NSApplication.shared; let d = App(); app.delegate = d; app.setActivationPolicy(.regular); app.run()
