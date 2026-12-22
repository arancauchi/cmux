// Puts a process in front (test setup only).
import AppKit
let a = NSRunningApplication(processIdentifier: pid_t(CommandLine.arguments[1])!)!; a.activate(options: [.activateAllWindows]); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
