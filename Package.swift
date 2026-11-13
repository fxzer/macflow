// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MacFlow",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RecorderCore", targets: ["RecorderCore"]),
        .executable(name: "MacFlow", targets: ["MacFlowApp"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/sparkle-project/Sparkle",
            exact: "2.9.4"
        ),
    ],
    targets: [
        .target(
            name: "RecorderCore",
            path: "Sources/RecorderCore"
        ),
        .executableTarget(
            name: "MacFlowApp",
            dependencies: [
                "RecorderCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/MacFlowApp",
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker",
                    "-rpath",
                    "-Xlinker",
                    "@executable_path/../Frameworks",
                ]),
            ]
        ),
        .testTarget(
            name: "MacFlowAppTests",
            dependencies: ["MacFlowApp"],
            path: "Tests/MacFlowAppTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
