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
                        LookButton(studio: studio, look: look)
                            .contextMenu { Button("Delete “\(look.name)”", role: .destructive) { studio.deleteLook(look) } }
                            .accessibilityAction(named: "Delete") { studio.deleteLook(look) }
                    }
                    ForEach(NamedLook.included) { LookButton(studio: studio, look: $0) }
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

    private func save() {
        studio.saveLook(named: name)
        name = ""
    }
}

private struct LookButton: View {
    let studio: Studio, look: NamedLook
    @State private var picture: CGImage?

    var body: some View {
        let isCurrent = studio.look == look.look
        Button { studio.use(look.look) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    Color(Paper.named(look.look.paper))
                    if let picture { Image(picture, scale: 1, label: Text(look.name)).resizable().aspectRatio(contentMode: .fill) }
                }
                .frame(width: 132, height: 132)
                .clipped()
                .overlay { Rectangle().strokeBorder(.primary, lineWidth: isCurrent ? 3 : 0) }
                Text(look.name).font(.poster(12)).lineLimit(1)
            }
        }
        .buttonStyle(BlockButtonStyle())
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .task(id: look.look) { picture = await studio.preview(of: look.look) }
    }
}
