// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "StockPill",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "StockPill",
            targets: ["StockPill"]
        )
    ],
    targets: [
        .target(
            name: "StockPillCore",
            path: "Sources/StockPillCore",
            resources: [
                .copy("Resources/StockLogos")
            ]
        ),
        .executableTarget(
            name: "StockPill",
            dependencies: ["StockPillCore"],
            path: "Sources/StockPill"
        ),
        .executableTarget(
            name: "StockPillSelfTest",
            dependencies: ["StockPillCore"],
            path: "Tests/StockPillSelfTest"
        )
    ]
)
