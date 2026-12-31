import MisprintPress
import SwiftUI

/// Shows newcomers around. It happens in the real window, but with a studio and a picture of its own, so nobody's photo, looks or settings change.
@Observable
final class Tour {
    enum Step: Int, CaseIterable {
        case ink, look, details, save

        var title: String {
            switch self {
            case .ink: "Grab the Ink"
            case .look: "Make It Yours"
            case .details: "Show the Camera"
            case .save: "Take It with You"
            }
        }

        var text: String {
            switch self {
            case .ink: "Drag across the print. The pink ink comes with you, and the picture falls apart into its colours."
            case .look: "In the bar below, click an ink, the paper or a texture. Everything can be undone with ⌘Z."
            case .details: "Click the Details button at the top and choose a layout. With your own photos, it fills itself in."
            case .save: "Copy it, save it as a picture or a loop, or drag the hand at the top into another app."
            }
        }

        /// The same as on the button it's about.
        var symbol: String {
            switch self {
            case .ink: "arrow.up.and.down.and.arrow.left.and.right"
            case .look: "paintpalette"
            case .details: "text.below.photo"
            case .save: "square.and.arrow.down"
            }
        }

        /// Close to what it's about, and beside the print.
        var place: Alignment {
            switch self {
            case .ink: .leading
            case .look: .bottomLeading
            case .details: .topLeading
            case .save: .topTrailing
            }
        }
    }

    static let settings = Settings(look: Look([Plate("Blue"), Plate("Yellow", x: -0.004, y: 0.003), Plate("Hot Pink", x: 0.006, y: 0.004)], coarseness: 0.6), format: .portrait)

    /// The studio with the person's own photo.
    let own: Studio
    /// The one with the fruit, while someone is shown around.
    private(set) var sample: Studio?
    private(set) var step = Step.ink
    /// Whether nobody on this Mac has been shown around yet, or has said that they don't need it.
    private(set) var isNew: Bool
    /// How things were when this step began.
    private var before = (settings: Tour.settings, exports: 0)
    @ObservationIgnored private let defaults: UserDefaults
    /// Whether this copy still runs from the installer. Then the one in Applications is the one to show people around in.
    @ObservationIgnored private let isTrial: Bool

    init(_ own: Studio, defaults: UserDefaults = .standard, isTrial: Bool = InstallerCleanup.isInstaller(Bundle.main.bundleURL)) {
        (self.own, self.defaults, self.isTrial) = (own, defaults, isTrial)
        isNew = !defaults.bool(forKey: "isShownAround")
    }

    /// The one in the window.
    var studio: Studio { sample ?? own }

    /// Whether someone has done what the card says.
    var isDone: Bool {
        guard let sample, !sample.isMoving else { return false }
        let look = sample.look, old = before.settings.look
        return switch step {
        case .ink: look.plates.map { [$0.x, $0.y] } != old.plates.map { [$0.x, $0.y] }
        case .look: look.inks != old.inks || look.paper != old.paper || look.texture != old.texture || look.coarseness != old.coarseness
        case .details: sample.details != before.settings.details && sample.details.style != .none
        case .save: sample.exports > before.exports
        }
    }

    func begin() async {
        guard let press = own.press else { return }
        let new = Studio(defaults: nil, settings: Self.settings, press: press)
        new.open { try Photo.stillLife() }
        // The old print stays in the window until the fruit is ready.
        while new.proof == nil, new.problem == nil { try? await Task.sleep(for: .milliseconds(10)) }
        // A photo of one's own belongs in one's own studio.
        new.openElsewhere = { [weak self] read in
            self?.finish()
            self?.own.open(read)
        }
        if own.isPlaying { own.togglePlaying() }
        (step, before, sample) = (.ink, (new.settings, 0), new)
    }

    func next() {
        guard let sample, let next = Step(rawValue: step.rawValue + 1) else { return finish() }
        (step, before) = (next, (sample.settings, sample.exports))
    }

    /// Done, skipped, or not wanted.
    func finish(thenOpen: Bool = false) {
        if !isTrial { defaults.set(true, forKey: "isShownAround") }
        isNew = false
        Task {
            await InstallerCleanup.offer(defaults)
            if thenOpen { own.isChoosingFile = true }
        }
        guard let old = sample else { return }
        sample = nil
        if old.isPlaying { old.togglePlaying() }
        guard old.isSaving else { return }
        // A file that's still being made gets finished, and its message comes along.
        own.work { [own] in
            while old.isSaving { try? await Task.sleep(for: .milliseconds(20)) }
            if let notice = old.notice { own.show(notice.text, file: notice.file) }
            if let problem = old.problem { own.problem = problem }
        }
    }
}

/// What to do next, on glass beside the print.
struct TourCard: View {
    let tour: Tour
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let step = tour.step
        card(step)
            .id(reduceMotion ? step : .ink)
            .transition(.opacity)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: step.place)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.45), value: step)
            // Long enough to see the check mark. Continue doesn't wait.
            .task(id: tour.isDone ? step : nil) {
                guard tour.isDone, step != .save, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
                tour.next()
            }
            .onChange(of: step, initial: true) { AccessibilityNotification.Announcement("\(step.title). \(step.text)").post() }
    }

    private func card(_ step: Tour.Step) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            progress(step)
            HStack(spacing: 8) {
                Image(systemName: tour.isDone ? "checkmark" : step.symbol)
                    .contentTransition(.symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: tour.isDone)
                    .font(.system(size: 14, weight: .black))
                    .frame(width: 22, height: 22)
                    .accessibilityLabel(tour.isDone ? "Done" : "")
                    .accessibilityHidden(!tour.isDone)
                Text(step.title).font(.poster(14)).accessibilityAddTraits(.isHeader)
            }
            Text(step.text).font(.callout).fixedSize(horizontal: false, vertical: true)
            if step == .save {
                Link(destination: Help.page) { Text("Questions? Here’s the help page.").font(.callout).underline() }.buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                Button(step == .save ? "Done" : "Skip") { tour.finish() }.buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.7)).keyboardShortcut(.cancelAction)
                Button {
                    if step == .save { tour.finish(thenOpen: true) } else { tour.next() }
                } label: {
                    Text(step == .save ? "Open a Photo" : "Continue").font(.poster(11)).fixedSize().foregroundStyle(scheme == .dark ? .black : .white).padding(.horizontal, 14).frame(height: 30).background(scheme == .dark ? .white : .black, in: .capsule)
                }
                .buttonStyle(BlockButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(width: 240)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }

    /// Like the colour bar at the edge of a real print: one ink for every step.
    private func progress(_ step: Tour.Step) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(zip(Tour.Step.allCases, ["Blue", "Yellow", "Hot Pink", "Black"])), id: \.0) { one, ink in
                Rectangle()
                    .fill(one.rawValue <= step.rawValue ? Color(Ink.named(ink)) : .clear)
                    .overlay { Rectangle().strokeBorder(.primary.opacity(0.35), lineWidth: 1) }
                    .frame(width: 8, height: 8)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(step.rawValue + 1) of \(Tour.Step.allCases.count)")
    }
}
