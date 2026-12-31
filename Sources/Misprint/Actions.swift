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
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in self.open(url) }
            }
        } else {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                Task { @MainActor in self.open(data ?? Data()) }
            }
        }
        return true
    }

    func open(_ item: PhotosPickerItem) {
        chosenPhoto = nil
        Task { open((try? await item.loadTransferable(type: Data.self)) ?? Data()) }
    }

    static var canPaste: Bool { NSPasteboard.general.canReadObject(forClasses: [NSURL.self, NSImage.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]) }

    func paste() {
        let board = NSPasteboard.general
        if let url = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]])?.first as? URL {
            open(url)
        } else if let data = board.data(forType: .png) ?? board.data(forType: .tiff) {
            open(data)
        }
    }

    // MARK: Ways out

    func copy() {
        Task {
            do {
                guard let file = try await export(.picture) else { return }
                let data = try Data(contentsOf: file)
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setData(data, forType: .png)
                show("Copied")
            } catch { problem = error.localizedDescription }
        }
    }

    func save(_ kind: Export.Kind, long: Int? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [kind.type]
        panel.nameFieldStringValue = "Misprint"
        guard panel.runModal() == .OK, let place = panel.url else { return }
        Task {
            do {
                guard let file = try await export(kind, long: long) else { return }
                try Self.move(file, to: place)
                show("Saved", file: place)
            } catch { problem = error.localizedDescription }
        }
    }

    /// The old file is only gone once the new one is in its place.
    static func move(_ file: URL, to place: URL) throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        if FileManager.default.fileExists(atPath: place.path) {
            _ = try FileManager.default.replaceItemAt(place, withItemAt: file)
        } else {
            try FileManager.default.moveItem(at: file, to: place)
        }
    }

    /// The print as a file for another app. It's only made once it's dropped there.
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

    func touch(_ touch: Touch, on sheet: Sheet) -> Bool {
        switch touch {
        case .begin:
            beginChange()
            isMoving = true
        case .drag(let x, let y):
            if let picked {
                adjust { $0.look.plates[picked].move(x: x, y: y) }
            } else {
                // The photo follows the pointer, so what's visible moves the other way.
                adjust { settings in
                    settings.crop.x = sheet.photo.midX - x / sheet.art.width * sheet.photo.width
                    settings.crop.y = sheet.photo.midY - y / sheet.art.height * sheet.photo.height
                }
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

    private func press(_ special: NSEvent.SpecialKey?, _ characters: String, _ isLarge: Bool) -> Bool {
        let step = isLarge ? 0.01 : 0.001
        switch special {
        case .leftArrow?: nudge(x: -step, y: 0)
        case .rightArrow?: nudge(x: step, y: 0)
        case .upArrow?: nudge(x: 0, y: -step)
        case .downArrow?: nudge(x: 0, y: step)
        default:
            if characters == " " {
                togglePlaying()
            } else if characters == "\u{1B}" {
                picked = nil
            } else if let number = Int(characters), look.plates.indices.contains(number - 1) {
                picked = number - 1
            } else {
                return false
            }
        }
        return true
    }
}

