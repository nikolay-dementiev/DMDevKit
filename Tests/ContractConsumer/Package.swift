// swift-tools-version: 6.0
// A feature CLI that depends on DMDevKit by path and uses only the library product of the contract. It is not a target of
// DMDevKit: ContractConsumerTests builds and runs it, to prove that the product can be used from outside.

import PackageDescription

let package = Package(
    name: "ContractConsumer",
    platforms: [
        .macOS(.v13),
    ],
    dependencies: [
        .package(name: "DMDevKit", path: "../.."),
    ],
    targets: [
        .executableTarget(
            name: "consumer",
            dependencies: [.product(name: "DevKitContract", package: "DMDevKit")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
