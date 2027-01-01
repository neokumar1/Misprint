import MisprintPress
import SwiftUI

/// The inks, the paper and the style, on glass below the print.
struct InkBar: View {
    @Bindable var studio: Studio
    @State private var room = Double.infinity
    @State private var need = 0.0

    var body: some View {
        // Four inks with long names don't fit into a small window otherwise. ViewThatFits would swap one bar
        // for another, and that closes a popover in the middle of trying styles.
        bar(isTight: need > room)
            .background { bar(isTight: false).fixedSize().hidden().accessibilityHidden(true).onGeometryChange(for: Double.self) { $0.size.width } action: { need = $0 } }
            .frame(minWidth: 0, maxWidth: .infinity)
            .onGeometryChange(for: Double.self) { $0.size.width } action: { room = $0 }
    }

    /// Internal, so a test can measure it.
    func bar(isTight: Bool) -> some View {
        HStack(spacing: isTight ? 10 : 14) {
            if !studio.isPlain {
                InkStrip(studio: studio)
                Divider().frame(height: 32)
            }
            PaperButton(studio: studio, showsName: !isTight)
            Divider().frame(height: 32)
            StyleButton(studio: studio)
            if !studio.isPlain { moving(isTight: isTight) }
        }
        // The inks are the only colours here.
        .tint(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
    }

    /// What only a print has: a pattern, and frames that differ.
    private func moving(isTight: Bool) -> some View {
        HStack(spacing: isTight ? 10 : 14) {
            if studio.look.texture != .smooth {
                CoarsenessSlider(studio: studio).frame(width: isTight ? 90 : 130)
                Divider().frame(height: 32)
            }
            Button(studio.isPlaying ? "Stop" : "Play", systemImage: studio.isPlaying ? "pause.fill" : "play.fill") { studio.togglePlaying() }
                .labelStyle(.iconOnly)
                .contentTransition(.symbolEffect(.replace))
                .buttonStyle(.plain)
                .font(.title2)
                .frame(width: 32, height: 32)
                .help(studio.isPlaying ? "Stop (Space)" : "Print it again and again (Space)")
        }
    }
}

/// Like the colour bar at the edge of a real print: every ink on its own, and between them what they make together.
private struct InkStrip: View {
    let studio: Studio
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let inks = studio.look.inks, paper = Paper.named(studio.look.paper)
        HStack(spacing: 8) {
            Button("Pick inks for this photo", systemImage: "wand.and.sparkles") { studio.pickInksForPhoto() }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.title3)
                .frame(width: 28, height: 40)
                .help("Pick inks that suit this photo")
            HStack(spacing: 0) {
                ForEach(Array(studio.look.plates.enumerated()), id: \.offset) { index, plate in
                    if index > 0 {
                        Rectangle()
                            .fill(Color(Separation([inks[index - 1], inks[index]], on: paper).color(.one)))
                            .frame(width: 12, height: 40)
                    }
                    InkBlock(studio: studio, index: index, plate: plate, paper: paper)
                }
            }
            .clipShape(.rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.3), lineWidth: 1).allowsHitTesting(false) }
            if inks.count < Look.inkCount.upperBound {
                Button("Add an ink", systemImage: "plus") { studio.addInk() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.title3)
                    .frame(width: 28, height: 40)
                    .help("Add an ink")
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: studio.picked)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: inks)
    }
}

private struct InkBlock: View {
    let studio: Studio, index: Int, plate: Plate, paper: Paper
    @State private var isChoosing = false

    var body: some View {
        let ink = Ink.named(plate.ink), isPicked = studio.picked == index
        HStack(spacing: 6) {
            Button { studio.picked = isPicked ? nil : index } label: {
                Text(plate.ink)
                    .font(.poster(12))
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .contentShape(.rect)
            }
            .buttonStyle(BlockButtonStyle())
            .accessibilityAddTraits(isPicked ? .isSelected : [])
            .accessibilityHint("Drag the print to move this ink")
            .help("Drag the print to move \(plate.ink) (\(index + 1))")
            if isPicked {
                Button("Change this ink", systemImage: "chevron.down") { isChoosing = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .black))
                    .frame(width: 26, height: 40)
                    .contentShape(.rect)
                    .help("Change or remove this ink")
                    .popover(isPresented: $isChoosing, arrowEdge: .bottom) { InkChooser(studio: studio, plate: index, isPresented: $isChoosing) }
            }
        }
        .foregroundStyle(ink.prefersWhiteText ? .white : .black)
        .background(Color(ink.printed(on: paper.light)))
        .overlay(alignment: .bottom) { if isPicked { Rectangle().fill(ink.prefersWhiteText ? .white : .black).frame(height: 4) } }
        .onHover { studio.pointedAt = $0 ? index : (studio.pointedAt == index ? nil : studio.pointedAt) }
    }
}

/// Every ink as a block. The popover stays open, so several can be tried.
private struct InkChooser: View {
    let studio: Studio, plate: Int
    @Binding var isPresented: Bool
    @State private var pointedAt: Ink?

    var body: some View {
        let current = studio.look.plates.indices.contains(plate) ? studio.look.plates[plate].ink : ""
        VStack(alignment: .leading, spacing: 12) {
            Text(pointedAt?.name ?? current).font(.poster(17))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 4), count: 7), spacing: 4) {
                ForEach(Ink.all) { ink in
                    Button { studio.setInk(ink, of: plate) } label: {
                        Rectangle()
                            .fill(Color(ink))
                            .overlay { Rectangle().strokeBorder(.primary.opacity(0.25), lineWidth: 1) }
                            .overlay { if ink.name == current { Image(systemName: "checkmark").font(.system(size: 13, weight: .black)).foregroundStyle(ink.prefersWhiteText ? .white : .black) } }
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(BlockButtonStyle())
                    .onHover { pointedAt = $0 ? ink : nil }
                    .accessibilityLabel(ink.name)
                    .accessibilityAddTraits(ink.name == current ? .isSelected : [])
                }
            }
            HStack {
                Button("Put It Back in Place") { studio.picked = plate; studio.putBack() }
                Spacer()
                Button("Remove", role: .destructive) { isPresented = false; studio.removeInk(plate) }
                    .disabled(studio.look.plates.count == 1)
            }
        }
        .padding(16)
    }
}

private struct PaperButton: View {
    let studio: Studio, showsName: Bool
    @State private var isChoosing = false

    var body: some View {
        let paper = Paper.named(studio.look.paper)
        Button { isChoosing = true } label: {
            HStack(spacing: 8) {
                Rectangle().fill(Color(paper)).overlay { Rectangle().strokeBorder(.primary.opacity(0.3), lineWidth: 1) }.frame(width: 26, height: 32)
                if showsName { Text(paper.name).font(.callout.weight(.medium)).fixedSize() }
            }
            .frame(height: 40)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Choose the paper")
        .accessibilityLabel("Paper: \(paper.name)")
        .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text(paper.name).font(.poster(17))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 6), count: 4), spacing: 6) {
                    ForEach(studio.isPlain ? Paper.all + Paper.dark : Paper.all) { choice in
                        Button { studio.change { $0.look.paper = choice.name } } label: {
                            Rectangle()
                                .fill(Color(choice))
                                .overlay { Rectangle().strokeBorder(.primary.opacity(choice == paper ? 1 : 0.25), lineWidth: choice == paper ? 3 : 1) }
                                .frame(width: 48, height: 60)
                        }
                        .buttonStyle(BlockButtonStyle())
                        .help(choice.name)
                        .accessibilityLabel(choice.name)
                        .accessibilityAddTraits(choice == paper ? .isSelected : [])
                    }
                }
                Toggle("Only the subject", isOn: Binding { studio.settings.isCutOut == true } set: { isCutOut in Task { await studio.setCutOut(isCutOut) } })
                    .tint(.gray)
                    .disabled(studio.subjects == .none)
                if studio.subjects == .none {
                    Text("Misprint can’t find a clear subject in this photo.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Toggle("Paper border", isOn: Binding { studio.look.hasBorder } set: { hasBorder in studio.change { $0.look.hasBorder = hasBorder } }).tint(.gray)
            }
            .frame(width: 210)
            .padding(16)
            .task { await studio.findSubject() }
        }
    }
}

/// How the ink gets onto the paper. Every style is shown with the photo that's open. The popover stays open, so several can be tried.
private struct StyleButton: View {
    let studio: Studio
    @State private var isChoosing = false

    var body: some View {
        let current = studio.look.texture
        Button { isChoosing = true } label: {
            HStack(spacing: 6) {
                Text(current.title).font(.callout.weight(.medium)).fixedSize()
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
            }
            .frame(height: 40)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Choose the style")
        .accessibilityLabel("Style: \(current.title)")
        .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 12), count: 5), spacing: 16) {
                ForEach(Texture.allCases, id: \.self) { texture in
                    PreviewButton(studio: studio, name: texture.title, look: studio.look(in: texture), isCurrent: texture == current, side: 104, zoom: 2) { studio.setTexture(texture) }
                }
            }
            .padding(18)
        }
    }
}

private struct CoarsenessSlider: View {
    let studio: Studio

    var body: some View {
        Slider(value: Binding { studio.look.coarseness } set: { value in studio.adjust { $0.look.coarseness = value } }, in: 0...1) {
            Text("Coarseness")
        } minimumValueLabel: {
            Image(systemName: "circle.grid.3x3.fill").imageScale(.small)
        } maximumValueLabel: {
            Image(systemName: "circle.grid.2x2.fill").imageScale(.medium)
        } onEditingChanged: { $0 ? studio.beginChange() : studio.endChange() }
        .labelsHidden()
        .controlSize(.small)
        .help("From fine to coarse")
    }
}
