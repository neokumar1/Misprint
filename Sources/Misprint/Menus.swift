import MisprintPress
import SwiftUI

struct StudioToolbar: ToolbarContent {
    @Bindable var studio: Studio
    @State private var isChoosingLook = false

    var body: some ToolbarContent {
        if studio.proof != nil {
            ToolbarItemGroup(placement: .navigation) {
                Button("Open", systemImage: "photo.badge.plus") { studio.isChoosingFile = true }
                    .help("Open another photo (⌘O)")
                Button("Looks", systemImage: "square.grid.2x2") { isChoosingLook = true }
                    .help("Looks to start from, and your own")
                    .popover(isPresented: $isChoosingLook, arrowEdge: .bottom) { LookChooser(studio: studio) }
            }
            ToolbarItem(placement: .navigation) {
                FormatPicker(studio: studio).pickerStyle(.menu).help("The shape of the sheet")
            }
            if studio.isSaving || studio.notice != nil {
                ToolbarItem(placement: .principal) { NoticeView(studio: studio) }
            }
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                Image(systemName: "hand.draw")
                    .frame(width: 28, height: 28)
                    .contentShape(.rect)
                    .onDrag { studio.dragged() }
                    .help("Drag this into another app to put the print there")
                    .accessibilityLabel("Drag the print into another app")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Copy", systemImage: "doc.on.doc") { studio.copy() }.help("Copy the print (⌘C)")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu("Save", systemImage: "square.and.arrow.down") { SaveButtons(studio: studio) }
                    .help("Save a picture or a loop")
                    .disabled(studio.isSaving)
            }
        }
    }
}

/// Says that something worked, or that it's still being made. It's up here because it would cover the print anywhere else.
private struct NoticeView: View {
    let studio: Studio

    var body: some View {
        HStack(spacing: 12) {
            if studio.isSaving {
                ProgressView().controlSize(.small)
                Text("Printing…").font(.poster(12))
            } else if let notice = studio.notice {
                Text(notice.text).font(.poster(12))
                if let file = notice.file {
                    Button { NSWorkspace.shared.activateFileViewerSelecting([file]) } label: { Text("Show in Finder").underline() }.buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 10)
    }
}

private struct FormatPicker: View {
    let studio: Studio

    var body: some View {
        Picker("Size", selection: Binding { studio.settings.format } set: { format in studio.change { $0.format = format } }) {
            ForEach(Format.allCases, id: \.self) { Text($0.title).tag($0) }
        }
    }
}

private struct SaveButtons: View {
    let studio: Studio

    var body: some View {
        Button("Picture…") { studio.save(.picture) }.keyboardShortcut("s")
        Button("Video Loop…") { studio.save(.video) }.keyboardShortcut("s", modifiers: [.command, .shift])
        Button("GIF Loop…") { studio.save(.gif) }.keyboardShortcut("s", modifiers: [.command, .option])
        Divider()
        Button("Huge Picture, \(Export.largest) Pixels…") { studio.save(.picture, long: Export.largest) }
    }
}

struct StudioCommands: Commands {
    @Bindable var studio: Studio

    var body: some Commands {
        let hasPrint = studio.proof != nil
        CommandGroup(replacing: .newItem) {
            Button("Open…") { studio.isChoosingFile = true }.keyboardShortcut("o")
            Button("Open from Photos…") { studio.isChoosingPhoto = true }.keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Menu("Save") { SaveButtons(studio: studio) }.disabled(!hasPrint || studio.isSaving)
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { studio.undo.undo() }.keyboardShortcut("z").disabled(!hasPrint)
            Button("Redo") { studio.undo.redo() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!hasPrint)
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Copy Print") { studio.copy() }.keyboardShortcut("c").disabled(!hasPrint)
            Button("Paste Photo") { studio.paste() }.keyboardShortcut("v")
        }
        CommandMenu("Print") {
            Button(studio.isPlaying ? "Stop" : "Play") { studio.togglePlaying() }.keyboardShortcut("p", modifiers: [.command, .option])
            FormatPicker(studio: studio)
            Divider()
            Picker("Move with the Pointer", selection: $studio.picked) {
                ForEach(Array(studio.look.plates.enumerated()), id: \.offset) { index, plate in
                    Text(plate.ink).tag(Int?.some(index)).keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Text("The Photo").tag(Int?.none).keyboardShortcut("0")
            }
            .pickerStyle(.inline)
            Divider()
            Group {
                Button("Move Ink Left") { studio.nudge(x: -0.001, y: 0) }.keyboardShortcut(.leftArrow)
                Button("Move Ink Right") { studio.nudge(x: 0.001, y: 0) }.keyboardShortcut(.rightArrow)
                Button("Move Ink Up") { studio.nudge(x: 0, y: -0.001) }.keyboardShortcut(.upArrow)
                Button("Move Ink Down") { studio.nudge(x: 0, y: 0.001) }.keyboardShortcut(.downArrow)
                Button("Put Ink Back in Place") { studio.putBack() }.keyboardShortcut(.delete)
            }
            .disabled(studio.picked == nil)
            Divider()
            Button("Pick Inks for This Photo") { studio.pickInksForPhoto() }.keyboardShortcut("i")
        }
    }
}
