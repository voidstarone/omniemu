// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "mamer",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "mamer", targets: ["mamer"]),
        .executable(name: "sinden-helper", targets: ["sinden-helper"]),
    ],
    targets: [
        .executableTarget(
            name: "mamer",
            dependencies: ["SindenHelperLib"],
            path: "Sources/Mamer"
        ),
        .target(
            name: "SindenHelperLib",
            path: "Sources/SindenHelperLib"
        ),
        .executableTarget(
            name: "sinden-helper",
            dependencies: ["SindenHelperLib"],
            path: "Sources/SindenHelper"
        ),
        .testTarget(
            name: "mamerTests",
            dependencies: ["mamer", "SindenHelperLib"],
            path: "Tests/MamerTests"
        ),
        .testTarget(
            name: "SindenHelperTests",
            dependencies: ["SindenHelperLib"],
            path: "Tests/SindenHelperTests"
        ),
    ]
)
