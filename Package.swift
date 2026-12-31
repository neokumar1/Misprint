// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Misprint",
    platforms: [.macOS(.v26)],
    targets: [
        // Splits a photo into inks, prints them on the GPU and saves the result. No windows.
        .target(name: "MisprintPress"),
        .executableTarget(name: "Misprint", dependencies: ["MisprintPress"], swiftSettings: [.defaultIsolation(MainActor.self)]),
        // Developer tool: prints made-up pictures to files, measures the press and draws the icon.
        .executableTarget(name: "MisprintRender", dependencies: ["MisprintPress"]),
        // These go through millions of pixels, which takes minutes without optimization.
        .testTarget(name: "MisprintPressTests", dependencies: ["MisprintPress"], swiftSettings: [.unsafeFlags(["-O"])]),
        .testTarget(name: "MisprintTests", dependencies: ["Misprint"], swiftSettings: [.defaultIsolation(MainActor.self)]),
    ]
)
