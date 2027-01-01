import CoreGraphics
import Foundation
import ImageIO
import MisprintPress
import UniformTypeIdentifiers

// Developer tool.
//
//   MisprintRender print <photo> <picture.png> <style> <coarseness> <paper> <size> <pixels> [ink[:x:y] ...]
//       Prints a photo. Without inks, Misprint picks three.
//   MisprintRender details <photo> <folder>
//       Prints a photo with its camera details in every size and font.
//   MisprintRender titles <photo> <folder> <words>
//       Prints a photo with a title in every place and size, and its subject on its own.
//   MisprintRender pictures <folder>
//       Makes the prints for the README, from a drawing.
//   MisprintRender icon <folder.iconset>
//       Draws the app's icon in every size. Then: iconutil -c icns <folder.iconset> -o Support/Misprint.icns
//   MisprintRender installer <picture.png>
//       Prints what's behind the icons in the installer's window.
//   MisprintRender time <photo>
//       Measures every step from the file to the print.
//   MisprintRender looks <photo> <folder>
//       Prints a photo in every look that comes with Misprint, and saves the first one as a video and a GIF.

func save(_ image: CGImage, _ url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { fatalError("Can't write \(url.path)") }
}

func explain() -> Never {
    print("Usage: MisprintRender print <photo> <picture.png> <style, such as grain> <coarseness> <paper> <size> <pixels> [ink[:x:y] ...]\n       MisprintRender looks <photo> <folder>\n       MisprintRender time <photo>\n       MisprintRender details <photo> <folder>\n       MisprintRender titles <photo> <folder> <words>\n       MisprintRender pictures <folder>\n       MisprintRender icon <folder.iconset>\n       MisprintRender installer <picture.png>")
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "print" where arguments.count >= 8:
    guard let texture = Texture(rawValue: arguments[3]), let coarseness = Double(arguments[4]), let format = Format(rawValue: arguments[6]), let long = Int(arguments[7]) else { explain() }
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
case "details" where arguments.count == 3:
    let press = try Press(), photo = try Photo(URL(filePath: arguments[1])), loaded = try press.load(photo), folder = URL(filePath: arguments[2])
    var shot = photo.shot
    if !shot.isKnown {
        // Most sample pictures don't say how they were taken.
        (shot.maker, shot.camera, shot.iso, shot.focalLength, shot.correction, shot.aperture, shot.time, shot.date) = ("Apple", "iPhone 17 Pro", "ISO 250", "24 mm", "0 ev", "f/1.78", "1/121 s", .now)
    }
    for (style, texture, paper) in [(Details.Style.centered, Texture.photo, "White"), (.centered, .grain, "Natural"), (.line, .photo, "Black"), (.line, .grain, "Natural"), (.card, .photo, "White"), (.card, .grain, "Natural")] {
        var details = Details(style: style), look = NamedLook.included[0].look
        if style != .centered { details.type("Your Name", for: .photographer); details.type("Le Havre, France", for: .place) }
        (look.texture, look.paper) = (texture, paper)
        let caption = Caption(details, for: shot), stencils = try press.split(loaded, for: look)
        for format in Format.allCases {
            let sheet = Sheet(photo: photo.aspect, format: format, caption: caption)
            save(try press.picture(stencils, look, on: sheet, caption: caption, long: 1350), folder.appending(path: "\(style)-\(texture)-\(paper)-\(format).png"))
        }
    }
    // Every font, once with little and once with everything.
    var plain = NamedLook.included[0].look
    (plain.texture, plain.paper) = (.photo, "White")
    let stencils = try press.split(loaded, for: plain)
    for font in Typeface.allCases {
        for isFull in [false, true] {
            var details = Details(style: .centered)
            details.font = font
            if isFull {
                details.shown = Set(Details.Item.allCases)
                details.type("Your Name", for: .photographer)
                details.type("Le Havre, France", for: .place)
            }
            let caption = Caption(details, for: shot)
            save(try press.picture(stencils, plain, on: Sheet(photo: photo.aspect, caption: caption), caption: caption, long: 1350), folder.appending(path: "font-\(font)\(isFull ? "-full" : "").png"))
        }
    }
case "titles" where arguments.count == 4:
    let press = try Press(), photo = try Photo(URL(filePath: arguments[1])), loaded = try press.load(photo), folder = URL(filePath: arguments[2])
    let subject = try await Subject(in: photo.small(Subject.longest)), mask = try subject.map { try press.load($0) }
    if subject == nil { print("No clear subject.") }
    for isCutOut in [false, true] where subject != nil || !isCutOut {
        let source = try isCutOut ? subject!.cut(photo.small(480)) : photo
        let inks = source.inks(count: 3, on: .named("Natural")).enumerated().map { Plate($1.name, x: [0, 0.004, -0.003][$0], y: [0, 0.003, 0.002][$0]) }
        for (texture, paper) in [(Texture.grain, "Natural"), (.screenprint, "Natural"), (.photo, "White"), (.photo, "Black")] {
            let look = Look(inks, paper: paper, texture: texture), stencils = try press.split(loaded, for: look, mask: mask, isCutOut: isCutOut)
            for place in Title.Place.allCases {
                let title = Title(arguments[3], place: place)
                for format in Format.allCases {
                    let sheet = Sheet(photo: photo.aspect, format: format, title: title)
                    save(try press.picture(stencils, look, on: sheet, title: title, long: 900), folder.appending(path: "\(isCutOut ? "cut" : "full")-\(texture)-\(paper)-\(place)-\(format).png"))
                }
            }
        }
    }
case "pictures" where arguments.count == 2:
    let press = try Press(), photo = try Photo.stillLife(), loaded = try press.load(photo), folder = URL(filePath: arguments[1])
    save(photo.image, folder.appending(path: "photo.png"))
    func jpeg(_ image: CGImage, _ name: String) {
        let file = CGImageDestinationCreateWithURL(folder.appending(path: name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { fatalError("Can't write \(name)") }
    }
    let plates = [Plate("Blue"), Plate("Hot Pink", x: 0.006, y: 0.004), Plate("Yellow", x: -0.004, y: 0.003)]
    for texture in Texture.allCases where texture != .photo {
        let look = Look(plates, texture: texture, coarseness: 0.6)
        jpeg(try press.picture(press.split(loaded, for: look), look, on: Sheet(photo: photo.aspect), long: 900), "\(texture).jpg")
    }
    // One ink is dragged away and comes back.
    let look = Look(plates, coarseness: 0.75), stencils = try press.split(loaded, for: look), count = 24
    try Export.gif((0..<count).map { number in
        let away = (1 - cos(Double(number) / Double(count) * 2 * .pi)) / 2
        var moved = look
        moved.plates[1].move(x: away * 0.11, y: away * 0.06)
        return try press.picture(stencils, moved, on: Sheet(photo: photo.aspect), long: 640)
    }).write(to: folder.appending(path: "drag.gif"))
    for (style, texture, paper) in [(Details.Style.centered, Texture.photo, "White"), (.line, .photo, "White"), (.card, .photo, "Black")] {
        var details = Details(style: style), look = look
        if style != .centered { details.type("Your Name", for: .photographer); details.type("Your Town", for: .place) }
        (look.texture, look.paper) = (texture, paper)
        let caption = Caption(details, for: photo.shot)
        jpeg(try press.picture(press.split(loaded, for: look), look, on: Sheet(photo: photo.aspect, caption: caption), caption: caption, long: 1100), "details-\(style).jpg")
    }
    guard let subject = try await Subject(in: photo.small(Subject.longest)) else { fatalError("This Mac can't find the fruit.") }
    let mask = try press.load(subject)
    for (name, place, texture, isCutOut) in [("title-above", Title.Place.above, Texture.grain, false), ("title-across", .across, .smooth, false), ("title-behind", .behind, .screenprint, false), ("subject", .behind, .grain, true)] {
        var look = Look(plates, texture: texture, coarseness: 0.5)
        if isCutOut { look.plates = [Plate("Teal"), Plate("Hot Pink", x: 0.003, y: 0.002), Plate("Yellow", x: -0.003)] }
        let title = Title("Fresh Fruit", place: place, font: place == .across ? .futura : .helvetica, ink: place == .above ? "Hot Pink" : nil)
        jpeg(try press.picture(press.split(loaded, for: look, mask: mask, isCutOut: isCutOut), look, on: Sheet(photo: photo.aspect, format: .portrait, crop: Crop(x: 0.44), title: title), title: title, long: 1100), "\(name).jpg")
    }
case "icon" where arguments.count == 2:
    // A folder that iconutil turns into the .icns file.
    let press = try Press(), folder = URL(filePath: arguments[1])
    for size in [16, 32, 128, 256, 512] {
        save(try icon(press, pixels: size), folder.appending(path: "icon_\(size)x\(size).png"))
        save(try icon(press, pixels: size * 2), folder.appending(path: "icon_\(size)x\(size)@2x.png"))
    }
case "installer" where arguments.count == 2: save(try installer(Press()), URL(filePath: arguments[1]))
case "time" where arguments.count == 2:
    func time<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let started = ContinuousClock.now, result = try work()
        print(name.padding(toLength: 34, withPad: " ", startingAt: 0), String(format: "%7.1f ms", (ContinuousClock.now - started) / .milliseconds(1)))
        return result
    }
    let press = try time("Start the press") { try Press() }
    let photo = try time("Read the photo") { try Photo(URL(filePath: arguments[1])) }
    let small = try time("Make a small copy") { try photo.small(480) }
    let middle = try photo.small(Subject.longest), started = ContinuousClock.now
    var subject = try await Subject(in: middle)
    if subject == nil { subject = try await Subject(in: Photo.stillLife()) }
    print("Find the subject", String(format: "%.1f ms", (ContinuousClock.now - started) / .milliseconds(1)))
    let loaded = try time("Give it to the GPU") { _ = try press.load(small); return try press.load(photo) }
    for count in 2...4 { _ = time("Pick \(count) inks") { photo.inks(count: count, on: .named("Natural")) } }
    for texture in Texture.allCases {
        let look = NamedLook(texture.title, Look([Plate("Blue"), Plate("Hot Pink"), Plate("Yellow")], texture: texture, coarseness: 0.4))
        let stencils = try time("Split for \(look.name)") { try press.split(loaded, for: look.look) }, sheet = Sheet(photo: photo.aspect), long = Int(min(3200, 2000 * max(sheet.paper.width / sheet.paper.height, 1))) // What fits a 16-inch MacBook Pro.
        let times = try (0..<60).map { _ in try press.printingTime(stencils, look.look, on: sheet, long: long) }.sorted()
        var details = Details(style: .card)
        for (item, text) in [(Details.Item.camera, "Any Camera"), (.photographer, "Somebody"), (.place, "Somewhere")] { details.type(text, for: item) }
        let caption = Caption(details, for: photo.shot), card = try (0..<60).map { _ in try press.printingTime(stencils, look.look, on: sheet, caption: caption, long: long) }.sorted()
        print("  the same with a card".padding(toLength: 34, withPad: " ", startingAt: 0), String(format: "%7.2f ms of GPU time, slowest %.2f", card[30] * 1000, card[59] * 1000))
        print("Print \(look.name), \(long) pixels".padding(toLength: 34, withPad: " ", startingAt: 0), String(format: "%7.2f ms of GPU time, slowest %.2f", times[30] * 1000, times[59] * 1000))
    }
    let title = Title("Anything at all", place: .behind), look = NamedLook.included[0].look, mask = try time("Load a subject") { try press.load(subject!) }, sheet = Sheet(photo: photo.aspect, title: title)
    let stencils = try time("Split only the subject") { try press.split(loaded, for: look, mask: mask, isCutOut: true) }
    let first = try time("Draw a title") { try press.headline(title, look, stencils, on: sheet, width: 2000) }
    _ = try time("Draw it again") { try press.headline(title, look, stencils, on: sheet, width: 2000, reusing: first) }
    let titled = try (0..<60).map { _ in try press.printingTime(stencils, look, on: sheet, title: title, long: 2000) }.sorted()
    print("Print it with a title", String(format: "%7.2f ms of GPU time", titled[30] * 1000))
    _ = try time("Save a picture of 3840 pixels") { try Export.png(press.picture(press.split(loaded, for: NamedLook.included[0].look), NamedLook.included[0].look, on: Sheet(photo: photo.aspect), long: 3840)) }
default: explain()
}
