import CoreGraphics
import Foundation
import ImageIO
import MisprintPress
import UniformTypeIdentifiers

// Developer tool. swift run -c release MisprintRender looks <photo> <folder>

func save(_ image: CGImage, _ url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { fatalError("Can't write \(url.path)") }
}

let arguments = CommandLine.arguments.dropFirst()
guard arguments.first == "looks", arguments.count == 3 else {
    print("Usage: MisprintRender looks <photo> <folder>")
    exit(1)
}
let press = try Press(), photo = try Photo(URL(filePath: arguments[arguments.startIndex + 1])), folder = URL(filePath: arguments[arguments.startIndex + 2])
let loaded = try press.load(photo)
for count in 1...4 {
    let started = Date.now, inks = photo.inks(count: count, on: .named("Natural"))
    print(count, "inks:", inks.map(\.name).joined(separator: ", "), String(format: "%.0f ms", Date.now.timeIntervalSince(started) * 1000))
    for texture in Texture.allCases {
        let look = Look(inks.map { Plate($0.name) }, texture: texture)
        save(try press.picture(press.split(loaded, for: look), look, on: Sheet(photo: photo.aspect), long: 1400), folder.appending(path: "\(count)-\(texture.rawValue).png"))
    }
}
