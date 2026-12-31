import AppKit
import MisprintPress
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension Studio {
    // MARK: Ways in

    /// Whatever was dropped: a file, or a picture dragged out of a browser or Photos.
    func open(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                Task { @MainActor in
                    if let url { self.open(url) }
                    else { self.problem = (error ?? Photo.Problem.unreadable).localizedDescription }
                }
            }
        } else {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
                Task { @MainActor in
                    if let data { self.open(data) }
                    else { self.problem = (error ?? Photo.Problem.unreadable).localizedDescription }
                }
            }
        }
        return true
    }

    func open(_ item: PhotosPickerItem) {
        chosenPhoto = nil
        open {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw NotHandedOver() }
            return try Photo(data)
        }
    }

    private struct NotHandedOver: LocalizedError {
        var errorDescription: String? { "Photos didn't hand over this photo. If it's in iCloud, check your internet connection and try again." }
    }

    func paste() {
        let board = NSPasteboard.general
        if let url = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]])?.first as? URL {
            open(url)
        } else if let data = [NSPasteboard.PasteboardType("public.heic"), .init("public.jpeg"), .png, .tiff].lazy.compactMap({ board.data(forType: $0) }).first {
            // The first two are the ones that may still say how the photo was taken.
            open(data)
        }
    }

    // MARK: Ways out

    func copy(to pasteboard: NSPasteboard = .general) {
        guard proof != nil else { return }
        work { [self] in
            guard let file = try await export(.picture) else { return }
            let data: Data = try await Task.detached { () -> Data in
                let data = try Data(contentsOf: file)
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                return data
            }.value
            pasteboard.clearContents()
            pasteboard.setData(data, forType: .png)
            show("Copied")
        }
    }

    func save(_ kind: Export.Kind, long: Int? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [kind.type]
        panel.nameFieldStringValue = "Misprint"
        guard panel.runModal() == .OK, let place = panel.url else { return }
        save(kind, long: long, to: place)
    }

    func save(_ kind: Export.Kind, long: Int? = nil, to place: URL) {
        work { [self] in
            guard let file = try await export(kind, long: long) else { return }
            try await Task.detached { () -> Void in try Self.move(file, to: place) }.value
            show("Saved", file: place)
        }
    }

    /// The old file is only gone once the new one is complete, on any disk.
    nonisolated static func move(_ file: URL, to place: URL) throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try Data(contentsOf: file, options: .mappedIfSafe).write(to: place, options: .atomic)
    }

    /// The print as a file for another app. It's only made once it's dropped there. The other app may read it later, so leftovers stay for a day.
    func dragged() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = "Misprint"
        provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { done in
            Task { @MainActor in
                do { done(try await self.export(.picture), false, nil) } catch { done(nil, false, error) }
            }
            return nil
        }
        return provider
    }

    // MARK: On the print

    func touch(_ touch: Touch) -> Bool {
        switch touch {
        case .begin:
            beginChange()
            isMoving = true
        case .drag(let x, let y):
            if let picked {
                adjust { $0.look.plates[picked].move(x: x, y: y) }
            } else {
                movePhoto(x: x, y: y)
            }
        case .zoom(let change):
            adjust { $0.crop.zoom = min(max($0.crop.zoom * (1 + change), Crop.zooms.lowerBound), Crop.zooms.upperBound) }
        case .end:
            isMoving = false
            endChange()
        case .doubleClick:
            if picked != nil { putBack() } else { change { $0.crop = Crop() } }
        case .key(let special, let characters, let isLarge):
            return press(special, characters, isLarge)
        }
        return true
    }

    /// The photo follows the pointer, so what's visible moves the other way. It starts from the newest settings, because the screen can be a few steps behind.
    private func movePhoto(x: Double, y: Double) {
        guard var newest = proof else { return }
        newest.settings = settings
        let sheet = newest.sheet
        adjust {
            $0.crop.x = sheet.photo.midX - x / sheet.art.width * sheet.photo.width
            $0.crop.y = sheet.photo.midY - y / sheet.art.height * sheet.photo.height
        }
    }

    private func press(_ special: NSEvent.SpecialKey?, _ characters: String, _ isLarge: Bool) -> Bool {
        /// Arrows move what the pointer would move: the picked ink, or else the photo.
        func step(_ x: Double, _ y: Double) {
            let size = isLarge ? 0.01 : 0.001
            guard picked == nil else { return nudge(x: x * size, y: y * size) }
            beginChange()
            movePhoto(x: x * size * 5, y: y * size * 5)
            endChange()
        }
        switch special {
        case .leftArrow?: step(-1, 0)
        case .rightArrow?: step(1, 0)
        case .upArrow?: step(0, -1)
        case .downArrow?: step(0, 1)
        case .delete?:
            guard picked != nil else { return false }
            putBack()
        default:
            if characters == " " {
                togglePlaying()
            } else if characters == "\u{1B}" || characters == "0", !isSample {
                picked = nil
            } else if characters == "+" || characters == "=" || characters == "-" {
                change { $0.crop.zoom = min(max($0.crop.zoom * (characters == "-" ? 1 / 1.1 : 1.1), Crop.zooms.lowerBound), Crop.zooms.upperBound) }
            } else if !isPlain, let number = Int(characters), look.plates.indices.contains(number - 1) {
                picked = number - 1
            } else {
                return false
            }
        }
        return true
    }
}

