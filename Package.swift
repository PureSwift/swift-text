// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "swift-text",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "SwiftText",
            targets: ["SwiftText"]
        ),
    ],
    dependencies: [
        // Shaping by UTF-16 range, with cluster levels.
        .package(url: "https://github.com/PureSwift/swift-harfbuzz.git", branch: "master"),
        .package(url: "https://github.com/PureSwift/swift-freetype.git", from: "0.1.1"),
        // Reading the faces in a font file.
        .package(url: "https://github.com/PureSwift/FontConfig.git", from: "2.1.0"),
    ],
    targets: [
        .target(
            name: "SwiftText",
            dependencies: [
                .product(name: "HarfBuzzSwift", package: "swift-harfbuzz"),
                .product(name: "FreeTypeSwift", package: "swift-freetype"),
                .product(name: "FontConfig", package: "FontConfig"),
            ]
        ),
        .testTarget(
            name: "SwiftTextTests",
            dependencies: ["SwiftText"],
            resources: [
                .copy("Resources"),
            ]
        ),
    ]
)
