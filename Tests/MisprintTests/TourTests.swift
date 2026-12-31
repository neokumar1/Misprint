import AppKit
import Foundation
import MisprintPress
import Testing
@testable import Misprint

private func wait(_ what: Comment, until isDone: () -> Bool) async throws {
    for _ in 0..<500 where !isDone() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(isDone(), what)
}

@Suite struct TourTests {
    let defaults = UserDefaults(suiteName: UUID().uuidString)!

    private func makeTour(isTrial: Bool = false) -> Tour { Tour(Studio(defaults: defaults), defaults: defaults, isTrial: isTrial) }

    @Test func doingWhatTheCardSaysTicksItOff() async throws {
        let tour = makeTour()
        await tour.begin()
        let sample = try #require(tour.sample)
        #expect(tour.studio === sample && sample.proof != nil && tour.step == .ink && !tour.isDone)
        #expect(sample.look.plates[try #require(sample.picked)].ink == "Hot Pink", "The card says that it's the pink ink")

        // Changing a colour isn't dragging, and a drag only counts once it's over.
        sample.change { $0.look.paper = "Fog" }
        #expect(!tour.isDone)
        _ = sample.touch(.begin)
        _ = sample.touch(.drag(x: 0.05, y: 0.02))
        #expect(!tour.isDone)
        _ = sample.touch(.end)
        #expect(tour.isDone)

        tour.next()
        #expect(tour.step == .look && !tour.isDone, "The paper was changed before this step")
        sample.setInk(.named("Teal"), of: 0)
        #expect(tour.isDone)

        tour.next()
        #expect(tour.step == .details && !tour.isDone)
        sample.setDetails { $0.font = .serif }
        #expect(!tour.isDone, "Without a layout there's nothing to see")
        sample.setDetails { $0.style = .centered }
        #expect(tour.isDone)
        try await wait("The fruit has camera details to show") { sample.proof?.caption?.text.contains("Any Camera") == true }

        tour.next()
        #expect(tour.step == .save && !tour.isDone)
        sample.copy(to: .withUniqueName())
        try await wait("The copy is ready") { tour.isDone }

        tour.next()
        #expect(tour.sample == nil && !tour.isNew)
    }

    @Test func continueAlwaysWorks() async {
        let tour = makeTour()
        await tour.begin()
        for step in Tour.Step.allCases {
            #expect(tour.step == step && !tour.isDone)
            tour.next()
        }
        #expect(tour.sample == nil && tour.studio === tour.own)
    }

    @Test func itChangesNothingOfYours() async throws {
        let tour = makeTour(), own = tour.own.settings
        tour.own.saveLook(named: "Mine")
        let settings = defaults.data(forKey: "settings"), looks = defaults.data(forKey: "looks")
        await tour.begin()
        let sample = try #require(tour.sample)
        sample.change { $0.look.paper = "Fog"; $0.format = .square }
        sample.saveLook(named: "Not mine")
        tour.finish()
        #expect(tour.own.settings == own && tour.own.savedLooks.map(\.name) == ["Mine"])
        #expect(defaults.data(forKey: "settings") == settings && defaults.data(forKey: "looks") == looks)
    }

    @Test func newcomersSeeItOnce() async {
        let first = makeTour()
        #expect(first.isNew)
        first.finish()
        #expect(!first.isNew && !makeTour().isNew)
    }

    /// Whoever tries it in the installer is still new when the copy in Applications is opened.
    @Test func theInstallerDoesNotCount() {
        let trial = makeTour(isTrial: true)
        trial.finish()
        #expect(!trial.isNew && makeTour().isNew)
    }

    @Test func aPhotoOfYourOwnEndsIt() async throws {
        let tour = makeTour()
        await tour.begin()
        tour.studio.open { try .stillLife() }
        #expect(tour.sample == nil)
        try await wait("It's in the own studio") { tour.own.proof != nil }
        #expect(tour.own.settings.format == .original)
    }

    @Test func aFileIsFinishedAfterTheTour() async throws {
        let tour = makeTour(), place = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: place) }
        await tour.begin()
        tour.sample?.togglePlaying()
        let sample = try #require(tour.sample)
        sample.save(.gif, to: place)
        #expect(sample.isSaving)
        tour.finish()
        #expect(tour.own.isSaving, "Quitting has to wait for it")
        try await wait("The file is there") { !tour.own.isSaving }
        #expect(tour.own.notice?.file == place && FileManager.default.fileExists(atPath: place.path))
        #expect(!sample.isPlaying)
    }
}

@Suite struct InstallerCleanupTests {
    @Test func aCopyInTheInstallerIsNotInstalled() {
        for (path, isReadOnly, isInstaller) in [
            ("/Applications/Misprint.app", false, false),
            ("/Users/someone/Applications/Misprint.app", false, false),
            ("/Volumes/Misprint/Misprint.app", true, true),
            ("/Volumes/My Disk/Applications/Misprint.app", false, false),
            ("/private/var/folders/xy/T/AppTranslocation/0-1/d/Misprint.app", true, true),
        ] {
            #expect(InstallerCleanup.isInstaller(URL(filePath: path), isReadOnly: isReadOnly) == isInstaller, "\(path)")
        }
    }

    /// What hdiutil says about four images: Misprint's, a simulator's, one that's open but has nothing to show, and one from a server.
    @Test func onlyOpenDiskImagesCanBeInstallers() throws {
        let list: [String: Any] = ["images": [
            ["image-path": "/Users/someone/Downloads/Misprint 2.dmg", "system-entities": [["dev-entry": "/dev/disk4"], ["dev-entry": "/dev/disk5s1", "mount-point": "/Volumes/Misprint 1"]]],
            ["image-path": "/Library/Developer/iOS.simruntime/iOS.asif", "system-entities": [["mount-point": "/Library/Developer/iOS"]]],
            ["image-path": "/Users/someone/Downloads/Other.dmg", "system-entities": [["dev-entry": "/dev/disk7"]]],
            ["image-path": "https://example.com/Remote.dmg", "system-entities": [["mount-point": "/Volumes/Remote"]]],
        ]]
        let data = try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
        #expect(InstallerCleanup.installers(in: data) == [.init(image: URL(filePath: "/Users/someone/Downloads/Misprint 2.dmg"), disk: URL(filePath: "/Volumes/Misprint 1"))])
        #expect(InstallerCleanup.installers(in: Data("nonsense".utf8)).isEmpty)
    }

    /// With two small images of its own: one holds this copy, the other an older one.
    @Test @concurrent nonisolated func onlyThisVersionsInstallerIsFoundAndClosed() async throws {
        let files = FileManager.default, folder = files.temporaryDirectory.appending(path: UUID().uuidString), app = folder.appending(path: "Misprint.app")
        defer { try? files.removeItem(at: folder) }
        func hdiutil(_ arguments: [String]) throws {
            let tool = try Process.run(URL(filePath: "/usr/bin/hdiutil"), arguments: arguments)
            tool.waitUntilExit()
            try #require(tool.terminationStatus == 0)
        }
        func program(_ app: URL, _ text: String, _ date: Date) throws {
            try files.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
            let file = app.appending(path: "Contents/MacOS/Misprint")
            try Data(text.utf8).write(to: file)
            try files.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        let made = Date(timeIntervalSince1970: 1_790_000_000.4)
        try program(app, "this one", made)
        for (name, date) in [("new", made), ("old", made - 86400)] {
            let contents = folder.appending(path: "\(name) contents"), disk = folder.appending(path: name), image = folder.appending(path: "\(name).dmg").path
            try program(contents.appending(path: "Misprint.app"), "this one", date)
            try files.createDirectory(at: disk, withIntermediateDirectories: true)
            try hdiutil(["create", "-quiet", "-fs", "HFS+", "-srcfolder", contents.path, image])
            try hdiutil(["attach", "-quiet", "-nobrowse", "-noautoopen", "-mountpoint", disk.path, image])
        }
        defer { try? hdiutil(["detach", "-quiet", "-force", folder.appending(path: "old").path]) }
        // macOS may put "/private" in front of the folder.
        let open = await InstallerCleanup.openImages().filter { $0.image.path.contains(folder.lastPathComponent) }
        #expect(open.count == 2)
        let matching = open.filter { InstallerCleanup.isSame($0.disk.appending(path: "Misprint.app"), app) }
        #expect(matching.map(\.image.lastPathComponent) == ["new.dmg"])
        try await InstallerCleanup.close(try #require(matching.first))
        #expect(await !InstallerCleanup.openImages().contains(matching[0]))
        #expect(files.fileExists(atPath: matching[0].image.path), "Only its owner throws it away")
    }
}
