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

struct StudioToolbar: ToolbarContent {
    @Bindable var studio: Studio

    var body: some ToolbarContent {
        if studio.proof != nil {
            ToolbarItem(placement: .navigation) {
                Button("Open", systemImage: "photo.badge.plus") { studio.isChoosingFile = true }.help("Open another photo (⌘O)")
            }
            ToolbarItem {
                Picker("Size", selection: Binding { studio.settings.format } set: { format in studio.change { $0.format = format } }) {
                    ForEach(Format.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                .help("The shape of the sheet")
            }
        }
    }
}

struct StudioCommands: Commands {
    @Bindable var studio: Studio

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { studio.isChoosingFile = true }.keyboardShortcut("o")
            Button("Open from Photos…") { studio.isChoosingPhoto = true }.keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { studio.undo.undo() }.keyboardShortcut("z")
            Button("Redo") { studio.undo.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Paste") { studio.paste() }.keyboardShortcut("v")
        }
    }
}
