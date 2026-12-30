// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "PairWindow",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "TailcatKit", path: ".build/tailcat/swift")],
    targets: [
        .executableTarget(name: "PairWindow", dependencies: [
            .product(name: "TailcatKit", package: "TailcatKit")
        ], path: ".", exclude: ["App", "Private", "Tests", "Tools/Icon.swift", "project.yml"], sources: ["Shared", "Tools/Main.swift"])
    ],
    swiftLanguageModes: [.v5]
)
