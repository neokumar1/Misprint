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
            Picker("Style", selection: binding(\.style)) {
                ForEach(Details.Style.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if !shot.isKnown {
                Text("This photo doesn’t say how it was taken. Screenshots and pictures from chat apps usually don’t. You can still type the camera, a name and a place.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 330, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                row("Camera", shows: \.showsCamera) { TextField("Camera", text: binding(\.camera), prompt: Text(shot.camera ?? "Not in the file")).disabled(!details.showsCamera) }
                row("Shot by") { TextField("Shot by", text: binding(\.photographer), prompt: Text("Your name")) }
                row("Place") { TextField("Place", text: binding(\.place), prompt: Text("City, country")) }
                row("Settings", shows: \.showsSettings) { value([shot.iso, shot.focalLength, shot.aperture, shot.time].compactMap(\.self).joined(separator: "  ")) }
                row("Date", shows: \.showsDate) { value(shot.dateText ?? "") }
            }
            .disabled(details.style == .none)
        }
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        // Gray and not black, so the check mark can be seen in light and dark.
        .tint(.gray)
        .padding(18)
    }

    private func binding<Value>(_ path: WritableKeyPath<Details, Value>) -> Binding<Value> {
        Binding { studio.details[keyPath: path] } set: { value in studio.setDetails { $0[keyPath: path] = value } }
    }

    private func row(_ name: String, shows: WritableKeyPath<Details, Bool>? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary).gridColumnAlignment(.trailing).accessibilityHidden(true)
            content().frame(width: 236, alignment: .leading)
            if let shows {
                Toggle("Show \(name.lowercased())", isOn: binding(shows)).toggleStyle(.checkbox)
            } else {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
            }
        }
    }

    private func value(_ text: String) -> some View {
        Text(text.isEmpty ? "Not in the file" : text).foregroundStyle(text.isEmpty ? .secondary : .primary).lineLimit(1).minimumScaleFactor(0.8)
    }
}
