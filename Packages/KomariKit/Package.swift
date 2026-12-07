// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "KomariKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "KomariKit", targets: ["KomariKit"]),
    ],
    targets: [
        .target(name: "KomariKit"),
        .testTarget(name: "KomariKitTests", dependencies: ["KomariKit"]),
    ]
)
