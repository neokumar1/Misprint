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
    /// Optional, so settings from before there were details can still be read.
    var details: Details?

    static let first = Settings(look: Look([Plate("Blue"), Plate("Hot Pink", x: 0.006, y: 0.004), Plate("Yellow", x: -0.004, y: 0.003)], picksInks: true))
}

/// What the window shows: one photo and how it's printed.
@Observable
final class Studio {
    /// A photo split into inks, together with the settings it was split for.
    struct Proof {
        var stencils: Press.Stencils, settings: Settings, shot: Shot
        var caption: Caption? { settings.details.flatMap { Caption($0, for: shot) } }
        var sheet: Sheet { Sheet(photo: stencils.aspect, format: settings.format, crop: settings.crop, hasBorder: settings.look.hasBorder, caption: caption) }
    }

    private(set) var press: Press?
    private(set) var settings: Settings
    /// What's on screen. It follows `settings` as soon as the photo is split into the new inks.
    private(set) var proof: Proof?
    private(set) var isOpening = false
    var problem: String?
    /// A short message that goes away by itself, and the file it's about.
    private(set) var notice: Notice?
    /// How many files are being made. The app waits for them before it quits.
    private var jobs = 0
    var isSaving: Bool { jobs > 0 }
    /// How many files were made, whether they were saved, copied or dragged out.
    private(set) var exports = 0
    private(set) var savedLooks: [NamedLook]
    var isChoosingFile = false
    var isChoosingPhoto = false
    var chosenPhoto: PhotosPickerItem?

    /// The ink that follows the pointer, and the one that's pointed at in the bar.
    var picked: Int?
    var pointedAt: Int?
    /// Whether someone is moving an ink right now.
    var isMoving = false
    private(set) var frame: Int?

    /// By itself, it would take everything until the next click as one step.
    @ObservationIgnored let undo = { $0.groupsByEvent = false; return $0 }(UndoManager())
    /// A small copy of the photo. It's enough to pick inks, and it knows how the photo was taken.
    @ObservationIgnored private var photo: Photo?
    @ObservationIgnored private var loaded: Press.Loaded?
    @ObservationIgnored private var before: Settings?
    @ObservationIgnored private var splitting: (task: Task<Void, Never>, recipe: [String])?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var playing: Task<Void, Never>?
    @ObservationIgnored private var hiding: Task<Void, Never>?
    /// The small copy on the GPU, for the pictures in the looks.
    @ObservationIgnored private var small: Press.Loaded?
    /// Nothing is kept without them.
    @ObservationIgnored private let defaults: UserDefaults?
    /// Where photos go instead, if this studio isn't the place for them.
    @ObservationIgnored var openElsewhere: ((@escaping @Sendable () async throws -> Photo) -> Void)?

    init(defaults: UserDefaults? = .standard, settings first: Settings = .first, press: Press? = nil) {
        self.defaults = defaults
        settings = defaults?.data(forKey: "settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? first
        savedLooks = defaults?.data(forKey: "looks").flatMap { try? JSONDecoder().decode([NamedLook].self, from: $0) } ?? []
        settings.crop = Crop()
        settings.details = settings.details?.forNextPhoto
        do { self.press = try press ?? Press() } catch { problem = error.localizedDescription }
        // So the first look at another style doesn't wait either.
        if press == nil, let press = self.press { Task.detached(priority: .utility) { press.warmUp() } }
    }

    struct Notice: Equatable { var text: String, file: URL? }

    var look: Look { settings.look }
    var details: Details { settings.details ?? Details() }
    var shot: Shot { proof?.shot ?? Shot() }
    /// Whether the photo is left as it is.
    var isPlain: Bool { look.texture == .photo }
    var isPlaying: Bool { frame != nil }
    /// Whether this is only for trying things out, so nothing is kept.
    var isSample: Bool { defaults == nil }

    // MARK: Opening

    func open(_ url: URL) {
        // Files from outside the sandbox have to be unlocked before the detached read.
        let isLocked = url.startAccessingSecurityScopedResource()
        let opened: Bool = open {
            defer { if isLocked { url.stopAccessingSecurityScopedResource() } }
            return try Photo(url)
        }
        if !opened, isLocked { url.stopAccessingSecurityScopedResource() }
    }

    func open(_ data: Data) { open { try Photo(data) } }

    /// Whatever is opened last stays, however long the others take. Returns whether the reader will run.
    @discardableResult
    func open(_ read: @escaping @Sendable () async throws -> Photo) -> Bool {
        if let openElsewhere { openElsewhere(read); return true }
        guard let press else { return false }
        opening?.cancel()
        isOpening = true
        let settings = settings
        opening = Task {
            let result = await Task.detached { () -> Result<(Photo, Press.Loaded, Press.Loaded, [Ink]?), any Error> in
                do {
                    let photo = try await read(), small = try photo.small(480)
                    let inks = settings.look.picksInks && settings.look.texture != .photo ? small.inks(count: settings.look.plates.count, on: .named(settings.look.paper)) : nil
                    return .success((small, try press.load(photo), try press.load(small), inks))
                } catch { return .failure(error) }
            }.value
            guard !Task.isCancelled else { return }
            isOpening = false
            switch result {
            case .success((let photo, let loaded, let small, let inks)):
                (self.photo, self.loaded, self.small) = (photo, loaded, small)
                undo.removeAllActions()
                self.settings.crop = Crop()
                self.settings.details = self.settings.details?.forNextPhoto
                if let inks { Self.use(inks, on: &self.settings.look.plates) }
                // The brightest ink is the most fun to drag, so it's ready to be grabbed.
                picked = isPlain ? nil : self.settings.look.plates.count - 1
                split()
            case .failure(let error): problem = error.localizedDescription
            }
        }
        return true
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
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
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
        if isPlain {
            // There's nothing to move but the photo, and nothing to play.
            picked = nil
            pointedAt = nil
            if isPlaying { stop() }
        } else if let picked, picked >= look.plates.count { self.picked = look.plates.count - 1 }
        if let pointedAt, pointedAt >= look.plates.count { self.pointedAt = nil }
        guard let shown = proof?.settings else { return }
        if let splitting {
            // It takes the newest settings when it's done. Starting over with every step of a drag would never get there.
            if splitting.recipe != Self.recipe(look) { split() }
        } else if Self.recipe(shown.look) == Self.recipe(look) { proof?.settings = settings } else { split() }
    }

    /// What a photo has to be split for: the inks and the paper, or nothing if it stays as it is.
    private static func recipe(_ look: Look) -> [String] { look.texture == .photo ? [] : look.plates.map(\.ink) + [look.paper] }

    private func save() { defaults?.set(try? JSONEncoder().encode(settings), forKey: "settings") }

    /// Splits the photo into the current inks. Until that's done, the last proof stays on screen.
    private func split() {
        guard let press, let loaded, let photo else { return }
        splitting?.task.cancel()
        let look = look
        splitting = (Task {
            let result = await Task.detached { Result { try press.split(loaded, for: look) } }.value
            guard !Task.isCancelled else { return }
            splitting = nil
            switch result {
            case .success(let stencils): proof = Proof(stencils: stencils, settings: settings, shot: photo.shot)
            case .failure(let error): problem = error.localizedDescription
            }
        }, Self.recipe(look))
    }

    // MARK: Texture and details

    /// The current look in another style.
    func look(in texture: Texture) -> Look {
        var look = look
        look.texture = texture
        // See-through inks can't be seen on a dark paper.
        if texture != .photo, Paper.named(look.paper).isDark { look.paper = "White" }
        return look
    }

    func setTexture(_ texture: Texture) {
        guard texture != look.texture else { return }
        let look = look(in: texture)
        change { $0.look = look }
        if !isPlain, picked == nil { picked = look.plates.count - 1 }
    }

    func setDetails(_ edit: (inout Details) -> Void) {
        change { settings in
            var details = settings.details ?? Details()
            edit(&details)
            settings.details = details
        }
    }

    // MARK: Inks

    /// Replaces the inks and keeps how far each one is out of place.
    private static func use(_ inks: [Ink], on plates: inout [Plate]) {
        for (index, ink) in inks.enumerated() where index < plates.count { plates[index].ink = ink.name }
    }

    func pickInksForPhoto() {
        guard let photo else { return }
        let look = look
        Task {
            let inks: [Ink] = await Task.detached { photo.inks(count: look.plates.count, on: .named(look.paper)) }.value
            // Opening another photo replaces this one, so a late wand must not rewrite the new picks.
            guard self.photo?.image === photo.image else { return }
            change { settings in
                Self.use(inks, on: &settings.look.plates)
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

    // MARK: Looks

    func use(_ look: Look) {
        change { $0.look = look }
        picked = isPlain ? nil : look.plates.count - 1
    }

    /// Saves the current look. One with the same name is replaced.
    func saveLook(named name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var look = look
        look.picksInks = false
        savedLooks.removeAll { $0.name == name }
        savedLooks.append(NamedLook(name, look))
        storeLooks()
    }

    func deleteLook(_ look: NamedLook) {
        savedLooks.removeAll { $0 == look }
        storeLooks()
    }

    private func storeLooks() { defaults?.set(try? JSONEncoder().encode(savedLooks), forKey: "looks") }

    /// The photo in another look, small.
    func preview(of look: Look) async -> CGImage? {
        guard let press, let small else { return nil }
        let settings = settings
        return await Task.detached {
            try? press.picture(press.split(small, for: look), look, on: Sheet(photo: small.aspect, format: settings.format, crop: settings.crop, hasBorder: look.hasBorder), long: 480)
        }.value
    }

    // MARK: Ways out

    func show(_ text: String, file: URL? = nil) {
        notice = Notice(text: text, file: file)
        AccessibilityNotification.Announcement(text).post()
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(file == nil ? 2 : 6))
            if !Task.isCancelled { notice = nil }
        }
    }

    /// Does something with a file in the background, and says so if it doesn't work.
    func work(_ job: @escaping () async throws -> Void) {
        jobs += 1
        Task {
            do { try await job() } catch { problem = error.localizedDescription }
            jobs -= 1
        }
    }

    /// Makes a file in the background, while the window stays usable.
    func export(_ kind: Export.Kind, long: Int? = nil) async throws -> URL? {
        guard let press, let proof else { return nil }
        jobs += 1
        defer { jobs -= 1 }
        let long = long ?? Export.long(kind, proof.settings.format)
        let file = try await Task.detached { try await Export.file(kind, press, proof.stencils, proof.settings.look, on: proof.sheet, caption: proof.caption, long: long, named: "Misprint") }.value
        exports += 1
        return file
    }

    // MARK: Playing

    func togglePlaying() {
        if isPlaying { stop() } else { play() }
    }

    private func play() {
        guard !isPlain else { return }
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
