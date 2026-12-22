// swift-tools-version: 5.9
// SPDX-License-Identifier: AGPL-3.0-only

import PackageDescription

/// Telefonda doğal dublaj: Rust ses motorunun (CouchSubsTTS.xcframework, scripts/build-mobile-tts.sh ios) Swift sarmalayıcısı.
let package = Package(
    name: "NaturalVoice",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "NaturalVoice", targets: ["NaturalVoice"]),
    ],
    targets: [
        .binaryTarget(name: "CCouchSubsTTS", path: "build/CouchSubsTTS.xcframework"),
        .target(
            name: "NaturalVoice",
            dependencies: ["CCouchSubsTTS"],
            path: "swift",
            linkerSettings: [.linkedFramework("Accelerate"), .linkedLibrary("c++")]
        ),
    ]
)
