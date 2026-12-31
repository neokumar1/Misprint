import AppKit
import Foundation
import MisprintPress
import Testing
@testable import Misprint

private func makeStudio() -> Studio { Studio(defaults: UserDefaults(suiteName: UUID().uuidString)!) }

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

@Suite struct OpenSaveTests {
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
        studio.open(photo)
        try await wait("The photo is printed") { studio.proof != nil && !studio.isOpening }
        studio.copy(to: pasteboard)
        try await wait("It's copied") { studio.notice?.text == "Copied" }
        #expect(pasteboard.data(forType: .png) != nil)
        studio.save(.picture, to: place)
        try await wait("It's saved") { studio.notice?.text == "Saved" }
        #expect(FileManager.default.fileExists(atPath: place.path) && studio.problem == nil)
    }
}
