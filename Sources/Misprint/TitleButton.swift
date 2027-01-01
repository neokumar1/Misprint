import MisprintPress
import SwiftUI

/// Big words that belong to one of the inks.
struct TitleButton: View {
    let studio: Studio
    @State private var isOpen = false

    var body: some View {
        Button("Title", systemImage: "textformat") { isOpen = true }
            .help("Put a title on the print")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { TitleForm(studio: studio) }
    }
}

struct TitleForm: View {
    let studio: Studio

    var body: some View {
        let title = studio.title
        VStack(alignment: .leading, spacing: 14) {
            Text("Title").font(.poster(17))
            TextField("Title", text: Binding { title.text } set: { text in if text != title.text { studio.setTitle { $0.text = text } } }, prompt: Text("Your title"))
            Picker("Place", selection: Binding { title.place } set: { place in studio.setTitle { $0.place = place } }) {
                ForEach(Title.Place.allCases, id: \.self) { Text($0.title).tag($0).disabled($0 == .behind && studio.subjects == .none) }
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            if let why = studio.whyNotBehind {
                Text(why).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            FontGrid(current: title.font, isStrong: true) { font in studio.setTitle { $0.font = font } }
            inks(title)
        }
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .tint(.gray)
        .frame(width: 330)
        .padding(18)
        .task { await studio.findSubject() }
    }

    /// The inks that are on the press. A plain photo has none, so there it can be any of them.
    private func inks(_ title: Title) -> some View {
        let look = studio.look, paper = Paper.named(look.paper)
        let inks = studio.isPlain ? Ink.all : look.inks.reduce(into: [Ink]()) { if !$0.contains($1) { $0.append($1) } }
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 4), count: 8), alignment: .leading, spacing: 4) {
            block(nil, "The ink that’s easiest to read", .clear, title)
            if title.place != .above { block(Title.paper, "Bare paper", Color(paper), title) }
            ForEach(inks) { ink in block(ink.name, ink.name, studio.isPlain ? Color(ink) : Color(ink.printed(on: paper.light)), title) }
        }
    }

    private func block(_ name: String?, _ label: String, _ color: Color, _ title: Title) -> some View {
        let isCurrent = title.ink == name
        return Button { studio.setTitle { $0.ink = name } } label: {
            Rectangle()
                .fill(color)
                .overlay { if name == nil { Image(systemName: "wand.and.sparkles") } }
                .overlay { Rectangle().strokeBorder(.primary.opacity(isCurrent ? 1 : 0.25), lineWidth: isCurrent ? 3 : 1) }
                .frame(width: 34, height: 34)
                .contentShape(.rect)
        }
        .buttonStyle(BlockButtonStyle())
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
