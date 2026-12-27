// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Monoid",
    // macOS is here so that the tests of the core run without a simulator. Only iOS is supported.
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "Monoid", targets: ["Monoid"])],
    targets: [
        .target(name: "Monoid", resources: [.copy("PrivacyInfo.xcprivacy")]),
        .testTarget(name: "MonoidTests", dependencies: ["Monoid"]),
    ]
)
