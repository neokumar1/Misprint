import AppKit
import MisprintPress
import Observation
import PhotosUI
import SwiftUI

/// Everything about a print that can be undone and is remembered for the next photo.
struct Settings: Codable, Equatable {
    var look: Look
    var format = Format.original
    var crop = Crop()

    static let first = Settings(look: Look([Plate("Blue"), Plate("Hot Pink", x: 0.006, y: 0.004), Plate("Yellow", x: -0.004, y: 0.003)], picksInks: true))
}

/// What the window shows: one photo and how it's printed.
@Observable
final class Studio {
    /// A photo split into inks, together with the settings it was split for.
    struct Proof {
        var stencils: Press.Stencils, settings: Settings
        var sheet: Sheet { Sheet(photo: stencils.aspect, format: settings.format, crop: settings.crop, hasBorder: settings.look.hasBorder) }
    }

    private(set) var press: Press?
    private(set) var settings: Settings
    /// What's on screen. It follows `settings` as soon as the photo is split into the new inks.
    private(set) var proof: Proof?
    private(set) var isOpening = false
    var problem: String?
    var isChoosingFile = false
    var isChoosingPhoto = false
    var chosenPhoto: PhotosPickerItem?

    /// The ink that follows the pointer, and the one that's pointed at in the bar.
    var picked: Int?
    var pointedAt: Int?
    /// Whether someone is moving an ink right now.
    var isMoving = false
    private(set) var frame: Int?

    @ObservationIgnored let undo = UndoManager()
    @ObservationIgnored private var photo: Photo?
    @ObservationIgnored private var loaded: Press.Loaded?
    @ObservationIgnored private var before: Settings?
    @ObservationIgnored private var splitting: Task<Void, Never>?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var playing: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = defaults.data(forKey: "settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? .first
        settings.crop = Crop()
        do { press = try Press() } catch { problem = error.localizedDescription }
    }

    var look: Look { settings.look }
    var isPlaying: Bool { frame != nil }

    // MARK: Opening

    func open(_ url: URL) {
        open {
            // Files from outside the sandbox have to be unlocked first.
            let isLocked = url.startAccessingSecurityScopedResource()
            defer { if isLocked { url.stopAccessingSecurityScopedResource() } }
            return try Photo(url)
        }
    }

    func open(_ data: Data) { open { try Photo(data) } }

    private func open(_ read: @escaping @Sendable () throws -> Photo) {
        guard let press else { return }
        opening?.cancel()
        isOpening = true
        let settings = settings
        opening = Task {
            let result = await Task.detached { () -> Result<(Photo, Press.Loaded, [Ink]?), any Error> in
                Result {
                    let photo = try read()
                    let inks = settings.look.picksInks ? photo.inks(count: settings.look.plates.count, on: .named(settings.look.paper)) : nil
                    return (photo, try press.load(photo), inks)
                }
            }.value
            guard !Task.isCancelled else { return }
            isOpening = false
            switch result {
            case .success((let photo, let loaded, let inks)):
                (self.photo, self.loaded) = (photo, loaded)
                undo.removeAllActions()
                self.settings.crop = Crop()
                if let inks { use(inks) }
                // The brightest ink is the most fun to drag, so it's ready to be grabbed.
                picked = self.settings.look.plates.count - 1
                split()
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    // MARK: Changing

    /// Changes the print in one step that can be undone.
    func change(_ edit: (inout Settings) -> Void) {
        beginChange()
        edit(&settings)
        settingsChanged()
        endChange()
    }

    /// For anything that's dragged: many small changes that are undone as one.
    func beginChange() { if before == nil { before = settings } }

    func adjust(_ edit: (inout Settings) -> Void) {
        edit(&settings)
        settingsChanged()
    }

    func endChange() {
        guard let old = before else { return }
        before = nil
        guard old != settings else { return }
        remember(old)
        save()
    }

    private func remember(_ old: Settings) {
        undo.registerUndo(withTarget: self) { studio in
            MainActor.assumeIsolated {
                let current = studio.settings
                studio.settings = old
                studio.settingsChanged()
                studio.save()
                studio.remember(current)
            }
        }
    }

    private func settingsChanged() {
        if let picked, picked >= look.plates.count { self.picked = look.plates.isEmpty ? nil : look.plates.count - 1 }
        guard let shown = proof?.settings else { return }
        if shown.look.plates.map(\.ink) == look.plates.map(\.ink), shown.look.paper == look.paper, splitting == nil { proof?.settings = settings } else { split() }
    }

    private func save() { defaults.set(try? JSONEncoder().encode(settings), forKey: "settings") }

    /// Splits the photo into the current inks. Until that's done, the last proof stays on screen.
    private func split() {
        guard let press, let loaded else { return }
        splitting?.cancel()
        let look = look
        splitting = Task {
            let result = await Task.detached { Result { try press.split(loaded, for: look) } }.value
            guard !Task.isCancelled else { return }
            splitting = nil
            switch result {
            case .success(let stencils): proof = Proof(stencils: stencils, settings: settings)
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    // MARK: Inks

    /// Replaces the inks and keeps how far each one is out of place.
    private func use(_ inks: [Ink]) {
        for (index, ink) in inks.enumerated() where index < settings.look.plates.count { settings.look.plates[index].ink = ink.name }
    }

    func pickInksForPhoto() {
        guard let photo else { return }
        let look = look
        Task {
            let inks = await Task.detached { photo.inks(count: look.plates.count, on: .named(look.paper)) }.value
            change { settings in
                for (index, ink) in inks.enumerated() where index < settings.look.plates.count { settings.look.plates[index].ink = ink.name }
                settings.look.picksInks = true
            }
        }
    }

    func setInk(_ ink: Ink, of plate: Int) {
        change { $0.look.plates[plate].ink = ink.name; $0.look.picksInks = false }
    }

    func addInk() {
        guard look.plates.count < Look.inkCount.upperBound else { return }
        let used = Set(look.plates.map(\.ink))
        let next = ["Black", "Yellow", "Hot Pink", "Blue", "Teal"].first { !used.contains($0) }!
        change { $0.look.plates.append(Plate(next)) }
        picked = look.plates.count - 1
    }

    func removeInk(_ plate: Int) {
        guard look.plates.count > Look.inkCount.lowerBound else { return }
        change { $0.look.plates.remove(at: plate); $0.look.picksInks = false }
    }

    func nudge(x: Double, y: Double) {
        guard let picked else { return }
        change { $0.look.plates[picked].move(x: x, y: y) }
    }

    func putBack() {
        guard let picked else { return }
        change { $0.look.plates[picked].x = 0; $0.look.plates[picked].y = 0 }
    }

    // MARK: Playing

    func togglePlaying() {
        if isPlaying { stop() } else { play() }
    }

    private func play() {
        frame = 0
        playing = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1) / Loop.framesPerSecond)
                if let frame, !Task.isCancelled, NSApp.occlusionState.contains(.visible) { self.frame = (frame + 1) % Loop.frameCount }
            }
        }
    }

    private func stop() {
        playing?.cancel()
        frame = nil
    }
}
