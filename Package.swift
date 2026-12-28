// swift-tools-version: 6.2
import PackageDescription

/// One module per job. Features depend on the contracts in `Kit`, and only `App` knows them all.
func module(_ name: String, _ dependencies: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: dependencies)
}

let package = Package(
    name: "Carrel",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Carrel", targets: ["App"])],
    targets: [
        module("Library"),
        module("Design"),
        module("Sources", ["Library"]),
        module("Kit", ["Library", "Design"]),
        module("Reader", ["Library", "Kit", "Design"]),
        module("PaperPanel", ["Library", "Kit", "Design"]),
        .executableTarget(
            name: "App",
            dependencies: ["Library", "Design", "Sources", "Kit", "Reader", "PaperPanel"]),
        // Generators shared by the tests; never linked into the app.
        .target(name: "Support", dependencies: ["Library"], path: "Tests/Support"),
        .testTarget(
            name: "LibraryTests",
            dependencies: ["Library", "Support"],
            resources: [.copy("Fixtures")]),
        .testTarget(
            name: "SourcesTests",
            dependencies: ["Sources", "Library", "Support"],
            resources: [.copy("Fixtures")]),
        .testTarget(name: "ReaderTests", dependencies: ["Reader", "Kit", "Library", "Support"]),
        .testTarget(name: "KitTests", dependencies: ["Kit", "Library", "Support"]),
        .testTarget(name: "AppTests", dependencies: ["App", "Kit", "Library", "PaperPanel", "Reader", "Sources", "Design", "Support"]),
        // Starts the built app, so it needs none of its modules. `tools/speed` runs it.
        .testTarget(name: "SpeedTests", dependencies: ["Support"]),
    ],
    swiftLanguageModes: [.v6]
)
