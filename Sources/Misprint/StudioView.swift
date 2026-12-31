import MisprintPress
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct StudioView: View {
    @Bindable var studio: Studio
    @State private var isTargeted = false

    var body: some View {
        ZStack {
            Color.table.ignoresSafeArea()
            if studio.proof != nil {
                ProofView(studio: studio)
            } else {
                CoverView(studio: studio)
            }
            if studio.isOpening { ProgressView().controlSize(.large) }
        }
        .overlay(alignment: .top) { NoticeView(studio: studio) }
        .overlay {
            if isTargeted { Rectangle().strokeBorder(.primary, lineWidth: 6).ignoresSafeArea().allowsHitTesting(false) }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { studio.open($0) }
        .toolbar { StudioToolbar(studio: studio) }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .fileImporter(isPresented: $studio.isChoosingFile, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { studio.open(url) }
        }
        .photosPicker(isPresented: $studio.isChoosingPhoto, selection: $studio.chosenPhoto, matching: .images)
        .onChange(of: studio.chosenPhoto) { _, photo in if let photo { studio.open(photo) } }
        .onOpenURL { studio.open($0) }
        .alert("That didn't work", isPresented: Binding { studio.problem != nil } set: { if !$0 { studio.problem = nil } }) {} message: { Text(studio.problem ?? "") }
    }
}

/// Says that something worked, or that it's still being made.
private struct NoticeView: View {
    let studio: Studio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if studio.isSaving {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Printing…").font(.poster(12)) }.modifier(Pill())
            } else if let notice = studio.notice {
                HStack(spacing: 14) {
                    Text(notice.text).font(.poster(12))
                    if let file = notice.file { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }.buttonStyle(.link).tint(.primary) }
                }
                .modifier(Pill())
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: studio.isSaving)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: studio.notice)
    }

    private struct Pill: ViewModifier {
        func body(content: Content) -> some View {
            content.padding(.horizontal, 18).frame(height: 38).glassEffect(.regular, in: .capsule).transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}

/// The photo's print on the table, with the inks below it.
private struct ProofView: View {
    let studio: Studio

    var body: some View {
        VStack(spacing: 0) {
            PaperView(studio: studio)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 32)
                .padding(.top, 12)
                .padding(.bottom, 24)
            InkBar(studio: studio)
                .padding(.bottom, 24)
        }
    }
}

private struct PaperView: View {
    let studio: Studio

    var body: some View {
        if let press = studio.press, let proof = studio.proof {
            let sheet = proof.sheet
            PrintView(press: press, impression: Impression(stencils: proof.stencils, look: proof.settings.look, sheet: sheet, frame: studio.frame.map(Loop.frame) ?? .still,
                                                           highlight: studio.isMoving ? nil : studio.pointedAt.map { Highlight(plate: $0, fade: 0.8) }),
                      label: "Print in \(proof.settings.look.plates.map(\.ink).formatted(.list(type: .and)))") { studio.touch($0, on: sheet) }
                .overlay { if let picked = studio.picked, studio.isMoving, studio.look.plates.indices.contains(picked) { RegisterMark(plate: studio.look.plates[picked], sheet: sheet) } }
                .aspectRatio(sheet.paper.width / sheet.paper.height, contentMode: .fit)
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        }
    }
}

/// The printer's crosshair: where an ink belongs, and where it is.
struct RegisterMark: View {
    let plate: Plate, sheet: Sheet

    var body: some View {
        Canvas { context, size in
            let long = max(size.width, size.height), middle = CGPoint(x: size.width / 2, y: size.height / 2)
            func mark(_ center: CGPoint, _ radius: Double) -> Path {
                var path = Path(ellipseIn: CGRect(x: center.x - radius * 0.55, y: center.y - radius * 0.55, width: radius * 1.1, height: radius * 1.1))
                path.move(to: CGPoint(x: center.x - radius, y: center.y)); path.addLine(to: CGPoint(x: center.x + radius, y: center.y))
                path.move(to: CGPoint(x: center.x, y: center.y - radius)); path.addLine(to: CGPoint(x: center.x, y: center.y + radius))
                return path
            }
            let home = mark(middle, 22), moved = mark(CGPoint(x: middle.x + plate.x * long, y: middle.y + plate.y * long), 34), ink = Ink.named(plate.ink)
            context.stroke(home, with: .color(.white), lineWidth: 4)
            context.stroke(home, with: .color(.black), lineWidth: 1.5)
            context.stroke(moved, with: .color(ink.prefersWhiteText ? .white : .black), lineWidth: 6)
            context.stroke(moved, with: .color(Color(ink)), lineWidth: 3)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
