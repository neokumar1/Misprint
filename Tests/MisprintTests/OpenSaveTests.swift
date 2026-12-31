import AppKit
import Foundation
import MisprintPress
import Testing
@testable import Misprint

private func makeStudio() -> Studio { Studio(defaults: UserDefaults(suiteName: UUID().uuidString)!) }

private func png(_ width: Int, _ height: Int, _ paint: (CGContext) -> Void) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    paint(context)
    return try! Export.png(context.makeImage()!)
}

private let redAndBlue: Data = png(90, 60) { context in
    context.setFillColor(CGColor(srgbRed: 0.9, green: 0.2, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 45, height: 60))
    context.setFillColor(CGColor(srgbRed: 0.1, green: 0.3, blue: 0.7, alpha: 1)); context.fill(CGRect(x: 45, y: 0, width: 45, height: 60))
}

private let greenAndGold: Data = png(80, 80) { context in
    context.setFillColor(CGColor(srgbRed: 0.2, green: 0.7, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 40, height: 80))
    context.setFillColor(CGColor(srgbRed: 0.95, green: 0.8, blue: 0.1, alpha: 1)); context.fill(CGRect(x: 40, y: 0, width: 40, height: 80))
}

private func wait(_ what: Comment, until isDone: () -> Bool) async throws {
    for _ in 0..<500 where !isDone() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(isDone(), what)
}

private func names(of photo: Data, like studio: Studio) throws -> [String] {
    try Photo(photo).small(480).inks(count: studio.look.plates.count, on: .named(studio.look.paper)).map(\.name)
}

@Suite struct OpenSaveTests {
    @Test func aLateWandLeavesTheNextPhotoAlone() async throws {
        let studio = makeStudio()
        studio.open(redAndBlue)
        try await wait("The first photo is printed") { studio.proof != nil && !studio.isOpening }
        studio.setInk(.named("Leaf"), of: 0)
        studio.setInk(.named("Brown"), of: 1)
        studio.setInk(.named("Gold"), of: 2)
        let held = studio.look.plates.map(\.ink)
        let first = try names(of: redAndBlue, like: studio), second = try names(of: greenAndGold, like: studio)
        try #require(first != held && first != second)

        studio.pickInksForPhoto()
        studio.open(greenAndGold)
        try await wait("The second photo is open") { studio.proof != nil && !studio.isOpening }
        try await Task.sleep(for: .milliseconds(800))
        #expect(studio.look.plates.map(\.ink) != first)
        #expect(studio.look.plates.map(\.ink) == held || studio.look.plates.map(\.ink) == second)
    }

    @Test func aDroppedPictureKeepsTheRealError() async throws {
        let studio = makeStudio()
        #expect(studio.open([NSItemProvider()]))
        try await wait("The drop says what went wrong") { studio.problem != nil }
        #expect(studio.problem != Photo.Problem.unreadable.localizedDescription)
        #expect(studio.proof == nil)
    }

    @Test func copyAndSaveStillWriteThePrint() async throws {
        let studio = makeStudio(), pasteboard = NSPasteboard.withUniqueName(), place = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        defer { pasteboard.releaseGlobally(); try? FileManager.default.removeItem(at: place) }
        studio.open(redAndBlue)
        try await wait("The photo is printed") { studio.proof != nil && !studio.isOpening }
        studio.copy(to: pasteboard)
        try await wait("It's copied") { studio.notice?.text == "Copied" }
        #expect(pasteboard.data(forType: .png) != nil)
        studio.save(.picture, to: place)
        try await wait("It's saved") { studio.notice?.text == "Saved" }
        #expect(FileManager.default.fileExists(atPath: place.path) && studio.problem == nil)
    }
}
