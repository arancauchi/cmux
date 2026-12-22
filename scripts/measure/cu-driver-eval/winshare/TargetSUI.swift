// The same controls in SwiftUI, same positions, same log.
import SwiftUI
import UniformTypeIdentifiers
let args = CommandLine.arguments
func opt(_ k: String, _ d: String) -> String { if let i = args.firstIndex(of: "--\(k)"), i + 1 < args.count { return args[i + 1] }; return d }
nonisolated(unsafe) let logFile: UnsafeMutablePointer<FILE> = fopen(opt("log", "/tmp/targetsui.log"), "a")
func log(_ e: String, _ d: [String: Any] = [:]) {
    var o = d; o["e"] = e; o["t"] = DispatchTime.now().uptimeNanoseconds
    let j = try! JSONSerialization.data(withJSONObject: o); fwrite([UInt8](j), 1, j.count, logFile); fputs("\n", logFile); fflush(logFile)
}
struct Main: View {
    @State var on = false; @State var text = ""; @State var v = 0.0; @State var sel = "One"; @State var pop = false; @State var sheet = false; @State var pressed = false
    @ViewBuilder var v0: some View {
            Button("Press") { log("button.click") }.position(x: 80, y: 30)
    }
    @ViewBuilder var v1: some View {
            Rectangle().fill(on ? .white : .black).frame(width: 160, height: 80)
                .onHover { if $0 { log("hover.enter") } }.onContinuousHover { p in if case .active = p { log("hover.move") } }
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !pressed { pressed = true; on.toggle(); log("flip.down") } else { log("flip.drag") } }.onEnded { _ in pressed = false; log("flip.up") }).simultaneousGesture(MagnifyGesture().onChanged { log("pinch", ["m": $0.magnification]) }).position(x: 100, y: 120)
    }
    @ViewBuilder var v2: some View {
            TextEditor(text: $text).frame(width: 360, height: 80).border(.gray).position(x: 420, y: 60).onChange(of: text) { log("text", ["v": text]) }
    }
    @ViewBuilder var v3: some View {
            Slider(value: $v, in: 0...100).frame(width: 160).position(x: 100, y: 200).onChange(of: v) { log("slider", ["v": v]) }
    }
    @ViewBuilder var v4: some View {
            ScrollView { VStack(alignment: .leading) { ForEach(1..<200) { Text("Row \($0)") } }.frame(maxWidth: .infinity, alignment: .leading) }.frame(width: 360, height: 180).position(x: 420, y: 210)
                .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in log("scroll", ["y": y]) }
    }
    @ViewBuilder var v5: some View {
            Rectangle().fill(.teal).frame(width: 160, height: 60).contextMenu { Button("Alpha") { log("menu.pick", ["v": "Alpha"]) }; Button("Beta") { log("menu.pick", ["v": "Beta"]) } }.position(x: 100, y: 270)
    }
    @ViewBuilder var v6: some View {
            Picker("", selection: $sel) { ForEach(["One", "Two", "Three"], id: \.self) { Text($0) } }.labelsHidden().frame(width: 160).position(x: 100, y: 330).onChange(of: sel) { log("popup.pick", ["v": sel]) }
    }
    @ViewBuilder var v7: some View {
            Button("Popover") { pop = true; log("popover.open") }.popover(isPresented: $pop) { Text("Popover content").padding() }.help("A tooltip").position(x: 320, y: 330)
    }
    @ViewBuilder var v8: some View {
            Button("Sheet") { sheet = true; log("sheet.open") }.sheet(isPresented: $sheet) { VStack { Text("Sheet"); Button("OK") { sheet = false; log("sheet.close") } }.padding(40) }.position(x: 430, y: 330)
    }
    @ViewBuilder var v9: some View {
            Rectangle().fill(.orange).frame(width: 80, height: 40).onDrag { log("drag.begin"); return NSItemProvider(object: "payload" as NSString) }.position(x: 60, y: 390)
    }
    @ViewBuilder var v10: some View {
            Rectangle().fill(.purple).frame(width: 80, height: 40).onDrop(of: [.text], isTargeted: nil) { _ in log("drop.done"); return true }.position(x: 200, y: 390)
    }
    @ViewBuilder var v11: some View {
            Button("") { log("shortcut") }.keyboardShortcut("k").opacity(0).position(x: 600, y: 330)
    }
    @ViewBuilder var a: some View { v0; v1; v2; v3; v4; v5 }
    @ViewBuilder var b: some View { v6; v7; v8; v9; v10; v11 }
    var body: some View {
        ZStack(alignment: .topLeading) { a; b
        }.frame(width: 640, height: 440)
    }
}
final class D: NSObject, NSApplicationDelegate {
    func applicationDidBecomeActive(_ n: Notification) { log("app.active") }
    func applicationDidResignActive(_ n: Notification) { log("app.inactive") }
    func applicationDidFinishLaunching(_ n: Notification) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { let w = NSApp.windows.first { $0.isVisible }!; w.setFrameOrigin(NSPoint(x: 60, y: 300)); log("ready", ["window": w.windowNumber, "pid": ProcessInfo.processInfo.processIdentifier, "titlebar": w.frame.height - 440]) } }
}
@main struct T: App { @NSApplicationDelegateAdaptor(D.self) var d; var body: some Scene { Window("TargetSUI", id: "m") { Main() }.windowResizability(.contentSize) } }
