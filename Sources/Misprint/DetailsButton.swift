import MisprintPress
import SwiftUI

/// How the photo was taken, in words on the print.
struct DetailsButton: View {
    let studio: Studio
    @State private var isOpen = false

    var body: some View {
        Button("Details", systemImage: "text.below.photo") { isOpen = true }
            .help("Show the camera and its settings on the print")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { DetailsForm(studio: studio) }
    }
}

struct DetailsForm: View {
    let studio: Studio

    var body: some View {
        let details = studio.details, shot = studio.shot
        VStack(alignment: .leading, spacing: 14) {
            Text("Details").font(.poster(17))
            Picker("Layout", selection: Binding { details.style } set: { style in studio.setDetails { $0.style = style } }) {
                ForEach(Details.Style.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .buttonSizing(.flexible)
            Group {
                FontGrid(current: details.font) { font in studio.setDetails { $0.font = font } }
                if !shot.isKnown {
                    Text("This photo doesn’t say how it was taken. Type what you want to show.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 7) {
                    ForEach(Details.Item.allCases, id: \.self) { item in
                        GridRow {
                            Toggle("Show \(item.title)", isOn: Binding { details.shown.contains(item) } set: { isShown in
                                studio.setDetails { if isShown { $0.shown.insert(item) } else { $0.shown.remove(item) } }
                            })
                            .toggleStyle(.checkbox)
                            Text(item.title).foregroundStyle(.secondary).accessibilityHidden(true)
                            TextField(item.title, text: Binding { details.typed[item] ?? "" } set: { text in studio.setDetails { $0.type(text, for: item) } }, prompt: Text(shot[item] ?? Self.example(item)))
                        }
                    }
                }
            }
            .disabled(details.style == .none)
        }
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        // Gray and not black, so the check mark can be seen in light and dark.
        .tint(.gray)
        .frame(width: 330)
        .padding(18)
    }

    private static func example(_ item: Details.Item) -> String {
        switch item {
        case .photographer: "Your name"
        case .place: "City, country"
        default: "Not in the file"
        }
    }
}

/// Every font, set in itself.
struct FontGrid: View {
    let current: Typeface
    var isStrong = false
    let choose: (Typeface) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(Typeface.allCases, id: \.self) { font in
                Button { choose(font) } label: {
                    Text(font.title)
                        .font(Font(font.font(12.5, isStrong: isStrong) as CTFont))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .overlay { Rectangle().strokeBorder(.primary.opacity(font == current ? 1 : 0.25), lineWidth: font == current ? 2 : 1) }
                        .contentShape(.rect)
                }
                .buttonStyle(BlockButtonStyle())
                .accessibilityLabel("Font: \(font.title)")
                .accessibilityAddTraits(font == current ? .isSelected : [])
            }
        }
    }
}
