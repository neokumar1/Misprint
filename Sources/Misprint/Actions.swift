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
        } else if let data = [NSPasteboard.PasteboardType("public.heic"), .init("public.jpeg"), .png, .tiff].lazy.compactMap({ board.data(forType: $0) }).first {
            // The first two are the ones that may still say how the photo was taken.

            open(data)
        }
    }

    // MARK: Ways out

    func copy(to pasteboard: NSPasteboard = .general) {
        Task {
            do {
                guard let file = try await export(.picture) else { return }
                let data = try Data(contentsOf: file)
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                pasteboard.clearContents()
                pasteboard.setData(data, forType: .png)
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

    /// The old file is only gone once the new one is complete, on any disk.
    static func move(_ file: URL, to place: URL) throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try Data(contentsOf: file, options: .mappedIfSafe).write(to: place, options: .atomic)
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
                adjust { Self.move(&$0.crop, x: x, y: y, on: sheet) }
            }
        case .zoom(let change):
            adjust { $0.crop.zoom = min(max($0.crop.zoom * (1 + change), Crop.zooms.lowerBound), Crop.zooms.upperBound) }
        case .end:
            isMoving = false
            endChange()
        case .doubleClick:
            if picked != nil { putBack() } else { change { $0.crop = Crop() } }
        case .key(let special, let characters, let isLarge):
            return press(special, characters, isLarge, on: sheet)
        }
        return true
    }

    /// The photo follows the pointer, so what's visible moves the other way.
    private static func move(_ crop: inout Crop, x: Double, y: Double, on sheet: Sheet) {
        crop.x = sheet.photo.midX - x / sheet.art.width * sheet.photo.width
        crop.y = sheet.photo.midY - y / sheet.art.height * sheet.photo.height
    }

    private func press(_ special: NSEvent.SpecialKey?, _ characters: String, _ isLarge: Bool, on sheet: Sheet) -> Bool {
        /// Arrows move what the pointer would move: the picked ink, or else the photo.
        func step(_ x: Double, _ y: Double) {
            let size = isLarge ? 0.01 : 0.001
            if picked == nil { change { Self.move(&$0.crop, x: x * size * 5, y: y * size * 5, on: sheet) } } else { nudge(x: x * size, y: y * size) }
        }
        switch special {
        case .leftArrow?: step(-1, 0)
        case .rightArrow?: step(1, 0)
        case .upArrow?: step(0, -1)
        case .downArrow?: step(0, 1)
        default:
            if characters == " " {
                togglePlaying()
            } else if characters == "\u{1B}" {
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

