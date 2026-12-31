// Opens the finished app the way people do, and checks that its window comes up, stays, and quits without a crash.
// It uses an empty folder, never your own days:
//
//     scripts/swift.sh scripts/check-app.swift build/Misprint.app
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
guard CommandLine.arguments.count == 2, let bundle = Bundle(path: CommandLine.arguments[1]), let id = bundle.bundleIdentifier else {
    print("Usage: swift scripts/check-app.swift <Misprint.app>")
    exit(2)
}
let started = Date.now, days = URL.temporaryDirectory.appending(path: "Misprint check \(UUID().uuidString)")

func copies() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated } }

func fail(_ reason: String) -> Never {
    print("✘ \(reason)")
    copies().forEach { $0.forceTerminate() }
    exit(1)
}

func wait<Value>(for what: String, limit: Double = 30, _ look: () -> Value?) -> Value {
    let start = Date.now
    while Date.now.timeIntervalSince(start) < limit {
        if let value = look() { print("✔ \(what)"); return value }
        RunLoop.main.run(until: .now + 0.1)
    }
    fail("\(what): not within \(Int(limit)) s")
}

func hasWindow(_ app: NSRunningApplication) -> Bool {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
    return all.contains { window in
        let bounds = (window[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
        return window[kCGWindowOwnerPID] as? pid_t == app.processIdentifier && window[kCGWindowLayer] as? Int == 0 && bounds.width >= 600
    }
}

guard copies().isEmpty else {
    print("✘ Quit the copy of Misprint that's running first.")
    exit(1)
}
let configuration = NSWorkspace.OpenConfiguration()
configuration.environment = ["INKPATH_DAYS": days.path]
NSWorkspace.shared.openApplication(at: bundle.bundleURL, configuration: configuration) { _, error in
    if let error { print("macOS says: \(error.localizedDescription)") }
}
let app = wait(for: "Misprint starts") { copies().first }
_ = wait(for: "Its window opens") { hasWindow(app) ? true : nil }
RunLoop.main.run(until: .now + 6)
guard !app.isTerminated, hasWindow(app) else { fail("Misprint or its window is gone") }
print("✔ It stays open")
app.terminate()
_ = wait(for: "Misprint quits", limit: 15) { copies().isEmpty ? true : nil }

// macOS takes a while to write them.
RunLoop.main.run(until: .now + 5)
try? FileManager.default.removeItem(at: days)
let reports = (try? FileManager.default.contentsOfDirectory(at: .libraryDirectory.appending(path: "Logs/DiagnosticReports"), includingPropertiesForKeys: [.creationDateKey])) ?? []
let crashes = reports.filter { $0.lastPathComponent.hasPrefix("Misprint-") && ((try? $0.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast) > started }
guard crashes.isEmpty else { fail("Misprint crashed: \(crashes.map(\.lastPathComponent).joined(separator: ", "))") }
print("✔ No crash")
