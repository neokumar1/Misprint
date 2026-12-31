import AppKit
import MisprintPress
import SwiftUI

@main
struct MisprintApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Misprint", id: "main") {
            StudioView(tour: delegate.tour)
                .frame(minWidth: 860, minHeight: 600)
        }
        .defaultSize(width: 1240, height: 860)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { StudioCommands(studio: delegate.tour.studio, tour: delegate.tour) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let tour = Tour(Studio())

    func applicationDidFinishLaunching(_ notification: Notification) {
        Export.removeLeftovers()
        InstallerCleanup.askToInstall()
        // Newcomers are asked once they've been shown around.
        if !tour.isNew { Task { await InstallerCleanup.offer() } }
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
        let studios = [tour.own, tour.sample].compactMap(\.self)
        guard studios.contains(where: \.isSaving) else { return .terminateNow }
        Task {
            while studios.contains(where: \.isSaving) { try? await Task.sleep(for: .milliseconds(20)) }
            sender.reply(toApplicationShouldTerminate: studios.allSatisfy { $0.problem == nil })
        }
        return .terminateLater
    }
}
