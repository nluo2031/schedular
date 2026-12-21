// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PetScheduler",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic. No SwiftUI/AppKit imports allowed here.
        .target(name: "PetCore"),
        // The menu bar app + desktop pet.
        .executableTarget(name: "PetScheduler", dependencies: ["PetCore"]),
        // Test runner (XCTest/Testing aren't available without full Xcode).
        // Run with: swift run PetCoreChecks
        .executableTarget(name: "PetCoreChecks", dependencies: ["PetCore"]),
    ],
    swiftLanguageModes: [.v5]
)
