import AppKit
import Foundation
@testable import MisprintPress
import SwiftUI
import Testing
@testable import Misprint

/// A studio with settings of its own, and a red and blue photo to open.
private func makeStudio(_ defaults: UserDefaults = UserDefaults(suiteName: UUID().uuidString)!) -> Studio { Studio(defaults: defaults) }

private let photo: Data = {
    let context = CGContext(data: nil, width: 90, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.9, green: 0.2, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 45, height: 60))
    context.setFillColor(CGColor(srgbRed: 0.1, green: 0.3, blue: 0.7, alpha: 1)); context.fill(CGRect(x: 45, y: 0, width: 45, height: 60))
    return try! Export.png(context.makeImage()!)
}()

/// 12 megapixels, so splitting it takes a moment. Not as wide as the other one.
private nonisolated let large: Data = {
    let context = CGContext(data: nil, width: 4000, height: 3000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.9, green: 0.5, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 2500, height: 3000))
    return try! Export.png(context.makeImage()!)
}()

private func wait(_ what: Comment, until isDone: () -> Bool) async throws {
    for _ in 0..<500 where !isDone() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(isDone(), what)
}

private func open(_ studio: Studio) async throws {
    studio.open(photo)
    try await wait("The photo is printed") { studio.proof != nil && !studio.isOpening }
}

@Suite struct StudioTests {
    @Test func aDragIsUndoneAsOne() async throws {
        let studio = makeStudio()
        try await open(studio)
        let start = studio.settings
        #expect(studio.touch(.begin))
        for _ in 0..<30 { _ = studio.touch(.drag(x: 0.002, y: 0.001)) }
        #expect(studio.touch(.end))
        let end = studio.settings
        #expect(abs(end.look.plates.last!.x - start.look.plates.last!.x - 0.06) < 1e-9)
        #expect(studio.proof?.settings == end)
        studio.undo.undo()
        #expect(studio.settings == start)
        studio.undo.redo()
        #expect(studio.settings == end)
        studio.undo.undo()
        #expect(studio.settings == start && !studio.undo.canUndo)
    }

    @Test func aClickWithoutMovingIsNothingToUndo() async throws {
        let studio = makeStudio()
        try await open(studio)
        _ = studio.touch(.begin)
        _ = studio.touch(.end)
        #expect(!studio.undo.canUndo)
    }

    @Test func remembersTheLastLook() async throws {
        let name = UUID().uuidString, first = makeStudio(UserDefaults(suiteName: name)!)
        try await open(first)
        first.change { $0.look.texture = .dither; $0.look.paper = "Kraft"; $0.format = .story; $0.crop.zoom = 3 }
        first.saveLook(named: " Mine ")
        first.saveLook(named: "Mine")
        first.saveLook(named: "  ")
        let second = makeStudio(UserDefaults(suiteName: name)!)
        #expect(second.look == first.look && second.settings.format == .story)
        #expect(second.settings.crop == Crop(), "The next photo has its own crop")
        #expect(second.savedLooks.map(\.name) == ["Mine"])
        second.deleteLook(second.savedLooks[0])
        #expect(makeStudio(UserDefaults(suiteName: name)!).savedLooks.isEmpty)
    }

    @Test func picksInksOnlyUntilSomeoneDecides() async throws {
        let studio = makeStudio()
        try await open(studio)
        let blue = Set(["Blue", "Cobalt", "Navy", "Steel", "Indigo", "Black", "Sky", "Teal"])
        #expect(studio.look.picksInks && !blue.isDisjoint(with: studio.look.plates.map(\.ink)))
        studio.setInk(.named("Leaf"), of: 0)
        studio.setInk(.named("Brown"), of: 1)
        studio.open(photo)
        try await wait("The second photo is open") { !studio.isOpening }
        #expect(studio.look.plates.prefix(2).map(\.ink) == ["Leaf", "Brown"])
    }

    /// The left half of the photo, which is red.
    private nonisolated static let half = Subject(width: 90, height: 60, shares: (0..<90 * 60).map { $0 % 90 < 45 ? 255 : 0 })

    @Test func cutsOutTheSubjectOfOnePhoto() async throws {
        let studio = Studio(defaults: UserDefaults(suiteName: UUID().uuidString)!, find: { _ in Self.half })
        try await open(studio)
        let before = studio.settings
        await studio.setCutOut(true)
        #expect(studio.subjects == .found && studio.settings.isCutOut == true)
        #expect(studio.look.plates.map(\.ink) != before.look.plates.map(\.ink), "There's no blue left to print")
        try await wait("It's printed") { studio.proof?.settings == studio.settings }
        studio.undo.undo()
        #expect(studio.settings == before)
        studio.undo.redo()
        studio.open(photo)
        try await wait("The second photo is open") { !studio.isOpening }
        #expect(studio.settings.isCutOut == nil && studio.subjects == .unknown)
    }

    @Test func aPhotoWithoutASubjectStaysAsItIs() async throws {
        let studio = Studio(defaults: UserDefaults(suiteName: UUID().uuidString)!, find: { _ in nil })
        try await open(studio)
        let before = studio.settings
        await studio.setCutOut(true)
        #expect(studio.settings == before && studio.subjects == .none && studio.whyNotBehind != nil && !studio.undo.canUndo)
        studio.titlePlace = .behind
        #expect(studio.title.place == .above)
    }

    @Test func aTitleIsForOnePhotoAndItsLookForAll() async throws {
        let name = UUID().uuidString, studio = makeStudio(UserDefaults(suiteName: name)!)
        try await open(studio)
        let ink = studio.look.plates[0].ink
        studio.setTitle { $0.text = "Red and Blue"; $0.place = .across; $0.font = .futura; $0.ink = ink }
        #expect(studio.proof?.settings.title?.text == "Red and Blue")
        studio.setInk(.named("Leaf"), of: 0)
        #expect(studio.title.ink == "Leaf", "It stays on its plate")
        #expect(makeStudio(UserDefaults(suiteName: name)!).title == Title(place: .across, font: .futura))
        studio.open(photo)
        try await wait("The second photo is open") { !studio.isOpening }
        #expect(studio.title == Title(place: .across, font: .futura))
    }

    @Test func alwaysHasOneToFourInks() async throws {
        let studio = makeStudio()
        try await open(studio)
        for _ in 0..<6 { studio.addInk() }
        #expect(studio.look.plates.count == 4 && Set(studio.look.plates.map(\.ink)).count == 4 && studio.picked == 3)
        for _ in 0..<6 { studio.removeInk(0) }
        #expect(studio.look.plates.count == 1 && studio.picked == 0)
        try await wait("The print follows") { studio.proof?.settings.look == studio.look }
    }

    @Test func aBrokenPhotoLeavesThePrintAlone() async throws {
        let studio = makeStudio()
        try await open(studio)
        let settings = studio.settings
        studio.open(Data("Nothing to see".utf8))
        try await wait("It says so") { studio.problem != nil }
        #expect(studio.proof != nil && studio.settings == settings && !studio.isOpening)
    }

    @Test func theKeyboardDoesWhatThePointerDoes() async throws {
        let studio = makeStudio()
        try await open(studio)
        #expect(studio.touch(.key(nil, "1", isLarge: false)) && studio.picked == 0)
        let x = studio.look.plates[0].x
        #expect(studio.touch(.key(.rightArrow, "", isLarge: true)))
        #expect(abs(studio.look.plates[0].x - x - 0.01) < 1e-9)
        #expect(studio.touch(.key(nil, "\u{1B}", isLarge: false)) && studio.picked == nil)
        #expect(studio.touch(.key(nil, "1", isLarge: false)) && studio.picked == 0)
        #expect(studio.touch(.key(nil, "0", isLarge: false)) && studio.picked == nil)
        studio.picked = 0
        studio.change { $0.look.plates[0].x = 0.02 }
        #expect(studio.touch(.key(.delete, "\u{7F}", isLarge: false)))
        #expect(studio.look.plates[0].x == 0 && studio.look.plates[0].y == 0)
        #expect(!studio.touch(.key(nil, "x", isLarge: false)), "Other keys go on to the menus")
        #expect(studio.touch(.key(nil, " ", isLarge: false)) && studio.isPlaying)
        studio.togglePlaying()
        #expect(!studio.isPlaying)
    }

    @Test func withoutAnInkThePhotoMoves() async throws {
        let studio = makeStudio()
        try await open(studio)
        studio.picked = nil
        let look = studio.look
        studio.change { $0.format = .square }
        var sheet = try #require(studio.proof).sheet
        let left = sheet.photo.minX
        _ = studio.touch(.begin)
        _ = studio.touch(.drag(x: 0.1, y: 0))
        _ = studio.touch(.zoom(99))
        _ = studio.touch(.end)
        sheet = try #require(studio.proof).sheet
        #expect(studio.look == look && studio.settings.crop.zoom == Crop.zooms.upperBound)
        #expect(sheet.photo.minX > left) // Zoomed in, so less of it is visible.
        _ = studio.touch(.doubleClick)
        #expect(studio.settings.crop == Crop())
    }

    /// The screen can be a few steps behind, and none of them may get lost.
    @Test func everyStepOfADragCounts() async throws {
        let studio = makeStudio()
        try await open(studio)
        studio.picked = nil
        studio.change { $0.crop.zoom = 4 }
        _ = studio.touch(.begin)
        for _ in 0..<10 { _ = studio.touch(.drag(x: -0.02, y: 0)) }
        _ = studio.touch(.end)
        let sheet = try #require(studio.proof).sheet
        #expect(abs(studio.settings.crop.x - 0.5 - 0.2 / sheet.art.width * sheet.photo.width) < 1e-9)
    }

    @Test func aDragDoesNotWaitForNewInks() async throws {
        let studio = makeStudio()
        studio.open { try Photo(large) }
        try await wait("The photo is printed") { studio.proof != nil && !studio.isOpening }
        studio.setInk(.named("Leaf"), of: 0)
        #expect(studio.proof?.settings.look.plates[0].ink != "Leaf")
        _ = studio.touch(.begin)
        var steps = 0
        while studio.proof?.settings.look.plates[0].ink != "Leaf", steps < 500 {
            _ = studio.touch(.drag(x: 0.0001, y: 0))
            try await Task.sleep(for: .milliseconds(2))
            steps += 1
        }
        #expect(steps < 500, "The new ink shows up while the drag goes on")
        _ = studio.touch(.end)
        #expect(studio.proof?.settings == studio.settings)
    }

    @Test func theLastPhotoStays() async throws {
        let studio = makeStudio()
        studio.open {
            try? await Task.sleep(for: .milliseconds(400))
            return try Photo(large)
        }
        #expect(studio.isOpening, "It says that it's working while Photos fetches one")
        studio.open(photo)
        try await wait("The quick one is open") { studio.proof != nil && !studio.isOpening }
        let aspect = studio.proof?.stencils.aspect
        try await Task.sleep(for: .milliseconds(700))
        #expect(studio.proof?.stencils.aspect == aspect && aspect == 1.5)
    }

    @Test func everyChangeIsItsOwnStep() {
        let studio = makeStudio()
        for paper in ["Fog", "Kraft", "Lemon"] { studio.change { $0.look.paper = paper } }
        studio.undo.undo()
        #expect(studio.look.paper == "Kraft")
        studio.undo.undo()
        #expect(studio.look.paper == "Fog")
        studio.undo.redo()
        #expect(studio.look.paper == "Kraft")
    }

    @Test func undoForgetsAnInkThatIsGone() async throws {
        let studio = makeStudio()
        try await open(studio)
        studio.addInk()
        studio.pointedAt = 3
        studio.undo.undo()
        #expect(studio.look.plates.count == 3 && studio.pointedAt == nil)
    }
}

@Suite struct DetailsTests {
    @Test func aPlainPhotoHasNoInks() async throws {
        let studio = makeStudio()
        try await open(studio)
        studio.change { $0.look.plates[0].x = 0.1 }
        studio.togglePlaying()
        let look = studio.look
        studio.setTexture(.photo)
        try await wait("It's plain") { studio.proof?.settings.look.texture == .photo }
        #expect(studio.isPlain && !studio.isPlaying && studio.picked == nil)
        studio.togglePlaying()
        #expect(!studio.isPlaying, "Nothing would move")
        _ = studio.touch(.key(nil, "1", isLarge: false))
        #expect(studio.picked == nil)
        studio.change { $0.look.paper = "Black" }
        studio.setTexture(.dots)
        try await wait("It's printed") { studio.proof?.settings.look.texture == .dots }
        #expect(studio.look.paper == "White" && studio.look.plates == look.plates && studio.picked == look.plates.count - 1)
        studio.undo.undo()
        #expect(studio.look.paper == "Black" && studio.isPlain && studio.picked == nil)
    }

    @Test func detailsStartOverWithEachPhoto() async throws {
        let name = UUID().uuidString, studio = makeStudio(UserDefaults(suiteName: name)!)
        try await open(studio)
        let bare = try #require(studio.proof).sheet
        #expect(studio.proof?.caption == nil && !studio.shot.isKnown)
        studio.setDetails { $0.style = .line }
        #expect(studio.proof?.caption == nil && studio.proof?.sheet == bare, "This photo says nothing, so there's no empty strip")
        studio.setDetails { $0.type("Holga", for: .camera); $0.type("Neo", for: .photographer); $0.type("Home", for: .place); $0.font = .serif; $0.shown.remove(.iso) }
        #expect(studio.proof?.caption?.text == "Holga, Shot by Neo, Home" && studio.proof?.sheet != bare)
        studio.undo.undo()
        #expect(studio.proof?.caption == nil)
        studio.undo.redo()
        studio.open(photo)
        try await wait("The next photo is open") { !studio.isOpening && studio.settings.details?.typed[.camera] == nil }
        #expect(studio.details.style == .line && studio.details.typed == [.photographer: "Neo"])
        let later = makeStudio(UserDefaults(suiteName: name)!)
        #expect(later.details == studio.details && later.details.font == .serif && !later.details.shown.contains(.iso))
    }

    @Test func oldSettingsCanStillBeRead() throws {
        let old = #"{"look":{"plates":[{"ink":"Leaf","x":0,"y":0}],"paper":"Fog","texture":"dots","coarseness":0.3,"hasBorder":true,"picksInks":false},"format":"story","crop":{"x":0.5,"y":0.5,"zoom":1}}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
        #expect(settings.look.paper == "Fog" && settings.details == nil)
        // From when there was one check mark for all settings, and no fonts.
        let details = #","details":{"style":"line","showsCamera":true,"showsSettings":true,"showsDate":false,"photographer":"Neo","camera":"","place":"Home"}}"#
        let later = try JSONDecoder().decode(Settings.self, from: Data((old.dropLast() + details).utf8))
        #expect(later.look == settings.look && later.details?.style == .line && later.details?.typed == [.photographer: "Neo"] && later.details?.shown == Details().shown)
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(later)) == later)
    }

    @Test func theBarFitsTheSmallestWindow() async throws {
        let studio = makeStudio()
        try await open(studio)
        studio.change { $0.look.plates = ["Sunflower", "Burgundy", "Hot Pink", "Crimson"].map { Plate($0) }; $0.look.paper = "Newsprint" }
        for texture in Texture.allCases {
            studio.setTexture(texture)
            for picked in 0..<4 {
                studio.picked = picked
                let tight = NSHostingView(rootView: InkBar(studio: studio).bar(isTight: true).fixedSize())
                #expect(tight.fittingSize.width <= 860 - 24, "\(texture): \(tight.fittingSize.width)")
            }
        }
    }

    @Test func arrowsMoveThePhotoWhenNoInkIsPicked() async throws {
        let studio = makeStudio()
        try await open(studio)
        studio.change { $0.format = .square }
        studio.picked = nil
        let look = studio.look
        #expect(studio.touch(.key(.leftArrow, "", isLarge: true)) && studio.settings.crop.x > 0.5)
        #expect(studio.touch(.key(nil, "+", isLarge: false)) && studio.settings.crop.zoom > 1 && studio.look == look)
    }
}

@Suite struct FileTests {
    @Test func copiesAndDragsAPicture() async throws {
        let studio = makeStudio(), pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        studio.copy(to: pasteboard)
        #expect(!studio.isSaving && studio.notice == nil, "Without a print there's nothing to copy")
        try await open(studio)
        studio.copy(to: pasteboard)
        try await wait("It's copied") { studio.notice?.text == "Copied" }
        let copied = try #require(NSImage(pasteboard: pasteboard)?.representations.first)
        #expect(max(copied.pixelsWide, copied.pixelsHigh) == Export.long(.picture, .original))
        let dragged: Int = try await withCheckedThrowingContinuation { done in
            _ = studio.dragged().loadFileRepresentation(forTypeIdentifier: "public.png") { url, error in
                if let url, let picture = NSImage(contentsOf: url)?.representations.first { done.resume(returning: max(picture.pixelsWide, picture.pixelsHigh)) }
                else { done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
            }
        }
        #expect(dragged == Export.long(.picture, .original))
    }

    @Test func saysPrintingUntilEverythingIsDone() async throws {
        let studio = makeStudio(), pasteboard = NSPasteboard.withUniqueName(), place = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
        defer { pasteboard.releaseGlobally(); try? FileManager.default.removeItem(at: place) }
        try await open(studio)
        studio.save(.video, to: place)
        studio.copy(to: pasteboard)
        while !FileManager.default.fileExists(atPath: place.path), studio.problem == nil {
            try #require(studio.isSaving, "The copy is done first, and the video isn't")
            try await Task.sleep(for: .milliseconds(5))
        }
        try await wait("Both are done") { !studio.isSaving }
        #expect(FileManager.default.fileExists(atPath: place.path) && pasteboard.data(forType: .png) != nil && studio.problem == nil)
    }

    @Test func aNewFileTakesThePlaceOfTheOldOne() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), place = folder.appending(path: "Print.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for text in ["one", "two"] {
            let work = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: work.appending(path: "a.png"))
            try Studio.move(work.appending(path: "a.png"), to: place)
            #expect(try String(contentsOf: place, encoding: .utf8) == text && !FileManager.default.fileExists(atPath: work.path))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Print.png"])
    }
}

@Suite struct WordmarkTests {
    @Test("The name is there whatever came last", arguments: Texture.allCases)
    func isAlwaysPrinted(_ texture: Texture) {
        for paper in Paper.all + Paper.dark {
            let look = CoverView.look(after: Look([Plate("Blue")], paper: paper.name, texture: texture), Plate(""))
            #expect(look.texture != .photo && !Paper.named(look.paper).isDark && look.plates.map(\.ink) == ["Blue", "Hot Pink"])
        }
    }

    @Test("The name fits every window", arguments: [1.0, 1.43, 1.8, 2.6])
    func fits(_ shape: Double) throws {
        for layer in Wordmark.layers(shape: shape, long: 400) {
            let bytes = try #require(layer.data).assumingMemoryBound(to: UInt8.self)
            func isInked(_ x: Int, _ y: Int) -> Bool { bytes[y * layer.bytesPerRow + x] > 0 }
            #expect((0..<layer.height).allSatisfy { !isInked(0, $0) && !isInked(layer.width - 1, $0) } && (0..<layer.width).allSatisfy { !isInked($0, 0) })
            #expect((0..<layer.width).contains { x in (0..<layer.height).contains { isInked(x, $0) } })
        }
    }
}
