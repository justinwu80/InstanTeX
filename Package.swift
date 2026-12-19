// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "InstanTeX",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "InstanTeX", targets: ["InstanTeX"])
    ],
    targets: [
        .target(
            name: "SyncTeX",
            path: "Vendor/SyncTeX",
            exclude: ["LICENSE", "README.md"],
            cSettings: [.headerSearchPath(".")],
            linkerSettings: [.linkedLibrary("z")]
        ),
        .executableTarget(
            name: "InstanTeX",
            dependencies: ["SyncTeX"],
            path: "Sources/InstanTeX",
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "InstanTeXTests",
            dependencies: ["InstanTeX"],
            path: "Tests/InstanTeXTests"
        )
    ]
)
