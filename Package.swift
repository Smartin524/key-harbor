// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "keyharbor",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "keyharbor", targets: ["keyharbor"])
    ],
    targets: [
        .target(
            name: "KeyHarborCore",
            path: "Sources/KeyHarborCore"
        ),
        .executableTarget(
            name: "keyharbor",
            dependencies: ["KeyHarborCore"],
            path: "Sources/keyharbor"
        ),
        .testTarget(
            name: "KeyHarborTests",
            dependencies: ["KeyHarborCore"],
            path: "Tests/KeyHarborTests"
        )
    ]
)
