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
            dependencies: ["ReqletCore"],
            // 品牌 logo 随可执行文件打包，保证 swift run 和 .app 都显示同一个图标。
            resources: [.process("Resources")]
        ),
        .testTarget(name: "ReqletCoreTests", dependencies: ["ReqletCore"]),
    ]
)
