import MisprintPress
import SwiftUI

@main
struct MisprintApp: App {
    @State private var studio = Studio()

    var body: some Scene {
        Window("Misprint", id: "main") {
            StudioView(studio: studio)
                .frame(minWidth: 860, minHeight: 600)
        }
        .defaultSize(width: 1240, height: 860)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { StudioCommands(studio: studio) }
    }
}
