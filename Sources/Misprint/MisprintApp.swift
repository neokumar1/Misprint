import AppKit
import MisprintPress
import SwiftUI

@main
struct MisprintApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Misprint", id: "main") {
            StudioView(studio: delegate.studio)
                .frame(minWidth: 860, minHeight: 600)
        }
        .defaultSize(width: 1240, height: 860)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { StudioCommands(studio: delegate.studio) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let studio = Studio()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Export.removeLeftovers()
        // SwiftUI only updates a menu when it's opened. Until then, ⌘Z would still be off, as it was before there was a photo.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains(.command), let menu = NSApp.mainMenu { Self.update(menu) }
            return event
        }
    }

    private static func update(_ menu: NSMenu) {
        menu.delegate?.menuNeedsUpdate?(menu)
        for item in menu.items { if let submenu = item.submenu { update(submenu) } }
    }

    /// A file that's still being made gets finished first. If that goes wrong, the app stays and says so.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard studio.isSaving else { return .terminateNow }
        Task {
            while studio.isSaving { try? await Task.sleep(for: .milliseconds(20)) }
            sender.reply(toApplicationShouldTerminate: studio.problem == nil)
        }
        return .terminateLater
    }
}
