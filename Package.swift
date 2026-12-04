// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Reqlet",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Reqlet", targets: ["Reqlet"]),
    ],
    targets: [
        .target(name: "ReqletCore"),
        .executableTarget(
            name: "Reqlet",
            dependencies: ["ReqletCore"]
        ),
        .testTarget(name: "ReqletCoreTests", dependencies: ["ReqletCore"]),
    ]
)
