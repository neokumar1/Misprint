import MisprintPress
import SwiftUI

/// Every look, printed with the photo that's open.
struct LookChooser: View {
    let studio: Studio
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(132), spacing: 14, alignment: .top), count: 3), alignment: .leading, spacing: 18) {
                    ForEach(studio.savedLooks) { look in
                        button(look)
                            .contextMenu { Button("Delete “\(look.name)”", role: .destructive) { studio.deleteLook(look) } }
                            .accessibilityAction(named: "Delete") { studio.deleteLook(look) }
                    }
                    ForEach(NamedLook.included) { button($0) }
                }
                .padding(18)
            }
            .frame(height: 440)
            Divider()
            HStack {
                TextField("Name this look", text: $name).onSubmit(save)
                Button("Save Look", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 460)
    }

    private func button(_ named: NamedLook) -> some View {
        PreviewButton(studio: studio, name: named.name, look: named.look, isCurrent: studio.look == named.look) { studio.use(named.look) }
    }

    private func save() {
        studio.saveLook(named: name)
        name = ""
    }
}

/// A look to choose, printed with the photo that's open.
struct PreviewButton: View {
    let studio: Studio, name: String, look: Look, isCurrent: Bool
    /// Larger than 1 shows the middle of the print, close enough to see its pattern.
    var side = 132.0, zoom = 1.0
    let action: () -> Void
    @State private var picture: CGImage?

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    Color(Paper.named(look.paper))
                    if let picture { Image(picture, scale: 1, label: Text(name)).resizable().aspectRatio(contentMode: .fill).frame(width: side * zoom, height: side * zoom) }
                }
                .frame(width: side, height: side)
                .clipped()
                .overlay { Rectangle().strokeBorder(.primary, lineWidth: isCurrent ? 3 : 0) }
                Text(name).font(.poster(12)).lineLimit(1)
            }
        }
        .buttonStyle(BlockButtonStyle())
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .task(id: look) { picture = await studio.preview(of: look) }
    }
}
