// swift-tools-version:5.9
// The app's logic as a Swift package, so it can be tested with `swift test`
// on a Mac without the simulator. The SwiftUI app in ios/App depends on it.
import PackageDescription

let package = Package(
    name: "TrafficCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "TrafficCore", targets: ["TrafficCore"]),
    ],
    targets: [
        .target(name: "TrafficCore"),
        .testTarget(
            name: "TrafficCoreTests",
            dependencies: ["TrafficCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
