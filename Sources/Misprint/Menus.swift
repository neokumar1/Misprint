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
                // A look that's saved in the tour would be gone after it.
                if !studio.isSample {
                    Button("Looks", systemImage: "square.grid.2x2") { isChoosingLook = true }
                        .help("Looks to start from, and your own")
                        .popover(isPresented: $isChoosingLook, arrowEdge: .bottom) { LookChooser(studio: studio) }
                }
            }
            ToolbarItem(placement: .navigation) {
                FormatPicker(studio: studio).pickerStyle(.menu).help("The shape of the sheet")
            }
            ToolbarItem(placement: .navigation) { TitleButton(studio: studio) }
            ToolbarItem(placement: .navigation) { DetailsButton(studio: studio) }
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
                Menu("Save", systemImage: "square.and.arrow.down") { SaveButtons(studio: studio, shortcuts: false) }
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
    /// File > Save owns ⌘S, ⇧⌘S and ⌥⌘S. The toolbar uses the same buttons without them.
    var shortcuts = true

    var body: some View {
        Button("Picture…") { studio.save(.picture) }.keyboardShortcut(shortcuts ? KeyboardShortcut("s") : nil)
        Group {
            Button("Video Loop…") { studio.save(.video) }.keyboardShortcut(shortcuts ? KeyboardShortcut("s", modifiers: [.command, .shift]) : nil)
            Button("GIF Loop…") { studio.save(.gif) }.keyboardShortcut(shortcuts ? KeyboardShortcut("s", modifiers: [.command, .option]) : nil)
            Divider()
            Button("Huge Picture, \(Export.largest) Pixels…") { studio.save(.picture, long: Export.largest) }
        }
        // A plain photo doesn't move, and it wouldn't get any sharper.
        .disabled(studio.isPlain)
    }
}

/// Misprint has no internet access, so these open in the browser.
enum Help {
    static let page = URL(string: "https://github.com/neokumar1/Misprint#help")!
    static let keys = URL(string: "https://github.com/neokumar1/Misprint#keys")!
    static let questions = URL(string: "https://github.com/neokumar1/Misprint/issues/new/choose")!
}

struct StudioCommands: Commands {
    let tour: Tour

    var body: some Commands {
        @Bindable var studio = tour.studio
        let hasPrint = studio.proof != nil
        CommandGroup(replacing: .newItem) {
            Button("Open…") { studio.isChoosingFile = true }.keyboardShortcut("o")
            Button("Open from Photos…") { studio.isChoosingPhoto = true }.keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Menu("Save") { SaveButtons(studio: studio) }.disabled(!hasPrint || studio.isSaving)
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { inText(Selector(("undo:"))) { studio.undo.undo() } }.keyboardShortcut("z").disabled(!hasPrint)
            Button("Redo") { inText(Selector(("redo:"))) { studio.undo.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!hasPrint)
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut), to: nil, from: nil) }.keyboardShortcut("x")
            Button("Copy") { inText(#selector(NSText.copy(_:))) { if hasPrint { studio.copy() } } }.keyboardShortcut("c")
            Button("Paste") { inText(#selector(NSText.paste)) { studio.paste() } }.keyboardShortcut("v")
            Button("Select All") { NSApp.sendAction(#selector(NSText.selectAll), to: nil, from: nil) }.keyboardShortcut("a")
        }
        CommandMenu("Print") {
            Button(studio.isPlaying ? "Stop" : "Play") { studio.togglePlaying() }.keyboardShortcut("p", modifiers: [.command, .option]).disabled(!hasPrint || studio.isPlain)
            FormatPicker(studio: studio)
            Picker("Style", selection: Binding { studio.look.texture } set: { studio.setTexture($0) }) {
                ForEach(Texture.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .disabled(!hasPrint)
            Divider()
            Picker("Move with the Pointer", selection: $studio.picked) {
                ForEach(studio.isPlain ? [] : Array(studio.look.plates.enumerated()), id: \.offset) { index, plate in
                    Text(plate.ink).tag(Int?.some(index))
                }
                Text("The Photo").tag(Int?.none)
            }
            .pickerStyle(.inline)
            Divider()
            Group {
                Button("Move Ink Left") { inText(#selector(NSResponder.moveToLeftEndOfLine)) { studio.nudge(x: -0.001, y: 0) } }
                Button("Move Ink Right") { inText(#selector(NSResponder.moveToRightEndOfLine)) { studio.nudge(x: 0.001, y: 0) } }
                Button("Move Ink Up") { inText(#selector(NSResponder.moveToBeginningOfDocument)) { studio.nudge(x: 0, y: -0.001) } }
                Button("Move Ink Down") { inText(#selector(NSResponder.moveToEndOfDocument)) { studio.nudge(x: 0, y: 0.001) } }
                Button("Put Ink Back in Place") { inText(#selector(NSResponder.deleteToBeginningOfLine)) { studio.putBack() } }
            }
            .disabled(studio.picked == nil)
            Divider()
            Button("Pick Inks for This Photo") { studio.pickInksForPhoto() }.keyboardShortcut("i").disabled(!hasPrint || studio.isPlain)
        }
        CommandGroup(replacing: .help) {
            Button("Misprint Help") { NSWorkspace.shared.open(Help.page) }
            Button("Keyboard Shortcuts") { NSWorkspace.shared.open(Help.keys) }
            Button("Show Me Around") { Task { await tour.begin() } }.disabled(tour.sample != nil)
            Divider()
            Button("Ask a Question or Report a Problem…") { NSWorkspace.shared.open(Help.questions) }
        }
    }

    /// While someone types, the usual keys belong to the text.
    private func inText(_ command: Selector, else action: () -> Void) {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(command, to: nil, from: nil) } else { action() }
    }
}
