// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "LuziaUniversalTypoCorrecter",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .library(
            name: "LuziaUniversalTypoCorrecter",
            targets: ["LuziaUniversalTypoCorrecter"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", .exact("2.11.0")),
    ],
    targets: [
        .target(
            name: "LuziaUniversalTypoCorrecter",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle")
            ]),
    ]
)
