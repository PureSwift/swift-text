// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "swift-text",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
        .macCatalyst(.v16),
        .watchOS(.v9),
        .tvOS(.v16),
        .visionOS(.v1),
    ],
    products: [
        .library(
            name: "SwiftText",
            targets: ["SwiftText"]
        ),
        .library(
            name: "SwiftTextCatalog",
            targets: ["SwiftTextCatalog"]
        ),
        .library(
            name: "SwiftTextFont",
            targets: ["SwiftTextFont"]
        ),
    ],
    traits: [
        // Text layout, with HarfBuzz, FreeType and FontConfig. Without it only SwiftTextFont is built.
        .trait(name: "Shaping"),
        .default(enabledTraits: ["Shaping"]),
    ],
    dependencies: [
        // Shaping by UTF-16 range, with cluster levels.
        .package(url: "https://github.com/PureSwift/swift-harfbuzz.git", from: "0.1.2"),
        .package(url: "https://github.com/PureSwift/swift-freetype.git", from: "0.1.1"),
        // Reading the faces in a font file.
        .package(url: "https://github.com/PureSwift/FontConfig.git", from: "2.1.0"),
        // Bounds-checked reads of the tables in a font file.
        .package(url: "https://github.com/PureSwift/swift-binary-parsing.git", from: "0.1.0"),
    ],
    targets: [
        .target(
            name: "SwiftText",
            dependencies: [
                "SwiftTextFont",
                .product(name: "HarfBuzzSwift", package: "swift-harfbuzz", condition: .when(traits: ["Shaping"])),
                .product(name: "FreeTypeSwift", package: "swift-freetype", condition: .when(traits: ["Shaping"])),
                .product(name: "FontConfig", package: "FontConfig", condition: .when(traits: ["Shaping"])),
            ]
        ),
        // The fonts of a machine and those a program registers, found by name and traits.
        .target(
            name: "SwiftTextCatalog",
            dependencies: [
                "SwiftText",
                "SwiftTextFont",
                .product(name: "FontConfig", package: "FontConfig", condition: .when(traits: ["Shaping"])),
            ]
        ),
        // Pure Swift: reads the tables, character map and outlines of a TrueType or OpenType file.
        .target(
            name: "SwiftTextFont",
            dependencies: [
                .product(name: "BinaryParsing", package: "swift-binary-parsing"),
            ]
        ),
        .testTarget(
            name: "SwiftTextCatalogTests",
            dependencies: ["SwiftTextCatalog"]
        ),
        .testTarget(
            name: "SwiftTextFontTests",
            dependencies: ["SwiftTextFont", .target(name: "SwiftText", condition: .when(traits: ["Shaping"]))]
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
