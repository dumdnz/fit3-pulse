// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Fit3Kit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Fit3Kit", targets: ["Fit3Kit"]),
    ],
    targets: [
        .target(name: "Fit3Kit"),
        .executableTarget(name: "Fit3KitChecks", dependencies: ["Fit3Kit"]),
    ]
)
