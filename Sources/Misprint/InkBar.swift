import MisprintPress
import SwiftUI

/// The inks, the paper and the texture, on glass below the print.
struct InkBar: View {
    @Bindable var studio: Studio

    var body: some View {
        HStack(spacing: 14) {
            InkStrip(studio: studio)
            Divider().frame(height: 32)
            PaperButton(studio: studio)
            Divider().frame(height: 32)
            Picker("Texture", selection: Binding { studio.look.texture } set: { texture in studio.change { $0.look.texture = texture } }) {
                ForEach(Texture.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            CoarsenessSlider(studio: studio)
            Divider().frame(height: 32)
            Button(studio.isPlaying ? "Stop" : "Play", systemImage: studio.isPlaying ? "pause.fill" : "play.fill") { studio.togglePlaying() }
                .labelStyle(.iconOnly)
                .contentTransition(.symbolEffect(.replace))
                .buttonStyle(.plain)
                .font(.title2)
                .frame(width: 32, height: 32)
                .help(studio.isPlaying ? "Stop (Space)" : "Print it again and again (Space)")
        }
        // The inks are the only colours here.
        .tint(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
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
    let studio: Studio
    @State private var isChoosing = false

    var body: some View {
        let paper = Paper.named(studio.look.paper)
        Button { isChoosing = true } label: {
            HStack(spacing: 8) {
                Rectangle().fill(Color(paper)).overlay { Rectangle().strokeBorder(.primary.opacity(0.3), lineWidth: 1) }.frame(width: 26, height: 32)
                Text(paper.name).font(.callout.weight(.medium)).fixedSize()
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
                    ForEach(Paper.all) { choice in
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
                Toggle("Paper border", isOn: Binding { studio.look.hasBorder } set: { hasBorder in studio.change { $0.look.hasBorder = hasBorder } })
            }
            .padding(16)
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
        .frame(width: 130)
        .help("From fine to coarse")
    }
}
