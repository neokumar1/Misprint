import MisprintPress
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct StudioView: View {
    let tour: Tour
    @State private var isTargeted = false

    var body: some View {
        @Bindable var studio = tour.studio
        ZStack {
            Color.table.ignoresSafeArea()
            if studio.proof != nil {
                ProofView(studio: studio, tour: tour)
            } else {
                CoverView(studio: studio, tour: tour)
            }
            if studio.isOpening { ProgressView().controlSize(.large) }
        }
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
        // Someone who opens a photo right away knows how it works.
        .onChange(of: tour.own.proof != nil) { if tour.isNew { tour.finish() } }
        .alert("That didn't work", isPresented: Binding { studio.problem != nil } set: { if !$0 { studio.problem = nil } }) {} message: { Text(studio.problem ?? "") }
    }
}

/// The photo's print on the table, with the inks below it.
private struct ProofView: View {
    let studio: Studio, tour: Tour

    var body: some View {
        VStack(spacing: 0) {
            PaperView(studio: studio)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 32)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .overlay { if studio.isSample { TourCard(tour: tour).padding(.top, 12).padding(.bottom, 24) } }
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
                                                           highlight: studio.isMoving ? nil : studio.pointedAt.map { Highlight(plate: $0, fade: 0.8) }, caption: proof.caption, title: proof.settings.title),
                      label: label(proof)) { studio.touch($0) }
                .overlay { if let picked = studio.picked, studio.isMoving, studio.look.plates.indices.contains(picked) { RegisterMark(plate: studio.look.plates[picked], sheet: sheet) } }
                .overlay {
                    // Otherwise black paper has no edge on a dark table.
                    if Paper.named(proof.settings.look.paper).isDark { Rectangle().strokeBorder(.primary.opacity(0.22), lineWidth: 1).allowsHitTesting(false) }
                }
                .aspectRatio(sheet.paper.width / sheet.paper.height, contentMode: .fit)
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        }
    }

    private func label(_ proof: Studio.Proof) -> String {
        let look = proof.settings.look, print = look.texture == .photo ? "Photo on \(look.paper) paper" : "Print in \(look.plates.map(\.ink).formatted(.list(type: .and)))"
        let title = proof.settings.title.flatMap { $0.words.isEmpty ? nil : "Title: \($0.words.joined(separator: " "))" }
        return [print, title, proof.caption?.text].compactMap(\.self).joined(separator: ". ")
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
