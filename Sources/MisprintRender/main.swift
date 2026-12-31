import CoreGraphics
import Foundation
import ImageIO
import MisprintPress
import UniformTypeIdentifiers

// Developer tool.
//
//   MisprintRender print <photo> <picture.png> <grain|dots|dither> <coarseness> <paper> <size> <pixels> [ink[:x:y] ...]
//       Prints a photo. Without inks, Misprint picks three.
//   MisprintRender looks <photo> <folder>
//       Prints a photo in every look that comes with Misprint, and saves the first one as a video and a GIF.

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
case "looks" where arguments.count == 3:
    let press = try Press(), photo = try press.load(Photo(URL(filePath: arguments[1]))), folder = URL(filePath: arguments[2]), sheet = Sheet(photo: photo.aspect, format: .portrait)
    for named in NamedLook.included { save(try press.picture(press.split(photo, for: named.look), named.look, on: sheet, long: 1350), folder.appending(path: "\(named.name).png")) }
    let look = NamedLook.included[0].look, stencils = try press.split(photo, for: look)
    for kind in [Export.Kind.video, .gif] {
        let started = Date.now, file = try await Export.file(kind, press, stencils, look, on: sheet, long: Export.long(kind, .portrait), named: "Loop")
        print(file.lastPathComponent, String(format: "%.1f s, %.1f MB", Date.now.timeIntervalSince(started), Double(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize!) / 1e6))
        let place = folder.appending(path: file.lastPathComponent)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.moveItem(at: file, to: place)
    }
default:
    print("Usage: MisprintRender print <photo> <picture.png> <grain|dots|dither> <coarseness> <paper> <size> <pixels> [ink[:x:y] ...]\n       MisprintRender looks <photo> <folder>")
    exit(1)
}
