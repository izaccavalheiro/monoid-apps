// swift-tools-version:5.9
import AppleProductTypes
import PackageDescription

let package = Package(
    name: "Example",
    platforms: [.iOS("16.0")],
    products: [
        .iOSApplication(
            name: "Example",
            targets: ["Example"],
            bundleIdentifier: "website.monoid.example",
            displayVersion: "1.0.0",
            bundleVersion: "1",
            supportedDeviceFamilies: [.phone, .pad],
            supportedInterfaceOrientations: [.portrait, .landscapeLeft, .landscapeRight]
        ),
    ],
    dependencies: [.package(name: "Monoid", path: "../../..")],
    targets: [.executableTarget(name: "Example", dependencies: ["Monoid"], path: ".")]
)
