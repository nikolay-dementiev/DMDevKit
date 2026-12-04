// swift-tools-version: 6.0
// 6.0 is the floor of the libraries that use DMDevKit through their nested Tools/Package.swift.

import PackageDescription

let package = Package(
    name: "DMDevKit",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .executable(name: "devkit", targets: ["devkit"]),
        // The contract that every feature CLI of the libraries ends with: the exit statuses, the envelope of schema 2, its
        // encoder and the catalog document. Nothing else of DMDevKit is public through it.
        .library(name: "DevKitContract", targets: ["DevKitContract"]),
    ],
    dependencies: [
        // Only the tests read Markdown, to check the structure of the generated reference with a CommonMark parser. A package that
        // depends on DMDevKit does not fetch it: the dependency of a test target of a dependency is not resolved.
        // 0.7.1 has a manifest of tools 5.7 (swift-cmark: 5.3). 0.9.0 declares tools 6.2, which the Swift 6.0 floor of the CI cannot
        // load: it loads the manifests of every dependency of the root package.
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.7.1"),
    ],
    targets: [
        // The contract: the only part of DMDevKit that a library product exposes.
        .target(name: "DevKitContract"),
        // The dispatcher logic. It is not a product: the executable and the contract are the interface.
        .target(name: "DevKitCore", dependencies: ["DevKitContract"]),
        // The composition root. It owns the scripts as resources, so Bundle.module stays here.
        .executableTarget(
            name: "devkit",
            dependencies: ["DevKitCore"],
            resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "DevKitTests",
            dependencies: ["DevKitCore", "DevKitContract", "devkit", .product(name: "Markdown", package: "swift-markdown")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
