// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Reqlet",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Reqlet", targets: ["Reqlet"]),
    ],
    targets: [
        .target(name: "ReqletCore"),
        .executableTarget(
            name: "Reqlet",
            dependencies: ["ReqletCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "ReqletCoreTests", dependencies: ["ReqletCore"]),
    ]
)
