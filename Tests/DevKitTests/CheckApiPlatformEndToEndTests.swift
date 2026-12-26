import XCTest
import Foundation

/// `check-api` compiles the library for the iOS version that its own `Package.swift` declares as the platform, and for 17.0
/// when the package declares none.
final class CheckApiPlatformEndToEndTests: XCTestCase {
    /// A public signature that names a type of iOS 18 and has no `@available`: it compiles at 18.0 and not at 17.0.
    private static let iOS18Source = """
        import SwiftUI

        public func background() -> MeshGradient {
            fatalError("only the signature is read")
        }

        """

    private static let plainSource = "public struct Box {\n    public init() {}\n}\n"

    func test_aPackageThatDeclaresIOS18_isCompiledAtIOS18() throws {
        let sut = try makeSUT(manifest: Self.manifest(platforms: ".iOS(.v18)"), source: Self.iOS18Source)

        let update = try sut.run(["--update"])
        let compare = try sut.run([])

        XCTAssertEqual(update.status, 0, "an iOS 18 type in a public signature compiles at iOS 18: \(update.standardError)")
        XCTAssertEqual(compare.status, 0, "and the comparison with the baseline holds: \(compare.standardError)")
        XCTAssertTrue(try sut.baselineText().contains("MeshGradient"), "the baseline holds the signature")
    }

    func test_aPackageThatDeclaresNoIOSPlatform_isCompiledAtIOS17() throws {
        for (name, manifest) in [
            ("no manifest", nil),
            ("a manifest with only a macOS platform", Self.manifest(platforms: ".macOS(.v13)")),
            ("a manifest with no platforms", Self.manifest(platforms: nil))
        ] {
            let sut = try makeSUT(manifest: manifest, source: Self.iOS18Source)

            let result = try sut.run(["--update"])

            XCTAssertEqual(result.status, 2, "\(name): iOS 17.0 is kept, and the iOS 18 type does not compile there")
            XCTAssertTrue(
                result.standardError.contains("the library does not compile"), "\(name): says so: \(result.standardError)")
        }
    }

    func test_aPackageThatDeclaresIOS18_withPlainSource_isUnchanged() throws {
        let sut = try makeSUT(manifest: Self.manifest(platforms: ".iOS(.v18)"), source: Self.plainSource)

        let update = try sut.run(["--update"])
        let compare = try sut.run([])

        XCTAssertEqual(update.status, 0, "a source with no iOS 18 symbol: \(update.standardError)")
        XCTAssertEqual(compare.status, 0, "the comparison holds: \(compare.standardError)")
    }

    func test_aManifestThatCannotBeRead_isNotGuessed() throws {
        let sut = try makeSUT(manifest: "this is not a manifest\n", source: Self.plainSource)

        let result = try sut.run(["--update"])

        XCTAssertEqual(result.status, 2, "the floor is not guessed from a manifest that cannot be read")
        XCTAssertTrue(result.standardError.contains("Package.swift"), "the manifest is named: \(result.standardError)")
    }

    func test_selfTest_doesNotReadTheManifest() throws {
        let sut = try makeSUT(manifest: "this is not a manifest\n", source: Self.plainSource, requiresSdk: false)

        let selfTest = try sut.run(["--self-test", "delta-type-added"])

        XCTAssertEqual(selfTest.status, 0, "--self-test reads no manifest: \(selfTest.standardError)")
    }

    // MARK: - Helpers

    private static func manifest(platforms: String?) -> String {
        let platformLine = platforms.map { "    platforms: [\($0)],\n" } ?? ""
        return "// swift-tools-version: 6.0\nimport PackageDescription\n\nlet package = Package(\n    name: \"Fix\",\n"
            + platformLine
            + "    products: [.library(name: \"Fix\", targets: [\"Fix\"])],\n    targets: [.target(name: \"Fix\")]\n)\n"
    }

    private func makeSUT(manifest: String?, source: String, requiresSdk: Bool = true) throws -> CheckApiEndToEndTests.SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        if requiresSdk {
            let sdk = try fixture.capture("/usr/bin/xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"])
            guard sdk.status == 0 else { throw CheckApiEndToEndTests.MissingSdk(detail: sdk.standardError) }
        }
        let sut = CheckApiEndToEndTests.SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self),
            resources: EndToEndFixture.resourceFolder(for: Self.self)
        )
        try sut.write("devkit.conf", CheckApiEndToEndTests.conf())
        try sut.write("Sources/Fix/Fix.swift", source)
        if let manifest { try sut.write("Package.swift", manifest) }
        return sut
    }
}

private extension CheckApiEndToEndTests.SUT {
    func baselineText() throws -> String {
        try String(contentsOf: baseline, encoding: .utf8)
    }
}
