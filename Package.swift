// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Zavebar",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "Zavebar", targets: ["Zavebar"])],
    targets: [
        .target(name: "CWebP", exclude: ["AUTHORS", "COPYING", "PATENTS", "src/demux"],
                cSettings: [.headerSearchPath(".")]),
        .target(name: "CArchive", linkerSettings: [.linkedLibrary("archive")]),
        .target(name: "ZavebarKit", dependencies: ["CWebP", "CArchive"], resources: [.process("Resources")]),
        .executableTarget(name: "Zavebar", dependencies: ["ZavebarKit"]),
        .testTarget(name: "ZavebarKitTests", dependencies: ["ZavebarKit"])
    ]
)
