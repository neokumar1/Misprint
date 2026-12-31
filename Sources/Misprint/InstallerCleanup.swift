import AppKit

/// Gets people out of the installer: first into the Applications folder, and then it offers to clean up.
///
/// macOS keeps Misprint out of everyone's files, so it can't move the disk image to the Trash itself. It closes it and
/// selects the file in Finder. It asks once for each version, and only about an image that's open and holds this very version.
enum InstallerCleanup {
    nonisolated struct Installer: Equatable, Sendable {
        /// The file someone downloaded.
        var image: URL
        /// Where macOS shows what's in it.
        var disk: URL
    }

    /// Whether this copy is still in its installer. macOS may run it from a hidden place then. A disk that can be written to is somebody's own.
    static func isInstaller(_ app: URL, isReadOnly: Bool? = nil) -> Bool {
        if app.path.contains("/AppTranslocation/") { return true }
        return app.path.hasPrefix("/Volumes/") && isReadOnly ?? ((try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false)
    }

    /// Someone who opens it right there is asked to install it first.
    static func askToInstall() {
        guard isInstaller(Bundle.main.bundleURL) else { return }
        let alert = NSAlert()
        alert.messageText = "First, move Misprint to Applications"
        alert.informativeText = "This copy is still in the installer. Drag Misprint onto the Applications folder there, and then open it from Applications."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Use It Here").keyEquivalent = "\u{1b}"
        if alert.runModal() == .alertFirstButtonReturn { NSApp.terminate(nil) }
    }

    static func offer(_ defaults: UserDefaults = .standard) async {
        let app = Bundle.main.bundleURL, version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard !isInstaller(app), defaults.string(forKey: "cleanedUpAfter") != version, let installer = await find(app), defaults.string(forKey: "cleanedUpAfter") != version else { return }
        defaults.set(version, forKey: "cleanedUpAfter")
        guard await ask(about: installer) else { return }
        // If something still uses it, the file can go to the Trash all the same.
        try? await close(installer)
        NSWorkspace.shared.activateFileViewerSelecting([installer.image])
    }

    private static func ask(about installer: Installer) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "Move the Misprint installer to the Trash?"
        alert.informativeText = "You don’t need “\(installer.image.lastPathComponent)” anymore. Misprint can’t delete files itself, so it selects the installer in Finder. Press ⌘⌫ there."
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "Keep").keyEquivalent = "\u{1b}"
        NSApp.activate()
        // Asked from inside a task, the question would hold up all the others, such as a photo that's being opened.
        return await withCheckedContinuation { answer in
            RunLoop.main.perform { MainActor.assumeIsolated { answer.resume(returning: alert.runModal() == .alertFirstButtonReturn) } }
        }
    }

    /// The image this copy came from.
    @concurrent private static func find(_ app: URL) async -> Installer? {
        // Nearly always there's none, and then this is all it takes.
        let disks = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
        guard disks.contains(where: { isSame($0.appending(path: "Misprint.app"), app) }) else { return nil }
        return await openImages().first { isSame($0.disk.appending(path: "Misprint.app"), app) }
    }

    /// The sandbox doesn't let Misprint read the other copy, but its size and its date stay the same when it's dragged to Applications.
    nonisolated static func isSame(_ one: URL, _ other: URL) -> Bool {
        func program(_ app: URL) -> [FileAttributeKey: Any]? { try? FileManager.default.attributesOfItem(atPath: app.appending(path: "Contents/MacOS/Misprint").path) }
        guard let one = program(one), let other = program(other), let date = one[.modificationDate] as? Date, let otherDate = other[.modificationDate] as? Date else { return false }
        // The installer's disk only knows full seconds.
        return one[.size] as? Int == other[.size] as? Int && abs(date.timeIntervalSince(otherDate)) < 2
    }

    @concurrent static func openImages() async -> [Installer] {
        let list = Process(), output = Pipe()
        list.executableURL = URL(filePath: "/usr/bin/hdiutil")
        list.arguments = ["info", "-plist"]
        list.standardOutput = output
        list.standardError = FileHandle.nullDevice
        guard (try? list.run()) != nil, let found = try? output.fileHandleForReading.readToEnd() else { return [] }
        list.waitUntilExit()
        return installers(in: found)
    }

    /// The open disk images in what `hdiutil info -plist` says.
    nonisolated static func installers(in list: Data) -> [Installer] {
        let list = try? PropertyListSerialization.propertyList(from: list, format: nil) as? [String: Any]
        return (list?["images"] as? [[String: Any]] ?? []).compactMap { image in
            let disks = image["system-entities"] as? [[String: Any]] ?? []
            guard let path = image["image-path"] as? String, path.hasPrefix("/"), path.lowercased().hasSuffix(".dmg"),
                  let disk = disks.lazy.compactMap({ $0["mount-point"] as? String }).first else { return nil }
            return Installer(image: URL(filePath: path), disk: URL(filePath: disk))
        }
    }

    @concurrent static func close(_ installer: Installer) async throws { try NSWorkspace.shared.unmountAndEjectDevice(at: installer.disk) }
}
