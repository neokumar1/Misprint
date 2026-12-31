import CoreGraphics
import Foundation
import ImageIO
import MisprintPress
import UniformTypeIdentifiers

// Developer tool.
//
//   MisprintRender print <photo> <picture.png> <grain|dots|dither> <coarseness> <paper> <size> <pixels> [ink[:x:y] ...]
//       Prints a photo. Without inks, Misprint picks three.

func save(_ image: CGImage, _ url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { fatalError("Can't write \(url.path)") }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "print" where arguments.count >= 8:
    guard let texture = Texture(rawValue: arguments[3]), let coarseness = Double(arguments[4]), let format = Format(rawValue: arguments[6]), let long = Int(arguments[7]) else { fallthrough }
    let press = try Press(), photo = try Photo(URL(filePath: arguments[1])), paper = arguments[5]
    var plates = arguments.dropFirst(8).map { text in
        let parts = text.split(separator: ":")
        return Plate(String(parts[0]), x: parts.count > 2 ? Double(parts[1])! : 0, y: parts.count > 2 ? Double(parts[2])! : 0)
    }
    if plates.isEmpty { plates = photo.inks(count: 3, on: .named(paper)).map { Plate($0.name) } }
    let look = Look(plates, paper: paper, texture: texture, coarseness: coarseness)
    save(try press.picture(press.split(press.load(photo), for: look), look, on: Sheet(photo: photo.aspect, format: format), long: long), URL(filePath: arguments[2]))
    print(plates.map(\.ink).joined(separator: ", "))
default:
    print("Usage: MisprintRender print <photo> <picture.png> <grain|dots|dither> <coarseness> <paper> <size> <pixels> [ink[:x:y] ...]")
    exit(1)
}
