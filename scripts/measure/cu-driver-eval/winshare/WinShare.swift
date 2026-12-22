// WinShare: shows another app's window live in a pane and forwards input to it. Throwaway prototype.
// Driven over a Unix socket: one JSON request per line, one JSON reply per line.
import AppKit
import ScreenCaptureKit
import CoreMedia

func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
typealias J = [String: Any]
func n(_ d: J, _ k: String, _ v: Double = 0) -> Double { (d[k] as? NSNumber)?.doubleValue ?? v }
func s(_ d: J, _ k: String, _ v: String = "") -> String { d[k] as? String ?? v }
func b(_ d: J, _ k: String) -> Bool { (d[k] as? NSNumber)?.boolValue ?? false }

// MARK: windows
func windowList(_ opts: CGWindowListOption = [.optionAll]) -> [J] {
    (CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [J] ?? []).map { w in
        let r = CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary) ?? .zero
        return ["id": w[kCGWindowNumber as String] as? Int ?? 0, "pid": w[kCGWindowOwnerPID as String] as? Int ?? 0, "layer": w[kCGWindowLayer as String] as? Int ?? 0,
                "owner": w[kCGWindowOwnerName as String] as? String ?? "", "name": w[kCGWindowName as String] as? String ?? "", "x": r.minX, "y": r.minY, "w": r.width, "h": r.height,
                "on": w[kCGWindowIsOnscreen as String] as? Bool ?? false, "alpha": w[kCGWindowAlpha as String] as? Double ?? 0]
    }
}
func bounds(_ id: CGWindowID) -> CGRect? {
    guard let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [J])?.first else { return nil }
    return CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)
}

// MARK: capture
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    var stream: SCStream?; let q = DispatchQueue(label: "frames", qos: .userInteractive); let layer = CALayer()
    let lock = NSLock(); var frames = 0, idle = 0, other = 0, audio = 0, audioPeak: Float = 0, times: [UInt64] = [], last: IOSurface?, lastAt: UInt64 = 0, scale = 1.0, content = CGRect.zero, err = "", ages: [Double] = []
    var probe: (x: Double, y: Double, want: Bool)?, hitAt: UInt64 = 0, sem = DispatchSemaphore(value: 0)   // px in points of the content
    var show = true
    func reset() { lock.lock(); frames = 0; idle = 0; other = 0; audio = 0; audioPeak = 0; times = []; ages = []; lock.unlock() }
    func start(_ f: SCContentFilter, fps: Double, scale: Double?, children: Bool, audio: Bool, cursor: Bool = false) async throws {
        let c = SCStreamConfiguration(); let k = scale ?? Double(f.pointPixelScale); self.scale = k
        c.width = Int(f.contentRect.width * k); c.height = Int(f.contentRect.height * k); c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps)); c.pixelFormat = kCVPixelFormatType_32BGRA
        c.queueDepth = 4; c.showsCursor = cursor; c.capturesAudio = audio; c.ignoreShadowsSingleWindow = true; c.shouldBeOpaque = false; c.backgroundColor = .clear; c.colorSpaceName = CGColorSpace.displayP3
        if #available(macOS 14.2, *) { c.includeChildWindows = children }
        content = f.contentRect; let st = SCStream(filter: f, configuration: c, delegate: self)
        try st.addStreamOutput(self, type: .screen, sampleHandlerQueue: q); if audio { try st.addStreamOutput(self, type: .audio, sampleHandlerQueue: q) }
        try await st.startCapture(); stream = st
    }
    func stop() async { try? await stream?.stopCapture(); stream = nil }
    func stream(_ st: SCStream, didStopWithError e: Error) { lock.lock(); err = "\(e)"; lock.unlock() }
    func lum(_ sf: IOSurface, _ x: Double, _ y: Double) -> Int {
        let px = Int(x * scale), py = Int(y * scale); guard px >= 0, py >= 0, px < sf.width, py < sf.height else { return -1 }
        sf.lock(options: .readOnly, seed: nil); defer { sf.unlock(options: .readOnly, seed: nil) }
        let p = sf.baseAddress.advanced(by: py * sf.bytesPerRow + px * 4).assumingMemoryBound(to: UInt8.self); return (Int(p[0]) + Int(p[1]) + Int(p[2])) / 3
    }
    func stream(_ st: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio { lock.lock(); audio += 1; lock.unlock()
            try? sb.withAudioBufferList { l, _ in for bf in l { let c = Int(bf.mDataByteSize) / 4; if let p = bf.mData?.assumingMemoryBound(to: Float.self) { for i in 0..<c { audioPeak = max(audioPeak, abs(p[i])) } } } }; return }
        let t = now(); let a = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        let status = SCFrameStatus(rawValue: a?[.status] as? Int ?? -1)
        guard status == .complete, let pb = sb.imageBuffer, let raw = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else { lock.lock(); if status == .idle { idle += 1 } else { other += 1 }; lock.unlock(); return }
        let sf = unsafeBitCast(raw, to: IOSurface.self)
        if show { CATransaction.begin(); CATransaction.setDisableActions(true); layer.contents = sf; CATransaction.commit(); CATransaction.flush() }
        lock.lock(); frames += 1; times.append(t); last = sf; lastAt = t
        if let d = a?[.displayTime] as? UInt64 { var tb = mach_timebase_info(); mach_timebase_info(&tb); ages.append((Double(t) - Double(d) * Double(tb.numer) / Double(tb.denom)) / 1e6) }
        let pr = probe; lock.unlock()
        if let pr { let l = lum(sf, pr.x, pr.y); if l >= 0, (l > 128) == pr.want { lock.lock(); probe = nil; hitAt = t; lock.unlock(); sem.signal() } }
    }
    func stats() -> J {
        lock.lock(); defer { lock.unlock() }; let g = zip(times.dropFirst(), times).map { Double($0 - $1) / 1e6 }.sorted(); func p(_ q: Double) -> Double { g.isEmpty ? -1 : g[min(g.count - 1, Int(Double(g.count) * q))] }
        let ag = ages.sorted(); let span = times.count > 1 ? Double(times.last! - times.first!) / 1e9 : 0
        return ["frames": frames, "idle": idle, "other": other, "fps": span > 0 ? Double(times.count - 1) / span : 0, "gap50": p(0.5), "gap95": p(0.95), "gapmax": g.last ?? -1, "over25ms": g.filter { $0 > 25 }.count, "age50": ag.isEmpty ? -1 : ag[ag.count / 2],
                "sinceLastMs": lastAt == 0 ? -1 : Double(now() - lastAt) / 1e6, "px": last.map { [$0.width, $0.height] } ?? [], "scale": scale, "content": [content.width, content.height], "err": err, "audio": audio, "audioPeak": audioPeak]
    }
    func png(_ path: String) -> Bool { lock.lock(); let sf = last; lock.unlock(); guard let sf else { return false }
        let ci = CIImage(ioSurface: unsafeBitCast(sf, to: IOSurfaceRef.self)); let r = NSBitmapImageRep(ciImage: ci); return (try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil }
}

// MARK: input
let F_CLICK: UInt32 = 1, F_SUBTYPE: UInt32 = 7, F_PID: UInt32 = 40, F_WIN: UInt32 = 51, F_GROUP: UInt32 = 58, F_UNDER: UInt32 = 91, F_CAN: UInt32 = 92
extension CGEvent { func set(_ f: UInt32, _ v: Int64) { setIntegerValueField(CGEventField(rawValue: f)!, value: v) } ; func setD(_ f: UInt32, _ v: Double) { setDoubleValueField(CGEventField(rawValue: f)!, value: v) } }
final class Injector {
    var pid: pid_t, win: CGWindowID, m: String; let src = CGEventSource(stateID: .privateState); var group: Int64 = 1
    init(_ pid: pid_t, _ win: CGWindowID, _ m: String) { self.pid = pid; self.win = win; self.m = m }
    // m: plain | under | addr | stamped | sl | hid
    func send(_ e: CGEvent, _ g: CGPoint?) {
        if m == "hid" { e.post(tap: .cghidEventTap); return }
        if m != "plain" { e.set(F_UNDER, Int64(win)); e.set(F_CAN, Int64(win)) }
        if m == "addr" || m == "stamped" || m == "sl" { e.set(F_WIN, Int64(win)); if let g, let bd = bounds(win) { ws_set_window_location(e, CGPoint(x: g.x - bd.minX, y: g.y - bd.minY)) } }
        if m == "stamped" || m == "sl" { e.set(F_PID, Int64(pid)); if g != nil { e.set(F_SUBTYPE, 3); e.set(F_GROUP, group) } }
        if m == "sl" { _ = ws_sl_post(pid, e) } else { e.postToPid(pid) }
    }
    func global(_ p: CGPoint) -> CGPoint { let bd = bounds(win) ?? .zero; return CGPoint(x: bd.minX + p.x, y: bd.minY + p.y) }
    func mouse(_ t: CGEventType, _ local: CGPoint, _ btn: CGMouseButton = .left, clicks: Int64 = 1, flags: CGEventFlags = []) {
        let g = global(local); guard let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: g, mouseButton: btn) else { return }
        e.flags = flags; if t != .mouseMoved { e.set(F_CLICK, clicks) }; send(e, g)
    }
    func click(_ p: CGPoint, right: Bool = false, count: Int = 1) {
        group += 1; mouse(.mouseMoved, p); for i in 1...count { mouse(right ? .rightMouseDown : .leftMouseDown, p, right ? .right : .left, clicks: Int64(i)); usleep(15000); mouse(right ? .rightMouseUp : .leftMouseUp, p, right ? .right : .left, clicks: Int64(i)); usleep(30000) }
    }
    func drag(_ a: CGPoint, _ z: CGPoint, steps: Int = 20) {
        group += 1; mouse(.mouseMoved, a); mouse(.leftMouseDown, a); usleep(15000)
        for i in 1...steps { let k = CGFloat(i) / CGFloat(steps); mouse(.leftMouseDragged, CGPoint(x: a.x + (z.x - a.x) * k, y: a.y + (z.y - a.y) * k)); usleep(8000) }
        usleep(150000); mouse(.leftMouseUp, z)
    }
    func scrollEvent(_ p: CGPoint, _ dy: Double, phase: Int64, momentum: Int64) {
        let g = global(p); guard let e = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: 0, wheel3: 0) else { return }
        e.location = g; e.set(88, 1); e.set(99, phase); e.set(123, momentum); send(e, g)
    }
    func swipe(_ p: CGPoint) { mouse(.mouseMoved, p); scrollEvent(p, 0, phase: 1, momentum: 0); for _ in 0..<15 { scrollEvent(p, -12, phase: 2, momentum: 0); usleep(8000) }; scrollEvent(p, 0, phase: 4, momentum: 0)
        scrollEvent(p, -12, phase: 0, momentum: 1); var v = -11.0; while v < -0.6 { scrollEvent(p, v, phase: 0, momentum: 2); v *= 0.93; usleep(8000) }; scrollEvent(p, 0, phase: 0, momentum: 3) }
    func wheel(_ p: CGPoint, lines: Int32) { mouse(.mouseMoved, p); let g = global(p); if let e = CGEvent(scrollWheelEvent2Source: src, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) { e.location = g; send(e, g) } }
    func pinch(_ p: CGPoint) { mouse(.mouseMoved, p); let g = global(p); for (ph, v) in [(1, 0.0)] + Array(repeating: (2, 0.05), count: 10) + [(4, 0.0)] { guard let e = CGEvent(source: src) else { return }
        e.type = CGEventType(rawValue: 29)!; e.location = g; e.set(110, 8); e.setD(113, v); e.set(132, Int64(ph)); send(e, g); usleep(8000) } }
    func key(_ code: CGKeyCode, flags: CGEventFlags = [], text: String? = nil) {
        for d in [true, false] { guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: d) else { return }; e.flags = flags
            if let text { let u = Array(text.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }; send(e, nil); usleep(6000) }
    }
}
func prime(_ w: CGWindowID, _ on: Bool) -> Bool { on ? (ws_focus_record(w, 0x0D, 1) && ws_focus_record(w, 0x01, 0) && ws_focus_record(w, 0x02, 0)) : ws_focus_record(w, 0x0D, 2) }

// MARK: accessibility
func axWindow(_ pid: pid_t, _ win: CGWindowID) -> AXUIElement? {
    let a = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(a, 1); var v: CFTypeRef?
    AXUIElementCopyAttributeValue(a, kAXWindowsAttribute as CFString, &v); for w in v as? [AXUIElement] ?? [] { var id: CGWindowID = 0; if ws_ax_window(w, &id) == 0, id == win { return w } }; return nil
}
func axAttr(_ e: AXUIElement, _ k: String) -> String { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v.map { "\($0)" } ?? "" }
func axHit(_ pid: pid_t, _ win: CGWindowID, _ local: CGPoint) -> AXUIElement? { guard let bd = bounds(win) else { return nil }; var e: AXUIElement?; AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(pid), Float(bd.minX + local.x), Float(bd.minY + local.y), &e); return e }

// MARK: what the person would notice
final class Watch {
    var run = false, t: Thread?, front0 = 0, frontChanges: [String] = [], cursor0 = CGPoint.zero, moved = 0.0, samples = 0, raised = 0, target = 0, cover = 0, done = DispatchSemaphore(value: 0)
    func start(target: Int, cover: Int) { self.target = target; self.cover = cover; frontChanges = []; moved = 0; samples = 0; raised = 0; cursor0 = CGEvent(source: nil)!.location; front0 = front(); run = true
        t = Thread { [self] in while run { let f = front(); if f != front0 { frontChanges.append("\(f)"); front0 = f }; let c = CGEvent(source: nil)!.location; moved = max(moved, hypot(c.x - cursor0.x, c.y - cursor0.y))
            let o = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [J] ?? []).compactMap { $0[kCGWindowNumber as String] as? Int }; if let a = o.firstIndex(of: target), let z = o.firstIndex(of: cover), a < z { raised += 1 }; samples += 1; usleep(3000) }; done.signal() }; t!.start() }
    func front() -> Int { var p: pid_t = 0; let a = AXUIElementCreateSystemWide(); var v: CFTypeRef?; if AXUIElementCopyAttributeValue(a, kAXFocusedApplicationAttribute as CFString, &v) == .success, let v { AXUIElementGetPid(v as! AXUIElement, &p) }; return Int(p) }
    func stop() -> J { run = false; done.wait(); return ["frontChanges": Array(frontChanges.prefix(6)), "cursorMoved": moved, "raisedSamples": raised, "samples": samples] }
}

// MARK: the pane, which catches every gesture and translates it
final class Pane: NSView, NSTextInputClient {
    var inj: Injector?, forward = false, size = CGSize(width: 1, height: 1), marked = "", sent: [J] = [], nudge = false, link: CADisplayLink?, prim = false
    override var acceptsFirstResponder: Bool { true }; override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    func p(_ e: NSEvent) -> CGPoint { let q = convert(e.locationInWindow, from: nil); return CGPoint(x: q.x * size.width / bounds.width, y: q.y * size.height / bounds.height) }
    func note(_ k: String) { sent.append(["k": k, "t": now()]) }
    override func updateTrackingAreas() { trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways], owner: self)); super.updateTrackingAreas() }
    override func mouseDown(with e: NSEvent) { guard forward, let i = inj else { return }; note("down"); window?.makeFirstResponder(self); i.group += 1; if prim { _ = prime(i.win, true) }; i.mouse(.leftMouseDown, p(e), clicks: Int64(e.clickCount)) }
    override func mouseUp(with e: NSEvent) { guard forward else { return }; inj?.mouse(.leftMouseUp, p(e), clicks: Int64(e.clickCount)) }
    override func mouseDragged(with e: NSEvent) { guard forward else { return }; inj?.mouse(.leftMouseDragged, p(e)) }
    override func rightMouseDown(with e: NSEvent) { guard forward else { return }; inj?.mouse(.rightMouseDown, p(e), .right) }
    override func rightMouseUp(with e: NSEvent) { guard forward else { return }; inj?.mouse(.rightMouseUp, p(e), .right) }
    override func mouseMoved(with e: NSEvent) { guard forward else { return }; inj?.mouse(.mouseMoved, p(e)) }
    override func scrollWheel(with e: NSEvent) { guard forward, let c = e.cgEvent else { return }; inj?.scrollEvent(p(e), c.getDoubleValueField(.scrollWheelEventPointDeltaAxis1), phase: c.getIntegerValueField(CGEventField(rawValue: 99)!), momentum: c.getIntegerValueField(CGEventField(rawValue: 123)!)) }
    override func keyDown(with e: NSEvent) { guard forward else { return }; note("key"); interpretKeyEvents([e]) }   // cmux's own input method, then committed text goes over
    override func performKeyEquivalent(with e: NSEvent) -> Bool { guard forward, e.type == .keyDown, e.modifierFlags.contains(.command) else { return false }; inj?.key(e.keyCode, flags: .maskCommand); return true }
    func insertText(_ s: Any, replacementRange: NSRange) { marked = ""; let t = (s as? String) ?? (s as! NSAttributedString).string; inj?.key(0, text: t) }
    override func doCommand(by sel: Selector) { let m: [String: CGKeyCode] = ["insertNewline:": 36, "deleteBackward:": 51, "moveLeft:": 123, "moveRight:": 124, "moveUp:": 126, "moveDown:": 125, "insertTab:": 48, "cancelOperation:": 53]; if let c = m[NSStringFromSelector(sel)] { inj?.key(c) } }
    func setMarkedText(_ s: Any, selectedRange: NSRange, replacementRange: NSRange) { marked = (s as? String) ?? (s as! NSAttributedString).string }
    func unmarkText() { marked = "" }; func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }; func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count) }
    func hasMarkedText() -> Bool { !marked.isEmpty }; func attributedSubstring(forProposedRange r: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }; func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func firstRect(forCharacterRange r: NSRange, actualRange: NSRangePointer?) -> NSRect { window!.convertToScreen(convert(bounds, to: nil)) }; func characterIndex(for p: NSPoint) -> Int { 0 }
    func setNudge(_ on: Bool, _ l: CALayer?) { link?.invalidate(); link = nil; hosted = l; if on { link = displayLink(target: self, selector: #selector(step)); link!.add(to: .main, forMode: .common) } }
    var hosted: CALayer?, flip = false; @objc func step() { flip.toggle(); CATransaction.begin(); CATransaction.setDisableActions(true); hosted?.opacity = flip ? 1 : 0.9999; CATransaction.commit() }
}

// MARK: commands
final class Host: NSObject, @unchecked Sendable {
    var w: NSWindow!, pane: Pane!; let cap = Capture(), glass = Capture(), watch = Watch(); var layerHost: CALayer?
    @MainActor func launch() {
        w = NSWindow(contentRect: NSRect(x: 900, y: 420, width: 720, height: 560), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false); w.title = "Host (stand-in for cmux)"; w.isReleasedWhenClosed = false
        let c = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 560)); c.wantsLayer = true; c.layer!.backgroundColor = NSColor(white: 0.13, alpha: 1).cgColor; w.contentView = c
        let t = NSTextField(labelWithString: "  tab: another app's window, live   "); t.frame = NSRect(x: 20, y: 530, width: 400, height: 20); t.textColor = .white; c.addSubview(t)
        pane = Pane(frame: NSRect(x: 40, y: 20, width: 640, height: 472)); pane.wantsLayer = true; cap.layer.frame = pane.bounds; cap.layer.contentsGravity = .resize; pane.layer!.addSublayer(cap.layer); c.addSubview(pane); glass.show = false
        w.orderBack(nil); Thread.detachNewThread { self.serve() }
    }
    func content() async throws -> SCShareableContent { try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) }
    func onMain<T>(_ f: @escaping () -> T) -> T { Thread.isMainThread ? f() : DispatchQueue.main.sync(execute: f) }
    func pct(_ a: [Double]) -> J { let g = a.sorted(); func p(_ q: Double) -> Double { g.isEmpty ? -1 : g[min(g.count - 1, Int(Double(g.count) * q))] }; return ["n": g.count, "p50": p(0.5), "p95": p(0.95), "min": g.first ?? -1, "max": g.last ?? -1] }
    func handle(_ d: J) async throws -> J {
        let pid = pid_t(n(d, "pid")), win = CGWindowID(n(d, "window")), at = CGPoint(x: n(d, "x"), y: n(d, "y")), to = CGPoint(x: n(d, "x2"), y: n(d, "y2"))
        switch s(d, "cmd") {
        case "perm": return ["screen": CGPreflightScreenCaptureAccess(), "ax": AXIsProcessTrusted(), "post": CGPreflightPostEventAccess()]
        case "windows": let on = b(d, "onscreen"); return ["windows": windowList(on ? [.optionOnScreenOnly] : [.optionAll]).filter { pid == 0 || $0["pid"] as! Int == Int(pid) }]
        case "attach":
            await cap.stop(); cap.err = ""; cap.last = nil; cap.lastAt = 0; let c = try await content(); let mode = s(d, "mode", "window"); let f: SCContentFilter
            guard let sw = c.windows.first(where: { $0.windowID == win }) else { return ["error": "SCShareableContent does not list window \(win)", "listed": c.windows.filter { $0.owningApplication?.processID == pid }.map { "\($0.windowID)" }] }
            if mode == "app" { let disp = c.displays.first { $0.frame.intersects(sw.frame) } ?? c.displays[0]; f = SCContentFilter(display: disp, including: [sw.owningApplication!], exceptingWindows: []) } else { f = SCContentFilter(desktopIndependentWindow: sw) }
            try await cap.start(f, fps: n(d, "fps", 60), scale: d["scale"] == nil ? nil : n(d, "scale"), children: b(d, "children"), audio: b(d, "audio")); cap.reset()
            onMain { self.pane.size = f.contentRect.size; self.pane.inj = Injector(pid, win, s(d, "m", "stamped")); self.cap.layer.isHidden = false; self.layerHost?.removeFromSuperlayer(); self.layerHost = nil }
            return ["pointPixelScale": f.pointPixelScale, "rect": [f.contentRect.width, f.contentRect.height]]
        case "detach": await cap.stop(); return [:]
        case "layer": await cap.stop(); let id = Int(n(d, "ctx")); return onMain { guard let C = NSClassFromString("CALayerHost") as? CALayer.Type else { return ["error": "no CALayerHost"] }; let l = C.init(); l.setValue(id, forKey: "contextId"); l.anchorPoint = .zero; l.position = .zero; l.isGeometryFlipped = false
            self.cap.layer.isHidden = true; self.layerHost?.removeFromSuperlayer(); self.pane.layer!.addSublayer(l); self.layerHost = l; self.pane.setNudge(true, l); return ["ok": true] }
        case "unlayer": return onMain { self.pane.setNudge(false, nil); self.layerHost?.removeFromSuperlayer(); self.layerHost = nil; return [:] }
        case "glass": await glass.stop(); if b(d, "off") { return [:] }; let c = try await content(); let id = CGDirectDisplayID(n(d, "display")); guard let disp = c.displays.first(where: { id == 0 || $0.displayID == id }) else { return ["error": "no display"] }; try await glass.start(SCContentFilter(display: disp, excludingWindows: []), fps: n(d, "fps", 120), scale: 1, children: false, audio: false); return ["display": disp.displayID]
        case "alert": var seen: [J] = []   // macOS's own notices: read them, and press the named button as the person would
            for w in windowList([.optionOnScreenOnly]) where ["UserNotificationCenter", "universalAccessAuthWarn", "CoreServicesUIAgent", "SecurityAgent", "ControlCenter", "NotificationCenter"].contains(w["owner"] as! String) && (w["layer"] as! Int) != 25 {
                let app = AXUIElementCreateApplication(pid_t(w["pid"] as! Int)); var texts: [String] = [], pressed = ""; func walk(_ e: AXUIElement, _ depth: Int) { if depth > 9 { return }; let role = axAttr(e, kAXRoleAttribute), title = axAttr(e, kAXTitleAttribute); if role == "AXStaticText" { texts.append(axAttr(e, kAXValueAttribute)) }; if role == "AXButton" { texts.append("[" + title + "]"); if title == s(d, "press"), pressed.isEmpty { AXUIElementPerformAction(e, kAXPressAction as CFString); pressed = title } }
                    var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v); for c in v as? [AXUIElement] ?? [] { walk(c, depth + 1) } }; walk(app, 0); seen.append(["owner": w["owner"]!, "texts": texts, "pressed": pressed]) }; return ["alerts": seen]
        case "reconf": let t = now(); let c = SCStreamConfiguration(); let bd = bounds(win) ?? .zero; c.width = Int(bd.width * cap.scale); c.height = Int(bd.height * cap.scale); c.minimumFrameInterval = CMTime(value: 1, timescale: 60); c.pixelFormat = kCVPixelFormatType_32BGRA; c.ignoreShadowsSingleWindow = true; c.showsCursor = false; c.queueDepth = 4
            try await cap.stream?.updateConfiguration(c); let call = Double(now() - t) / 1e6; for _ in 0..<200 { cap.lock.lock(); let w = cap.last?.width ?? 0, a = cap.lastAt; cap.lock.unlock(); if w == c.width && a > t { return ["callMs": call, "frameMs": Double(a - t) / 1e6, "px": [c.width, c.height]] }; usleep(5000) }; return ["callMs": call, "error": "no frame at the new size", "stats": cap.stats()]
        case "mode": let id = CGMainDisplayID(); let ms = (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode] ?? []); if let m = ms.first(where: { $0.width == Int(n(d, "w")) && $0.height == Int(n(d, "h")) }) { let r = CGDisplaySetDisplayMode(id, m, nil); return ["r": r.rawValue, "hz": m.refreshRate] }; return ["error": "no mode", "modes": ms.map { "\($0.width)x\($0.height)@\($0.refreshRate)" }]
        case "stats": usleep(1000); return s(d, "of") == "glass" ? glass.stats() : cap.stats()
        case "reset": cap.reset(); glass.reset(); return [:]
        case "snap": return ["ok": (s(d, "of") == "glass" ? glass : cap).png(s(d, "path"))]
        case "front": let r = AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, true as CFTypeRef); usleep(200000); return ["err": r.rawValue, "front": watch.front()]
        case "prime": return ["ok": prime(win, b(d, "on"))]
        case "input": let i = Injector(pid, win, s(d, "m", "stamped")); let pr = b(d, "primed"); if pr { _ = prime(win, true); usleep(60000) }; let t = now(); let fl = CGEventFlags(rawValue: UInt64(n(d, "flags")))
            switch s(d, "kind") { case "click": i.click(at, count: Int(n(d, "count", 1))); case "rclick": i.click(at, right: true); case "drag": i.drag(at, to); case "swipe": i.swipe(at); case "wheel": i.wheel(at, lines: Int32(n(d, "lines", -5))); case "pinch": i.pinch(at)
            case "hover": i.mouse(.mouseMoved, CGPoint(x: at.x - 6, y: at.y)); usleep(20000); i.mouse(.mouseMoved, at); case "key": i.key(CGKeyCode(n(d, "code")), flags: fl, text: d["text"] as? String); case "type": for ch in s(d, "text") { i.key(0, text: String(ch)) }; default: return ["error": "kind"] }
            if pr { usleep(150000); if !b(d, "keepPrimed") { _ = prime(win, false) } }; return ["t": t]
        case "watch": if b(d, "on") { watch.start(target: Int(win), cover: Int(n(d, "cover"))); return [:] }; return watch.stop()
        case "latency": // toggle a black/white area by a click; time to the pane's frame, and to a display stream's frame ("glass")
            let i = Injector(pid, win, s(d, "m", "stamped")); var pane: [Double] = [], gl: [Double] = [], posts: [UInt64] = [], miss = 0; let useP = b(d, "pane"), useG = b(d, "glass"); let g = CGPoint(x: n(d, "gx"), y: n(d, "gy")); if b(d, "primed") { _ = prime(win, true); usleep(60000) }
            for _ in 0..<Int(n(d, "n", 50)) { let ref = useP ? cap : glass; ref.lock.lock(); let sf = ref.last; ref.lock.unlock(); guard let sf else { return ["error": "no frame"] }
                let q = useP ? at : g; let want = !(ref.lum(sf, q.x, q.y) > 128); if useP { cap.lock.lock(); cap.probe = (at.x, at.y, want); cap.lock.unlock() }; if useG { glass.lock.lock(); glass.probe = (g.x, g.y, want); glass.lock.unlock() }
                let t = now(); posts.append(t); i.group += 1; i.mouse(.leftMouseDown, at); var ok = true
                if useP { if cap.sem.wait(timeout: .now() + 0.6) == .success { pane.append(Double(cap.hitAt - t) / 1e6) } else { ok = false; cap.lock.lock(); cap.probe = nil; cap.lock.unlock() } }
                if useG { if glass.sem.wait(timeout: .now() + 0.6) == .success { gl.append(Double(glass.hitAt - t) / 1e6) } else { ok = false; glass.lock.lock(); glass.probe = nil; glass.lock.unlock() } }
                if !ok { miss += 1 }; i.mouse(.leftMouseUp, at); usleep(UInt32(90000 + Int.random(in: 0...40000))) }
            if b(d, "primed") { _ = prime(win, false) }; return ["pane": pct(pane), "glass": pct(gl), "miss": miss, "posts": posts]
        case "ax": guard let e = axWindow(pid, win) else { return ["error": "no AX window"] }; let t = now(); var r: AXError = .success
            switch s(d, "op") { case "size": var z = CGSize(width: to.x, height: to.y); r = AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &z)!)
            case "move": var z = to; r = AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &z)!); case "minimize": r = AXUIElementSetAttributeValue(e, kAXMinimizedAttribute as CFString, b(d, "on") as CFTypeRef)
            case "hide": r = AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), kAXHiddenAttribute as CFString, b(d, "on") as CFTypeRef); case "fullscreen": r = AXUIElementSetAttributeValue(e, "AXFullScreen" as CFString, b(d, "on") as CFTypeRef)
            case "press", "menu", "focus", "settext": guard let h = axHit(pid, win, at) else { return ["error": "no element"] }; let role = axAttr(h, kAXRoleAttribute)
                switch s(d, "op") { case "press": r = AXUIElementPerformAction(h, kAXPressAction as CFString); case "menu": r = AXUIElementPerformAction(h, kAXShowMenuAction as CFString); case "focus": r = AXUIElementSetAttributeValue(h, kAXFocusedAttribute as CFString, true as CFTypeRef); default: r = AXUIElementSetAttributeValue(h, kAXSelectedTextAttribute as CFString, s(d, "text") as CFTypeRef) }
                return ["role": role, "err": r.rawValue, "ms": Double(now() - t) / 1e6]
            default: return ["error": "op"] }
            let ms = Double(now() - t) / 1e6; usleep(300000); let bd = bounds(win) ?? .zero; return ["err": r.rawValue, "ms": ms, "bounds": [bd.minX, bd.minY, bd.width, bd.height]]
        case "vdisplay": return onMain { if b(d, "off") { ws_drop_vdisplay(); return [:] }; let id = ws_make_vdisplay(UInt32(n(d, "w", 1600)), UInt32(n(d, "h", 1000)), n(d, "hz", 60), b(d, "hidpi") ? 1 : 0); RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5)); let r = CGDisplayBounds(id); return ["id": id, "bounds": [r.minX, r.minY, r.width, r.height]] }
        case "forward": return onMain { self.pane.forward = b(d, "on"); self.pane.prim = b(d, "primed"); self.pane.inj?.m = s(d, "m", "stamped"); if b(d, "front") { NSApp.activate(ignoringOtherApps: true); self.w.makeKeyAndOrderFront(nil); self.w.makeFirstResponder(self.pane) } else if b(d, "back") { self.w.orderBack(nil) }; if b(d, "clear") { self.pane.sent = [] }; let r = self.w.convertToScreen(self.pane.convert(self.pane.bounds, to: nil)); let H = NSScreen.screens[0].frame.height; return ["pane": [r.minX, H - r.maxY, r.width, r.height], "sent": self.pane.sent, "win": self.w.windowNumber, "key": self.w.isKeyWindow] }
        case "displays": return onMain { ["screens": NSScreen.screens.map { ["frame": [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height], "scale": $0.backingScaleFactor, "hz": $0.maximumFramesPerSecond] }] }
        case "quit": exit(0)
        default: return ["error": "unknown cmd"] }
    }
    func serve() {
        let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/winshare.sock"; unlink(path); let fd = socket(AF_UNIX, SOCK_STREAM, 0); var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutablePointer(to: &a.sun_path) { p in path.withCString { strcpy(UnsafeMutableRawPointer(p).assumingMemoryBound(to: CChar.self), $0) } }
        _ = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }; chmod(path, 0o600); listen(fd, 4)
        while true { let c = accept(fd, nil, nil); if c < 0 { continue }; let f = FileHandle(fileDescriptor: c, closeOnDealloc: true); var buf = Data()
            while true { let x = f.availableData; if x.isEmpty { break }; buf.append(x); while let i = buf.firstIndex(of: 10) { let line = buf[buf.startIndex..<i]; buf.removeSubrange(buf.startIndex...i)
                let d = (try? JSONSerialization.jsonObject(with: line)) as? J ?? [:]; let done = DispatchSemaphore(value: 0); var r: J = [:]
                Task { do { r = try await self.handle(d) } catch { r = ["error": "\(error)"] }; done.signal() }; done.wait()
                f.write((try! JSONSerialization.data(withJSONObject: r)) + Data([10])) } } }
    }
}
final class Boot: NSObject, NSApplicationDelegate { let h = Host(); func applicationDidFinishLaunching(_ n: Notification) { h.launch() } }
let app = NSApplication.shared; let boot = Boot(); app.delegate = boot; app.setActivationPolicy(.regular); app.run()
