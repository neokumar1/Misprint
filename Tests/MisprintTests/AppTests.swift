import AppKit
import Foundation
import MisprintPress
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
        let start = studio.settings, sheet = try #require(studio.proof).sheet
        #expect(studio.touch(.begin, on: sheet))
        for _ in 0..<30 { _ = studio.touch(.drag(x: 0.002, y: 0.001), on: sheet) }
        #expect(studio.touch(.end, on: sheet))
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
        let sheet = try #require(studio.proof).sheet
        _ = studio.touch(.begin, on: sheet)
        _ = studio.touch(.end, on: sheet)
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
        let sheet = try #require(studio.proof).sheet
        #expect(studio.touch(.key(nil, "1", isLarge: false), on: sheet) && studio.picked == 0)
        let x = studio.look.plates[0].x
        #expect(studio.touch(.key(.rightArrow, "", isLarge: true), on: sheet))
        #expect(abs(studio.look.plates[0].x - x - 0.01) < 1e-9)
        #expect(studio.touch(.key(nil, "\u{1B}", isLarge: false), on: sheet) && studio.picked == nil)
        #expect(!studio.touch(.key(nil, "x", isLarge: false), on: sheet), "Other keys go on to the menus")
        #expect(studio.touch(.key(nil, " ", isLarge: false), on: sheet) && studio.isPlaying)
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
        _ = studio.touch(.begin, on: sheet)
        _ = studio.touch(.drag(x: 0.1, y: 0), on: sheet)
        _ = studio.touch(.zoom(99), on: sheet)
        _ = studio.touch(.end, on: sheet)
        sheet = try #require(studio.proof).sheet
        #expect(studio.look == look && studio.settings.crop.zoom == Crop.zooms.upperBound)
        #expect(sheet.photo.minX > left) // Zoomed in, so less of it is visible.
        _ = studio.touch(.doubleClick, on: sheet)
        #expect(studio.settings.crop == Crop())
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
